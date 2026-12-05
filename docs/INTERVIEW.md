# Interview questions this repo lets you answer

Each answer is short on purpose. Say it in your own words, then point at the file. Be honest about what is emulated: interviewers respect "I ran this on LocalStack and kind, and here is what that did and did not prove".

**1. Walk me through the project.**
A small FastAPI service delivered like a production service. CI (`.github/workflows/ci.yml`) lints, tests, builds the image, scans it with Trivy, validates Terraform and the alert rules, and pushes the image to GHCR tagged with the commit. A `bump` job commits the new tag to `k8s/base/kustomization.yaml`, and Argo CD in a kind cluster deploys it. Prometheus and Grafana watch it, and I ran a real incident drill. The AWS part (VPC, EC2, IAM, OIDC, state) is Terraform applied to LocalStack, because I have no AWS credit.

**2. Why LocalStack, and what does it not prove?**
It lets me run real Terraform against AWS-shaped APIs for free. It proves the code is valid and applies. It does not enforce security groups or IAM, never boots EC2, and ECR/ALB are Pro features. See README "Real vs emulated" and `docs/REAL-AWS.md` for the plan to run it for real.

**3. What makes a subnet public?**
A route to an internet gateway in its route table, not a checkbox. `infra/modules/vpc/main.tf`: public route table has `0.0.0.0/0` to the IGW, private ones do not.

**4. Why two AZs?**
One AZ can fail. Two subnets and two instances in different AZs behind a load balancer keep the service up (SAA-C03 resilience). Same module.

**5. Why is NAT off by default?**
A NAT gateway is about 43 USD a month plus data, even idle. `enable_nat` is a variable that defaults to false. `docs/cost.md` lists alternatives (VPC endpoints) and the teardown rule.

**6. Security group versus network ACL?**
Security group: on the instance, stateful, allow rules only. NACL: on the subnet, stateless, allow and deny. In `infra/modules/compute/main.tf` the app group only accepts traffic from the ALB group.

**7. Why OIDC instead of access keys in GitHub secrets?**
Keys are long-lived and leak. With OIDC, GitHub issues a short token per run and AWS lets it assume a role. The trust policy limits it to this repo and branch. `infra/modules/github-oidc/main.tf`, `.github/workflows/deploy.yml`. Caveat I found: a job with `environment: prod` changes the `sub` claim, so the trust condition must match it.

**8. How does Terraform state locking work here?**
State in an S3 bucket (versioned, encrypted, public access blocked) and a DynamoDB table with a lock row per apply, so two applies cannot run at once. `infra/bootstrap/main.tf` creates both with local state first.

**9. What did the Trivy scan find, and what did you do?**
3 HIGH CVEs in starlette (pulled in by an old FastAPI) plus OpenSSL fixes in the base image. I bumped FastAPI and added `apt-get upgrade` to the image. Before and after outputs: `docs/evidence/trivy-before-fix.txt`, `trivy.txt`. CI fails on fixable HIGH or CRITICAL.

**10. Why a non-root container and a read-only filesystem?**
If the app is compromised, the attacker is uid 10001 on a read-only filesystem, with no privilege escalation. `Dockerfile` (`USER 10001`) and `k8s/base/deployment.yaml` (`securityContext`).

**11. Why tag images with the commit SHA and not `latest`?**
`latest` moves, so you cannot tell what runs or roll back. `sha-<7>` names the exact commit. Rollback is "deploy the previous tag".

**12. What is GitOps? How is it different from CI pushing to the cluster?**
Git holds the desired state and a controller in the cluster (Argo CD) pulls and applies it. CI needs no cluster credentials. Drift is corrected (`selfHeal`). Rollback is a `git revert`. `k8s/argocd/application.yaml`.

**13. How does a release reach the cluster?**
Push to main, CI builds and pushes `ghcr.io/panmanzee/aws-delivery-platform:sha-<7>`, the `bump` job commits the tag into `k8s/base/kustomization.yaml`, Argo CD syncs. The bump commit uses `GITHUB_TOKEN`, so it does not trigger another CI run (no loop).

**14. Explain SLI, SLO, error budget.**
SLI: share of requests that are not 5xx. SLO: 99.5% over 30 days. Budget: the remaining 0.5%. When the budget is spent, reliability work comes before features. `monitoring/rules/slo.yml`.

**15. Why a burn-rate alert with two windows?**
Burn rate 14.4 would spend the 30-day budget in about 2 days. The 1h window proves the problem is sustained. The 5m window makes the alert stop soon after the fix. Alerting on both avoids pages for short blips. `AvailabilityFastBurn`, tested by promtool in `monitoring/rules/slo_test.yml`.

**16. Tell me about an incident you handled.**
The drill in `docs/postmortem-2026-12-05.md`: a release set 50% of `/` requests to 500 while `/healthz` stayed green, so Kubernetes saw nothing wrong. Prometheus fired `AvailabilityFastBurn`, I reverted the commit in Git, Argo CD rolled it back and the alert cleared. The timeline has real timestamps from `docs/evidence/drill.txt`.

**17. What did the drill teach you?**
Health probes do not measure user errors, so SLO alerts catch what probes miss. Also: the error-ratio rule returns nothing when there are zero 5xx series (no data, not 0), which is fine for alerting but leaves an empty dashboard panel. A follow-up is a canary or an in-CI smoke test.

**18. How does Prometheus find the pods?**
Kubernetes service discovery with a Role that lets it list pods in `delivery`, and the `prometheus.io/scrape` annotation on the pod template. `k8s/monitoring/stack.yaml`.

**19. What would you change for real production?**
Real AWS env with a budget alarm (`docs/REAL-AWS.md`), ALB and ECR enabled, remote state per environment, branch protection and required reviews on `main`, image signing, alertmanager routing to a pager, a canary rollout (Argo Rollouts), and a staging environment.

**20. How would you keep AWS costs down?**
Practise on LocalStack, budget alarm first, one region, no NAT unless needed, destroy the same day, check for leftovers (EIPs, EBS, logs). `docs/cost.md`.
