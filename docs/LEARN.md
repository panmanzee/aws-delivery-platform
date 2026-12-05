# Learn: the ideas behind this repo

Read this top to bottom once, then use it as a lookup. Each section says what the idea is in plain words, why this repo uses it, which SAA-C03 domain it belongs to, and which file shows it. The four SAA-C03 domains are D1 Secure architectures (30%), D2 Resilient architectures (26%), D3 High-performing architectures (24%), D4 Cost-optimized architectures (20%).

If you know Packet Tracer: a VPC is the whole network you draw, a subnet is one VLAN or LAN in it, an internet gateway is the router port facing the ISP, and a security group is a very simple ACL on each device.

## Map: concept to file

| Concept | SAA-C03 | File |
|---|---|---|
| VPC, subnets, IGW, NAT, route tables | D1, D2 | `infra/modules/vpc/main.tf` |
| Security groups | D1 | `infra/modules/compute/main.tf` |
| EC2 and instance profile | D2, D3 | `infra/modules/compute/main.tf` |
| IAM role and policy | D1 | `infra/modules/compute/main.tf`, `infra/modules/github-oidc/main.tf` |
| OIDC instead of access keys | D1 | `infra/modules/github-oidc/main.tf`, `.github/workflows/deploy.yml` |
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

A **NAT gateway** lets private machines start connections out (for updates, pulling images) while staying unreachable from outside. It costs about 43 USD a month, so `enable_nat` is off in this repo (see `docs/cost.md`). Exam trap: NAT gateway lives in a public subnet and is per AZ; a NAT instance is the old, cheaper, self-managed version.

Files: `infra/modules/vpc/main.tf`.

## Security groups

A **security group** is a stateful firewall attached to an instance. You write allow rules only. "Stateful" means reply traffic is allowed automatically. A **network ACL** by contrast is stateless and sits on the subnet (like a Packet Tracer ACL on a router interface).

Here the app group only accepts traffic from the load balancer's group, not from an IP range. That is the usual pattern: internet to ALB, ALB to app, nothing else. File: `infra/modules/compute/main.tf`.

## EC2

**EC2** is a virtual machine. You pick an AMI (the OS image), an instance type (`t3.micro`), and a subnet. The two instances sit in private subnets in different AZs behind a load balancer. IMDSv2 is required, which blocks a class of attacks where a bug in the app steals the instance's credentials from the metadata service. File: `infra/modules/compute/main.tf`.

## IAM roles

**IAM** decides who may do what. A **user** has long-lived keys. A **role** has no keys: something assumes it and gets temporary credentials. The EC2 instances use an **instance profile** (a role wrapper), so the app never stores a key. Policies follow least privilege: only the actions the app needs (here ECR read and SSM). Files: `infra/modules/compute/main.tf`.

## OIDC versus long-lived keys

Old way: create an IAM user, copy its access key into GitHub secrets. If the secret leaks, the attacker has permanent access until you notice.

New way: GitHub signs a short-lived token that says "I am a workflow from repo X, branch main". AWS trusts GitHub as an **OIDC identity provider** and lets that token assume a role. The role's trust policy limits it to this repo and the `main` branch. No secret is stored anywhere. The token lasts minutes.

Files: `infra/modules/github-oidc/main.tf` (provider and role), `.github/workflows/deploy.yml` (`aws-actions/configure-aws-credentials` with `role-to-assume`). The workflow has never run because there is no AWS account.

## Terraform and state locking

**Terraform** describes infrastructure in files and makes the real world match. `plan` shows the diff, `apply` does it. It remembers what it built in a **state file**. If state lives on one laptop, a teammate cannot see it, and two people applying at once corrupt it.

So state goes to **S3** (versioned, encrypted, public access blocked), and a **DynamoDB table** holds a lock: whoever runs `apply` writes a lock row, anyone else is refused until it is released. Chicken and egg: the bucket and table must exist before you can use them, so `infra/bootstrap` creates them with local state first, then `infra/envs/localstack` uses them. Files: `infra/bootstrap/main.tf`, `infra/envs/localstack/backend.hcl`.

## Containers and image scanning

A **container** is a process with its own filesystem view, packed with its dependencies. An **image** is the read-only template. The `Dockerfile` uses two stages (build tools stay out of the final image), a slim base, and a non-root user (uid 10001), so a hacked app is not root in the container.

