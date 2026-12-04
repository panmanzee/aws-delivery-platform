# aws-delivery-platform

A small API delivered the way a production team would: tested, scanned container, Terraform for the AWS network and compute, a GitHub Actions pipeline, and Prometheus SLO alerts with a runbook.

I have no AWS credit, so everything runs on **LocalStack** (community 3.8). The repo states which parts are real and which are emulated.

```mermaid
flowchart LR
  dev[git push] --> ci[GitHub Actions CI<br/>ruff, pytest, docker build,<br/>Trivy, tf fmt/validate, promtool]
  ci --> ls[CI job: LocalStack service<br/>terraform apply]
  ci -. workflow_dispatch .-> deploy[deploy.yml<br/>OIDC role, no keys]
  deploy -.-> ecr[(ECR)]
  subgraph VPC 10.20.0.0/16, 2 AZ
    pubA[public a] --- alb[ALB*]
    pubB[public b] --- alb
    alb --> ec2a[EC2 private a]
    alb --> ec2b[EC2 private b]
  end
  ecr -.-> ec2a & ec2b
  ec2a & ec2b -->|/metrics| prom[Prometheus<br/>SLO rules]
  tfstate[(S3 state + DynamoDB lock)]
```
`*` ALB and ECR need LocalStack Pro or real AWS; they are behind `pro_services` (off).

## Layout
| Path | What |
|---|---|
| `app/` | FastAPI app: `/healthz`, `/metrics` (request counter + latency histogram) |
| `tests/` | pytest |
| `Dockerfile` | multi-stage, python 3.12 slim, runs as uid 10001 |
| `infra/bootstrap` | S3 state bucket (versioned, encrypted, public access blocked) + DynamoDB lock table |
| `infra/modules/vpc` | VPC, 2 public + 2 private subnets in 2 AZ, IGW, route tables, NAT behind `enable_nat` (off, cost) |
| `infra/modules/compute` | SGs (app only reachable from ALB SG), IAM role + instance profile, 1 EC2 per private subnet (IMDSv2), ALB |
| `infra/modules/ecr` | immutable tags, scan on push, lifecycle |
| `infra/modules/github-oidc` | GitHub OIDC provider + deploy role limited to `main` of this repo |
| `infra/envs/localstack` | wires the modules, S3 backend on LocalStack |
| `.github/workflows/ci.yml` | lint, tests, image build + Trivy, terraform fmt/validate, promtool, LocalStack apply |
| `.github/workflows/deploy.yml` | OIDC deploy with `aws-actions/configure-aws-credentials` (manual, skipped without `AWS_ROLE_ARN`) |
| `monitoring/rules` | SLO rules (99.5% availability, multi-window burn; p95 < 300 ms) + promtool tests |
| `k8s/` | Deployment/Service + Argo CD Application |
| `docs/` | cost note, incident drill, evidence |

## Run it
```bash
bash scripts/verify-all.sh        # lint, tests, image, smoke, Trivy, promtool, LocalStack apply
bash scripts/localstack-apply.sh  # only the Terraform part
bash scripts/kind-argocd.sh       # kind + Argo CD (after verify-all built the image)
```
Needs docker, terraform >= 1.6, aws cli.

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
| ECR, ALB | written, not applied (LocalStack Pro); `terraform validate` only |
| OIDC deploy workflow | written, never run (no AWS account) |
| k8s + Argo CD | real: kind cluster on WSL, Argo CD 2.13 synced `k8s/base` from this GitHub repo (Synced/Healthy, 2/2 pods) |

## Evidence
Raw output in [`docs/evidence/`](docs/evidence), not edited. Run on WSL Ubuntu (docker, terraform, LocalStack 3.8) on 2026-12-04.

| Check | File | Result |
|---|---|---|
| ruff + pytest | `ruff.txt`, `pytest.txt` | clean, 2 passed |
| image build + smoke | `docker-build.txt`, `smoke.txt` | user 10001, `/healthz` ok, counter in `/metrics` |
| Trivy, first scan | `trivy-before-fix.txt` | 3 HIGH in starlette 0.41.3 (via fastapi 0.115) + openssl HIGHs |
| Trivy, after fix | `trivy.txt` | 0 HIGH/CRITICAL (fastapi 0.165.1, `apt-get upgrade` in image) |
| promtool | `promtool.txt` | 3 rule tests pass, 4 rules valid |
| terraform fmt / validate | `tf-fmt.txt`, `tf-validate.txt` | ok |
| bootstrap apply | `bootstrap-apply.txt` | 5 added (bucket, versioning, SSE, public block, lock table) |
| main apply | `init.txt`, `apply.txt` | S3 backend on LocalStack, 23 added |
| AWS CLI check | `awslocal-verify.txt` | VPC, 4 subnets in 2 AZ, IGW, 2 instances in private subnets, SGs, IAM roles, OIDC provider, state object in S3, lock table ACTIVE |
| kind + Argo CD | `kind-argocd.txt` | app Synced at commit c1597d2, Healthy, `/healthz` ok inside pod |
| plan after apply | `plan-after-apply.txt` | exit 2: LocalStack does not return `metadata_options` (IMDSv2) on EC2, so Terraform sees drift each time. Emulator gap, not a code change |

CI (GitHub Actions, `ci.yml`) runs the same checks plus the LocalStack apply as a service container; see the Actions tab.

## Not done yet
- `infra/envs/aws` (real-AWS env with budget alarm) and a short real demo.
- Live Prometheus scrape of the pods and a live incident drill (rules are only unit-tested).
- Image in kind is side-loaded (`kind load`), not pulled from a registry.
- Push the image to a registry from CI.
