# Learn: the ideas behind this repo

Read this top to bottom once, then use it as a lookup. Each section says what the idea is in plain words, why this repo uses it, which SAA-C03 domain it belongs to, and which file shows it. The reasons behind the main choices are in short decision records in `docs/adr/`. The four SAA-C03 domains are D1 Secure architectures (30%), D2 Resilient architectures (26%), D3 High-performing architectures (24%), D4 Cost-optimized architectures (20%).

If you know Packet Tracer: a VPC is the whole network you draw, a subnet is one VLAN or LAN in it, an internet gateway is the router port facing the ISP, and a security group is a very simple ACL on each device.

## Map: concept to file

| Concept | SAA-C03 | File |
|---|---|---|
| VPC, subnets, IGW, NAT, route tables | D1, D2 | `infra/modules/vpc/main.tf` |
| Security groups | D1 | `infra/modules/compute/main.tf` |
| EC2 and instance profile | D2, D3 | `infra/modules/compute/main.tf` |
| IAM role and policy | D1 | `infra/modules/compute/main.tf`, `infra/modules/github-oidc/main.tf` |
| OIDC instead of access keys | D1 | `infra/modules/github-oidc/main.tf`, `.github/workflows/deploy.yml`, ADR 0005 |
| Outbound access from private subnets (NAT or endpoints) | D1, D4 | `infra/modules/vpc/main.tf`, `infra/envs/aws/main.tf`, ADR 0004 |
| HTTPS on a load balancer | D1 | `infra/modules/compute/main.tf`, ADR 0007 |
| Pinning (supply chain) | D1 | `.github/workflows/*.yml`, `Dockerfile`, `requirements.txt` |
| Terraform state in S3 with DynamoDB lock | D2 | `infra/bootstrap/main.tf`, `infra/envs/localstack/backend.hcl` |
| Container image, non-root | D1 | `Dockerfile` |
| Image scanning | D1 | `.github/workflows/ci.yml` (job `image`) |
| Registry (GHCR here, ECR on AWS) | D2 | `.github/workflows/ci.yml`, `infra/modules/ecr/main.tf` |
| GitOps and Argo CD | D2 | `k8s/argocd/application.yaml`, `k8s/base/kustomization.yaml` |
| Kubernetes objects | D2, D3 | `k8s/base/deployment.yaml` |
| SLI, SLO, error budget, burn rate | D2 | `monitoring/rules/slo.yml` |
| Monitoring stack | D2, D3 | `k8s/monitoring/stack.yaml`, `monitoring/grafana/delivery-api-slo.json` |
| Cost control | D4 | `docs/cost.md`, `docs/REAL-AWS.md` |
| What LocalStack can and cannot do | all | README "Real vs emulated" |

## VPC, subnets, internet gateway, NAT

A **VPC** is your private slice of the AWS network. You choose its address range (here `10.20.0.0/16`). Nothing gets in or out until you add routes.

A **subnet** is a smaller range inside one Availability Zone (AZ, a separate data center building). This repo makes four: a public and a private subnet in each of two AZs. Two AZs means one building can fail and the app still runs (D2, high availability).

"Public" and "private" are not settings. A subnet is public only because its **route table** sends `0.0.0.0/0` to an **internet gateway** (IGW). The IGW is the door to the internet. A private subnet has no such route, so nothing from the internet can reach it directly.

A **NAT gateway** lets private machines start connections out (for updates, pulling images) while staying unreachable from outside. It costs about 43 USD a month (0.059 USD per hour in `ap-southeast-1`, 2026-12), so `enable_nat` is off by default in the module (see `docs/cost.md`). Exam trap: NAT gateway lives in a public subnet and is per AZ; a NAT instance is the old, cheaper, self-managed version.

**Why this matters here.** The two EC2 instances are in private subnets. At boot they must install Docker and pull the image. With no route out (no NAT, no endpoints) both steps fail and the instance never serves traffic. An earlier version of this repo had exactly that bug: nothing in LocalStack complained, because LocalStack never boots the instance. Now `infra/envs/aws` has `egress_mode`: `nat` (one NAT gateway, reaches the public GHCR image) or `endpoints` (VPC endpoints, private path to AWS services only, so the image must be in ECR and the cost is higher for 5 endpoints in 2 AZ). See ADR 0004. A NAT gateway also needs the internet gateway to exist first, so the code says `depends_on` for it: Terraform cannot see that order by itself.

Files: `infra/modules/vpc/main.tf`.

## Security groups

A **security group** is a stateful firewall attached to an instance. You write allow rules only. "Stateful" means reply traffic is allowed automatically. A **network ACL** by contrast is stateless and sits on the subnet (like a Packet Tracer ACL on a router interface).

Here the app group only accepts traffic from the load balancer's group, not from an IP range. That is the usual pattern: internet to ALB, ALB to app, nothing else.

