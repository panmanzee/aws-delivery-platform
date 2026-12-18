# System & Security Architecture Design Document: AWS Delivery Platform

| Field | Value |
| --- | --- |
| Document Owner | Platform & DevSecOps Engineering |
| Related PRD | [PRD.md](PRD.md) |
| OWASP Assessment | [owasp-top10.md](../security/owasp-top10.md) |
| Operational SOPs | [SOP-INCIDENT-AND-SECURITY.md](SOP-INCIDENT-AND-SECURITY.md) |

## 1. Architecture Overview
The platform separates concerns into four planes: **Source & CI/CD Security Plane** (GitHub + GitHub Actions), **Artifact & Supply Chain Plane** (GHCR + SPDX SBOM + SLSA Provenance), **Runtime & GitOps Plane** (Kubernetes + Argo CD + Zero-Trust `NetworkPolicy` + Prometheus/Grafana), and **Cloud Infrastructure Plane** (Terraform modules for AWS VPC, Compute, ECR, and GitHub OIDC, verified against LocalStack).

## 2. End-to-End DevSecOps Delivery Flow
1. **Developer PR / Push**: Triggers `.github/workflows/ci.yml` with top-level read-only permissions (`contents: read`).
2. **Shift-Left Security & Quality Gates (Parallel)**:
   - `app`: `ruff` lint/format + `pytest` (functional + OWASP security assertions).
   - `security`: `bandit` SAST on `app/`, `pip-audit` SCA on `requirements.txt`, `trivy fs --scanners secret`, plus SARIF upload to GitHub Code Scanning.
   - `iac-scan`: `trivy config` on `infra/` (Terraform) and `k8s/` (Kubernetes manifests).
   - `terraform` + `localstack-apply`: `terraform fmt`, `terraform validate`, and live `terraform apply` against LocalStack S3 backend + DynamoDB lock.
   - `shellcheck` + `slo-rules`: enforces `set -euo pipefail` across all scripts and runs `promtool check/test rules`.
3. **Hardened Image Build & Supply Chain (`image` job)**:
   - Multi-stage Docker build from SHA256-pinned `python:3.12-slim`, running as UID `10001`.
   - `trivy image` fails on any fixable `HIGH`/`CRITICAL` CVE.
   - Generates `sbom.spdx.json` artifact for dependency transparency.
   - Runs `scripts/smoke-test.sh` to verify `/`, `/healthz`, `/metrics`, UID `10001`, HTTP security headers, and disabled `/docs`.
   - On `main`, pushes `sha-<7>` tag to GHCR and attaches an **SLSA Build Provenance Attestation** via `actions/attest-build-provenance`.
4. **GitOps Promotion (`bump` job)**:
   - Runs strictly after all 8 verification jobs succeed, serialized via `concurrency: bump-main`.
   - Updates `k8s/base/kustomization.yaml` with the new immutable image tag; Argo CD reconciles the cluster declaratively.

## 3. Trust Boundaries & Defense-in-Depth
| Layer | Trust Boundary | Enforced Controls |
| --- | --- | --- |
| **Application (`app/main.py`)** | Untrusted HTTP clients -> FastAPI | Security headers (`nosniff`, `DENY`, `CSP`, `no-store`), disabled Swagger/OpenAPI by default, per-client token-bucket rate limiting (`429`), CRLF-safe `X-Request-ID`, sanitized 500 error responses. |
| **Container (`Dockerfile`)** | Host kernel -> Container process | Multi-stage build, pinned base digest, `apt-get upgrade`, non-root user `10001`. |
| **Pod (`k8s/base/deployment.yaml`)** | Cluster node -> Pod | `runAsNonRoot: true`, `readOnlyRootFilesystem: true`, `allowPrivilegeEscalation: false`, `capabilities.drop: [ALL]`, `seccompProfile: RuntimeDefault`, CPU/memory limits. |
| **Cluster Network (`k8s/base/networkpolicy.yaml`)** | Pod-to-Pod / Pod-to-Internet | Default-deny Ingress & Egress; explicit allow Ingress on TCP `8080` only from `monitoring` / labeled callers; Egress restricted strictly to kube-dns (`53/UDP`, `53/TCP`). |
| **Cloud / AWS (`infra/modules/`)** | Internet -> ALB -> Private EC2 -> AWS APIs | Private compute subnets, ALB-only ingress to app SG on `8080`, IMDSv2 required, encrypted EBS/S3, GitHub OIDC short-lived tokens scoped to `environment:prod`. |

## 4. Key Architectural Decisions
All major trade-offs are recorded as immutable ADRs in [docs/adr/](../adr/):
- [ADR 0001](../adr/0001-localstack-vs-real-aws.md): LocalStack emulation vs. real AWS boundary.
- [ADR 0002](../adr/0002-ghcr-vs-ecr.md): GHCR for CI/KIND vs. ECR module for real AWS.
- [ADR 0003](../adr/0003-gitops-pull-vs-push-deploy.md): Pull-based GitOps via Argo CD.
- [ADR 0005](../adr/0005-oidc-instead-of-access-keys.md): OIDC federation instead of static AWS keys.
- [ADR 0006](../adr/0006-slo-burn-rate-alerting.md): Multi-window SLO burn-rate alerting.
- [ADR 0008](../adr/0008-devsecops-gates-and-supply-chain.md): DevSecOps CI gates, SBOM/provenance, and Zero-Trust `NetworkPolicy`.