**Scanning** with Trivy compares every package in the image against a CVE database. The first scan found 3 HIGH issues in an old starlette version and some OpenSSL fixes. The fix was a newer FastAPI and `apt-get upgrade` in the image. CI fails the build on any fixable HIGH or CRITICAL. Evidence: `docs/evidence/trivy-before-fix.txt` and `trivy.txt`.

The image is pushed to **GHCR** (GitHub's registry) tagged `sha-<7 chars of the commit>`. A tag that names the commit means you always know what code is running and you can roll back to an exact version. On real AWS the registry would be **ECR** (`infra/modules/ecr/main.tf`, immutable tags, scan on push).

## GitOps and Argo CD

**GitOps**: Git is the only way to change what runs. Nobody runs `kubectl apply` by hand. A controller inside the cluster, **Argo CD**, watches the repo and makes the cluster match it. If someone edits the cluster by hand, Argo CD (with `selfHeal`) puts it back.

The flow here: push code, CI tests and scans, builds the image, pushes it to GHCR, then a `bump` job commits the new tag into `k8s/base/kustomization.yaml`. Argo CD sees that commit and rolls the Deployment. **Rollback is `git revert`**, and the audit trail is the git log. Files: `.github/workflows/ci.yml`, `k8s/argocd/application.yaml`, `k8s/base/kustomization.yaml`.

## Kubernetes basics

- **Pod**: one or more containers that run together. The smallest unit.
- **Deployment**: "keep 2 copies of this pod running, and replace them gradually when the template changes".
- **Service**: a stable name and IP in front of changing pods. `delivery-api` on port 80 sends to pod port 8080.
- **Readiness probe**: is the pod ready for traffic? Fail it and the Service stops sending requests there. **Liveness probe**: is it stuck? Fail it and the container restarts.
- **Namespace**: a folder for objects. `delivery` is the app, `monitoring` is Prometheus and Grafana, `argocd` is Argo CD.
- **Requests and limits**: the scheduler reserves the request, the kernel kills the container if it passes the memory limit.

File: `k8s/base/deployment.yaml`. Compared with EC2: you stop caring about machines and describe the desired state instead.

## SLI, SLO, error budget, burn rate

- **SLI** (indicator): a number you measure. Here: the share of requests that do not return 5xx.
- **SLO** (objective): the target for that number. Here: 99.5% over 30 days.
- **Error budget**: the allowed failure. 100% - 99.5% = 0.5% of requests may fail. Spend it on risky releases. When it is gone, stop shipping and fix reliability.
- **Burn rate**: how fast you spend the budget. Burn rate 1 uses the budget exactly over 30 days. Burn rate 14.4 uses it in about 2 days (30 days / 14.4).

Why alert on burn rate, not on "5xx > 1%": a short blip is fine, a long slow leak is not. The rule `AvailabilityFastBurn` pages only when **both** the 5 minute and the 1 hour error ratio are above 14.4 x 0.5% = 7.2%. The long window proves it is real. The short window makes the alert clear quickly once you fix it. `for: 2m` adds a little more patience. File: `monitoring/rules/slo.yml`, tests in `monitoring/rules/slo_test.yml` (run by promtool in CI).

## Observability stack

**Prometheus** pulls (scrapes) `/metrics` from each pod every 15 s and stores the numbers. It finds the pods itself through the Kubernetes API using the `prometheus.io/scrape` annotation on the pod. **Grafana** draws graphs from Prometheus. The dashboard is a JSON file in git (`monitoring/grafana/delivery-api-slo.json`), so it is code too. A small `loadgen` pod sends steady traffic so the graphs have data.

## LocalStack limits

LocalStack is a program that imitates AWS APIs on your laptop. Terraform really talks to it, so your code, state handling and plan/apply flow are real practice. But the cloud behind it is fake:

- no real packets: VPC routes and security groups are stored, not enforced
- EC2 instances do not boot; `user_data` never runs
- IAM is not enforced by default
- ECR and ALB (ELBv2) are Pro features, so they are written but not applied
- EC2 `metadata_options` is not returned, so `terraform plan` always shows drift after apply

So: LocalStack proves "my Terraform is valid and applies"; only real AWS proves "it works". The README table "Real vs emulated" says which is which.