Outbound rules matter too. The default "allow everything out" lets a hacked instance send data anywhere. Now the ALB can only send to the app group on port 8080. The app can only go out on port 443 (registry, SSM, package repositories) and to the VPC DNS resolver on port 53. The two groups refer to each other, so their rules are separate `aws_security_group_rule` resources (inline rules would make a dependency loop). File: `infra/modules/compute/main.tf`.

**HTTPS.** The ALB listens on HTTP only by default. Setting `certificate_arn` (an ACM certificate) adds an HTTPS listener and makes port 80 redirect to it. It is off by default because a certificate needs a domain name. See ADR 0007.

## EC2

**EC2** is a virtual machine. You pick an AMI (the OS image), an instance type (`t3.micro`), and a subnet. The two instances sit in private subnets in different AZs behind a load balancer. IMDSv2 is required, which blocks a class of attacks where a bug in the app steals the instance's credentials from the metadata service. File: `infra/modules/compute/main.tf`.

## IAM roles

**IAM** decides who may do what. A **user** has long-lived keys. A **role** has no keys: something assumes it and gets temporary credentials. The EC2 instances use an **instance profile** (a role wrapper), so the app never stores a key. Policies follow least privilege: only the actions the app needs (here ECR read and SSM). Least privilege also means narrow **resources**: the CI deploy role may push only to the one `delivery-api` repository, not to every repository in the account. Only `ecr:GetAuthorizationToken` uses `Resource = "*"`, because AWS does not allow a narrower scope for that action. Files: `infra/modules/compute/main.tf`, `infra/modules/github-oidc/main.tf`.

## OIDC versus long-lived keys

Old way: create an IAM user, copy its access key into GitHub secrets. If the secret leaks, the attacker has permanent access until you notice.

New way: GitHub signs a short-lived token that says "I am a workflow from repo X, branch main". AWS trusts GitHub as an **OIDC identity provider** and lets that token assume a role. The role's **trust policy** says who may assume it. Here: this repository, running a job in the GitHub environment `prod`, matched exactly (`StringEquals`, no wildcards). No secret is stored anywhere. The token lasts minutes.

Careful: a job that uses `environment: prod` sends `sub = repo:...:environment:prod`, not the branch name. So AWS cannot see the branch. The rule "only `main` may deploy" is configured on the GitHub environment (Deployment branches = `main`). If that setting is missing, the trust policy alone does not stop another branch. The README and ADR 0005 say the same. The role's **permission policy** (what it may do after assuming) is separate: ECR push to one repository.

Files: `infra/modules/github-oidc/main.tf` (provider and role), `.github/workflows/deploy.yml` (`aws-actions/configure-aws-credentials` with `role-to-assume`). The workflow has never run because there is no AWS account.

## Terraform and state locking

**Terraform** describes infrastructure in files and makes the real world match. `plan` shows the diff, `apply` does it. It remembers what it built in a **state file**. If state lives on one laptop, a teammate cannot see it, and two people applying at once corrupt it.

So state goes to **S3** (versioned, encrypted, public access blocked), and a **DynamoDB table** holds a lock: whoever runs `apply` writes a lock row, anyone else is refused until it is released. Chicken and egg: the bucket and table must exist before you can use them, so `infra/bootstrap` creates them with local state first, then `infra/envs/localstack` uses them. Files: `infra/bootstrap/main.tf`, `infra/envs/localstack/backend.hcl`.

## Containers and image scanning

A **container** is a process with its own filesystem view, packed with its dependencies. An **image** is the read-only template. The `Dockerfile` uses two stages (build tools stay out of the final image), a slim base, and a non-root user (uid 10001), so a hacked app is not root in the container.

**Scanning** with Trivy compares every package in the image against a CVE database. The first scan found 3 HIGH issues in an old starlette version and some OpenSSL fixes. The fix was a newer FastAPI and `apt-get upgrade` in the image. CI fails the build on any fixable HIGH or CRITICAL, and so does `scripts/verify-all.sh` (`--exit-code 1`). Evidence: `docs/evidence/trivy-before-fix.txt` and `trivy.txt`. A scanner that only prints findings and exits 0 protects nothing: a check must be able to go red.

**Pinning.** A tag such as `python:3.12-slim` or `actions/checkout@v4` can point to different content tomorrow. A digest (`@sha256:...`) or a commit SHA cannot. This repo pins GitHub Actions to commit SHAs (with `# v4` as a comment), container images to digests, Terraform to `1.9.8`, and Python packages (direct and transitive) to exact versions. The cost is that updates are manual. Pinning shrinks the supply-chain risk: nobody can slip new code into your pipeline by moving a tag.

