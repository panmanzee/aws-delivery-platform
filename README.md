# aws-delivery-platform

[![ci](https://github.com/panmanzee/aws-delivery-platform/actions/workflows/ci.yml/badge.svg)](https://github.com/panmanzee/aws-delivery-platform/actions/workflows/ci.yml)

A small API delivered the way a production team would: tested, scanned container, Terraform for the AWS network and compute, a GitHub Actions pipeline, and Prometheus SLO alerts with a runbook.

![Grafana dashboard during the incident drill: error ratio rises to 50%, AvailabilityFastBurn goes pending then firing, and clears after the rollback](docs/img/grafana-dashboard.png)

*Incident drill on kind (2026-12-06): a release injects 50% errors on `/` (`FAULT_ERROR_PERCENT`), the 5m error ratio peaks near 50%, `AvailabilityFastBurn` goes pending, then firing; after `git revert` the ratio falls and the alert clears. Raw polls: [`docs/evidence/drill-rerun.txt`](docs/evidence/drill-rerun.txt).*

The Terraform was practised on **LocalStack** (community 3.8) and then applied once on **real AWS** (Bangkok, `ap-southeast-7`, 2026-12-23): 42 resources, both targets healthy, `/healthz` answered 200 through the ALB, then destroyed the same day. The repo states which parts are real and which are emulated. Design decisions are in [`docs/adr/`](docs/adr).

```mermaid
flowchart LR
  dev[git push to main] --> ci[GitHub Actions<br/>ruff, pytest, build, Trivy,<br/>tf validate, promtool]
  ci -->|push sha tag| ghcr[(GHCR<br/>ghcr.io/panmanzee/aws-delivery-platform)]
  ci -->|bump commit: newTag| git[(k8s/base in Git)]
  git -->|poll| argo[Argo CD in kind]
  argo --> pods[delivery-api pods]
  ghcr -->|pull, no login| pods
  prom[Prometheus<br/>SLO rules] -->|scrape /metrics| pods
  prom --> graf[Grafana dashboard]
  prom -->|AvailabilityFastBurn| page[alert]
  ci --> iac[Trivy config + shellcheck]
  ci --> ls[LocalStack: terraform apply<br/>VPC 2 AZ, EC2, IAM, OIDC, S3 state + lock<br/>ALB, ECR*]
  ci -. manual .-> deploy[deploy.yml OIDC to AWS<br/>never run]
```
`*` ALB and ECR need LocalStack Pro or real AWS; they are behind `pro_services` (off).

## Layout
| Path | What |
|---|---|
| `app/` | FastAPI app: `/healthz`, `/metrics` (answered with 404 by the public ALB; request counter + latency histogram, labelled by route template; unhandled exceptions count as 5xx) |
| `tests/` | pytest |
| `Dockerfile` | multi-stage, python 3.12 slim, runs as uid 10001 |
| `infra/bootstrap` | S3 state bucket (versioned, encrypted, public access blocked) + DynamoDB lock table |
| `infra/modules/vpc` | VPC, 2 public + 2 private subnets in 2 AZ, IGW, route tables, NAT behind `enable_nat` and VPC endpoints behind `enable_endpoints` (both off by default, cost: [ADR 0004](docs/adr/0004-nat-vs-vpc-endpoints.md)) |
| `infra/modules/compute` | SGs (ALB can only reach the app on 8080; app only reachable from the ALB, egress only 443 + DNS), IAM role + instance profile (pull access to the one ECR repository, only when the image is in ECR), 1 EC2 per private subnet (IMDSv2, encrypted root volume, ECR login in `user_data`), ALB with optional HTTPS listener |
| `infra/modules/ecr` | immutable tags, scan on push, lifecycle |
| `infra/modules/github-oidc` | GitHub OIDC provider + deploy role. Trust: exactly `environment:prod` of this repo (branch limit is set on the GitHub environment, see [ADR 0005](docs/adr/0005-oidc-instead-of-access-keys.md)). Permissions: push to one ECR repository; a second role with `ReadOnlyAccess` for `terraform plan` |
| `infra/envs/localstack` | wires the modules, S3 backend on LocalStack |
| `infra/envs/aws` | real-AWS wiring (NAT or endpoints, ECR, budget alarm). Validated only, never applied |
| `.github/workflows/ci.yml` | lint, tests, image build + Trivy + container smoke test, terraform fmt/validate, Trivy IaC scan, shellcheck, promtool, LocalStack apply. `bump` runs only when all of them pass, one at a time (`concurrency`). Docs-only pushes skip it ([`docs.yml`](.github/workflows/docs.yml) checks links instead). Actions and images are pinned to SHAs/digests |
| `.github/workflows/deploy.yml` | OIDC push to ECR + `terraform plan` of `infra/envs/aws` with a separate read-only role (manual; skipped without `AWS_ROLE_ARN`, plan skipped without `AWS_PLAN_ROLE_ARN`, `TF_STATE_BUCKET`, `BUDGET_EMAIL`) |
| `monitoring/rules` | SLO rules (99.5% availability, multi-window burn; p95 < 300 ms; both ignore `/healthz` probes) + promtool tests |
| `scripts/` | `verify-all.sh` and the pieces CI shares with it: `smoke-test.sh`, `iac-scan.sh`, `shellcheck.sh`; plus `localstack-apply.sh`, `kind-argocd.sh` (kind and Argo CD manifest checksum-verified), `kind-monitoring.sh`, `drill-snapshot.sh`, `check-links.py`, `screenshot-dashboard.sh` |
| `k8s/base`, `k8s/argocd` | Deployment/Service (image tag set by CI via kustomize) + Argo CD Application |
| `k8s/monitoring` | Prometheus, Grafana, load generator for kind |
| `monitoring/grafana` | dashboard JSON |
| `docs/` | ADRs, learning docs, postmortem, cost note, evidence, `img/` (links below) |

## Run it
```bash
bash scripts/verify-all.sh        # lint, tests, image, smoke, Trivy, IaC scan, shellcheck, promtool, terraform fmt + validate, LocalStack apply
bash scripts/localstack-apply.sh  # only the Terraform part
bash scripts/kind-argocd.sh       # kind + Argo CD, image pulled from GHCR
bash scripts/kind-monitoring.sh   # Prometheus + Grafana + load generator in kind
```
Needs a running docker (the script does not start one), terraform >= 1.6, python3 with venv (the pinned aws cli is installed into a venv from `requirements-verify.txt`). Every script in `scripts/` stops at the first failing step and exits non-zero (`set -euo pipefail`); `verify-all.sh` prints `ALL CHECKS PASSED` only when everything passed; `scripts/shellcheck.sh` (also run in CI) enforces `set -euo pipefail` and ShellCheck on every script. Both outcomes are in the evidence: `verify-all.txt` (full passing run) and `verify-all-fail.txt` (a deliberate lint failure stops the run, exit 1).

## Real vs emulated
| Part | Status |
|---|---|
| App, tests, image build, non-root, smoke test | real (run) |
| Trivy image scan | real (run) |
| promtool rule tests | real (run) |
| `terraform apply` | real Terraform against LocalStack APIs |
| VPC, subnets, IGW, routes, SG, EC2 | emulated: LocalStack stores them; no packets flow, SGs do not filter, EC2 does not boot the user_data |
| IAM role, OIDC provider | emulated: created, but LocalStack does not enforce IAM by default |
| S3 backend + DynamoDB lock | emulated but behaves like the real thing (state is stored and locked) |
| `infra/envs/aws` on real AWS (VPC, NAT, ALB, 2 x EC2, security groups, IAM, budget, ECR repo, OIDC roles) | real: applied once in `ap-southeast-7` (42 added), both targets `healthy`, `/healthz` 200 via the ALB, `/metrics` blocked with 404, destroyed the same day. Evidence: `docs/evidence/aws-*.txt` |
| HTTPS listener, VPC endpoints (`egress_mode = endpoints`) | written, `terraform validate` only, never applied |
| OIDC roles | created on real AWS by the apply above; the `deploy.yml` workflow was not run |
| Registry | real: image pushed to GHCR by CI, public, pulled by kind without login |
| k8s + Argo CD | real: kind cluster on WSL, Argo CD 2.13 synced `k8s/base` from this GitHub repo (Synced/Healthy, 2/2 pods) |
| Prometheus, Grafana, SLO alert | real: scraping the live pods in kind, rules loaded from `monitoring/rules/slo.yml` |
| Incident drill | real: fault released through Git, alert fired, rollback through Git, alert cleared |

## Evidence
Output of real runs in [`docs/evidence/`](docs/evidence). The files written by the scripts (`verify-all.sh` logs the whole run to `verify-all.txt`) are unedited `tee` output; `trivy-before-fix.txt`, `drill*.txt` and `verify-all-fail.txt` were captured from the separate runs they describe. Run on WSL Ubuntu (docker, terraform, LocalStack 3.8) on 2026-12-06. The real-AWS files `aws-plan.txt`, `aws-apply-health.txt` and `aws-teardown-check.txt` are pasted from the PowerShell session of 2026-12-23 (budget email replaced by a placeholder); they are not screenshots and not script output.

| Check | File | Result |
|---|---|---|
| ruff + pytest | `ruff.txt`, `pytest.txt` | clean, 5 passed |
| image build + smoke | `docker-build.txt`, `smoke.txt` | user 10001, `/healthz` ok, counter in `/metrics` (`scripts/smoke-test.sh`, also run in CI) |
| Trivy, first scan | `trivy-before-fix.txt` | 3 HIGH in starlette 0.41.3 (via fastapi 0.115) + openssl HIGHs |
| Trivy, after fix | `trivy.txt` | 0 HIGH/CRITICAL (fastapi 0.165.1, `apt-get upgrade` in image). The scan runs with `--exit-code 1`, so a finding fails `verify-all.sh` |
| promtool | `promtool.txt` | `promtool check rules`: 4 rules valid (the unit tests in `slo_test.yml` run via `promtool test rules` in CI; this file does not show them) |
| IaC scan, shellcheck | `iac-scan.txt`, `shellcheck.txt` | Trivy config on `infra/` and `k8s/`: 0 HIGH/CRITICAL (accepted findings carry a reason inline). shellcheck clean |
| terraform fmt / validate | `tf-fmt.txt`, `tf-validate.txt` | ok for bootstrap, `envs/localstack` and `envs/aws` (written by `verify-all.sh`) |
| bootstrap apply | `bootstrap-apply.txt` | 5 added (bucket, versioning, SSE, public block, lock table) |
| main apply | `init.txt`, `apply.txt` | S3 backend on LocalStack, 30 added |
| AWS CLI check | `awslocal-verify.txt` | VPC, 4 subnets in 2 AZ, IGW, 2 instances in private subnets, SGs, IAM roles, OIDC provider, state object in S3, lock table ACTIVE |
| kind + Argo CD | `kind-argocd.txt` | app Synced at commit 73c9bbc, Healthy, `/healthz` ok inside pod (kind and Argo CD manifest checksum-verified by the script) |
| GHCR + GitOps | `kind-argocd.txt` | Deployment image `ghcr.io/panmanzee/aws-delivery-platform:sha-6c8699d`, pods 2/2 with dropped capabilities and seccomp |
| monitoring | `monitoring.txt` | targets up, 4 rules loaded (2 recording + 2 alerting), Grafana dashboard provisioned. `slo-healthy.txt`: on a healthy service both ratio rules return 0 and the `path` label holds route templates only |
| incident drill | `drill.txt`, `drill-attempt1.txt`, `drill-rerun.txt` | alert pending, firing, then cleared after `git revert`. `drill-rerun.txt` is the 2026-12-06 rerun behind the screenshot (error ratio now excludes `/healthz`: 50% instead of 23%) |
| plan after apply | `plan-after-apply.txt` | exit 2: LocalStack does not return `metadata_options` (IMDSv2) on EC2, so Terraform sees drift each time. Emulator gap, not a code change |

CI (GitHub Actions, `ci.yml`) runs the same checks, sharing the scripts for the smoke test, IaC scan and shellcheck, and runs the LocalStack apply as a service container; see the Actions tab.

## Read next
- [`docs/enterprise/EXECUTIVE-BRIEF.md`](docs/enterprise/EXECUTIVE-BRIEF.md): executive summary and delivery overview
- [`docs/enterprise/PRD.md`](docs/enterprise/PRD.md), [`docs/enterprise/DESIGN.md`](docs/enterprise/DESIGN.md), and [`docs/enterprise/SOP-INCIDENT-AND-SECURITY.md`](docs/enterprise/SOP-INCIDENT-AND-SECURITY.md): requirements, architecture design, and security/incident runbooks
- [`docs/security/owasp-top10.md`](docs/security/owasp-top10.md): OWASP Top 10 (2021) security assessment & control matrix
- [`docs/LEARN.md`](docs/LEARN.md): the concepts in plain words, mapped to SAA-C03 and to files
- [`docs/WALKTHROUGH.md`](docs/WALKTHROUGH.md): run it yourself with the real expected output
- [`docs/postmortem-2026-12-05.md`](docs/postmortem-2026-12-05.md) and [`docs/incident-drill.md`](docs/incident-drill.md): the drill
- [`docs/adr/`](docs/adr): 8 short decision records (LocalStack, GHCR vs ECR, GitOps, NAT vs endpoints, OIDC, SLO alerting, HTTPS, DevSecOps gates)
- [`docs/REAL-AWS.md`](docs/REAL-AWS.md): steps, budget alarm and teardown for real AWS (run once, 2026-12-23)
- [`docs/cost.md`](docs/cost.md)

## Not done yet
- The `deploy.yml` OIDC workflow has not been run (needs the repo variables and the `prod` environment).
- ECR was created on real AWS but no image was pushed to it; the demo pulled the image from GHCR.
- Measured cost of the one-day real AWS demo: 0.19 USD month-to-date in Billing (see `docs/cost.md`); the per-service breakdown was not checked.
- HTTPS and `egress_mode = endpoints` are validated only.
- Slow-burn alert (6 h window) and Alertmanager routing.
- Argo CD polls Git every 3 minutes (no webhook), so a release takes about 4 minutes to reach the pods.