The image is pushed to **GHCR** (GitHub's registry) tagged `sha-<7 chars of the commit>`. A tag that names the commit means you always know what code is running and you can roll back to an exact version. On real AWS the registry would be **ECR** (`infra/modules/ecr/main.tf`, immutable tags, scan on push).

## GitOps and Argo CD

**GitOps**: Git is the only way to change what runs. Nobody runs `kubectl apply` by hand. A controller inside the cluster, **Argo CD**, watches the repo and makes the cluster match it. If someone edits the cluster by hand, Argo CD (with `selfHeal`) puts it back.

The flow here: push code, CI tests and scans, builds the image, pushes it to GHCR, then a `bump` job commits the new tag into `k8s/base/kustomization.yaml`. Argo CD sees that commit and rolls the Deployment. **Rollback is `git revert`**, and the audit trail is the git log. Files: `.github/workflows/ci.yml`, `k8s/argocd/application.yaml`, `k8s/base/kustomization.yaml`. Why pull and not push: the CI job never holds cluster credentials (ADR 0003).

## Kubernetes basics

- **Pod**: one or more containers that run together. The smallest unit.
- **Deployment**: "keep 2 copies of this pod running, and replace them gradually when the template changes".
- **Service**: a stable name and IP in front of changing pods. `delivery-api` on port 80 sends to pod port 8080.
- **Readiness probe**: is the pod ready for traffic? Fail it and the Service stops sending requests there. **Liveness probe**: is it stuck? Fail it and the container restarts.
- **Namespace**: a folder for objects. `delivery` is the app, `monitoring` is Prometheus and Grafana, `argocd` is Argo CD.
- **Requests and limits**: the scheduler reserves the request, the kernel kills the container if it passes the memory limit.

File: `k8s/base/deployment.yaml`. Compared with EC2: you stop caring about machines and describe the desired state instead.

**Hardening in the pod spec.** The container runs as a non-root user, cannot gain more privilege (`allowPrivilegeEscalation: false`), has a read-only root filesystem, drops all Linux capabilities (`capabilities.drop: [ALL]`), and uses the runtime default seccomp profile (a filter that blocks rarely used system calls). Each line removes something an attacker could use after breaking into the app. The monitoring pods have the same non-root and seccomp settings. Grafana allows anonymous viewing and Prometheus has no login: that is acceptable only because both Services are `ClusterIP` (reachable only inside the cluster or through `kubectl port-forward` on `127.0.0.1`). Do not expose them as they are.

## SLI, SLO, error budget, burn rate

- **SLI** (indicator): a number you measure. Here: the share of requests that do not return 5xx. Requests to `/healthz` are left out: probes always succeed, and counting them would hide real errors in a larger denominator.
- **SLO** (objective): the target for that number. Here: 99.5% over 30 days.
- **Error budget**: the allowed failure. 100% - 99.5% = 0.5% of requests may fail. Spend it on risky releases. When it is gone, stop shipping and fix reliability.
- **Burn rate**: how fast you spend the budget. Burn rate 1 uses the budget exactly over 30 days. Burn rate 14.4 uses it in about 2 days (30 days / 14.4).

Why alert on burn rate, not on "5xx > 1%": a short blip is fine, a long slow leak is not. The rule `AvailabilityFastBurn` pages only when **both** the 5 minute and the 1 hour error ratio are above 14.4 x 0.5% = 7.2%. The long window proves it is real. The short window makes the alert clear quickly once you fix it. `for: 2m` adds a little more patience. File: `monitoring/rules/slo.yml`, tests in `monitoring/rules/slo_test.yml` (run by promtool in CI).

Two details that bite in practice. First, a healthy service has no 5xx series at all, so the error sum is "no data", and a ratio with no data is no data too. The rule uses `(... or vector(0))` so the ratio reads 0. Second, the app must count crashes: if a request ends in an unhandled exception, there is no response object, so the middleware records it as a 500 itself and re-raises. Metric labels use the route template (`/items/{id}`) and never the raw URL, because every new label value creates a new time series and a scanner hitting random URLs would fill Prometheus memory (cardinality).

## Observability stack

**Prometheus** pulls (scrapes) `/metrics` from each pod every 15 s and stores the numbers. It finds the pods itself through the Kubernetes API using the `prometheus.io/scrape` annotation on the pod. **Grafana** draws graphs from Prometheus. The dashboard is a JSON file in git (`monitoring/grafana/delivery-api-slo.json`), so it is code too. A small `loadgen` pod sends steady traffic so the graphs have data.

## LocalStack limits

LocalStack is a program that imitates AWS APIs on your laptop. Terraform really talks to it, so your code, state handling and plan/apply flow are real practice. But the cloud behind it is fake:

- no real packets: VPC routes and security groups are stored, not enforced
- EC2 instances do not boot; `user_data` never runs
- IAM is not enforced by default
- ECR and ALB (ELBv2) are Pro features, so they are written but not applied
- EC2 `metadata_options` is not returned, so `terraform plan` always shows drift after apply
- bugs that only appear when the instance really boots (no outbound path, no registry login, wrong user data) are invisible

So: LocalStack proves "my Terraform is valid and applies"; only real AWS proves "it works". The README table "Real vs emulated" says which is which.
