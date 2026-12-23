# Product Requirements Document (PRD): AWS Delivery Platform (DevSecOps Edition)

| Field | Value |
| --- | --- |
| Document Owner | Platform & DevSecOps Engineering |
| Repository | [panmanzee/aws-delivery-platform](https://github.com/panmanzee/aws-delivery-platform) |
| Status | Approved for Implementation |
| Last Updated | 2026-12-17 |
| Target Audience | Engineering, Security (AppSec / SecOps), SRE, Engineering Management |

## 1. Executive Summary & Business Problem
Teams shipping web APIs frequently face three operational failure modes: manual deployments that drift from source control, security vulnerabilities discovered only after production release, and slow incident recovery caused by missing SLO alerting or runbooks. The **AWS Delivery Platform** establishes a repeatable, security-gated software delivery pipeline for a containerized Python (FastAPI) API (`delivery-api`) that enforces automated testing, static and dynamic security checks, supply chain provenance, Infrastructure as Code (IaC), GitOps deployment, and SLO-based incident response.

## 2. Stakeholders & Personas
- **Application Developers**: Push code via Pull Requests and expect fast, deterministic CI feedback on lint, unit tests, SAST, and dependency vulnerabilities.
- **Security / DevSecOps Engineers**: Require zero high/critical fixable CVEs, zero leaked secrets, OWASP Top 10 hardening, SPDX SBOMs, SLSA build provenance, and centralized SARIF visibility in GitHub Code Scanning.
- **Platform / SRE Engineers**: Operate the Terraform AWS baseline, Kubernetes GitOps reconciliation (Argo CD), Zero-Trust `NetworkPolicy`, and Prometheus/Grafana SLO burn-rate alerts.
- **Engineering Managers & Auditors**: Need clear requirement traceability, Architecture Decision Records (ADRs), verifiable execution evidence, and Standard Operating Procedures (SOPs) for incident and security response.

## 3. Functional Requirements
| ID | Requirement | Priority | Verification Method |
| --- | --- | --- | --- |
| FR-01 | Expose `GET /`, `GET /healthz`, and `GET /metrics` with Prometheus request counter, latency histogram, and security event metrics. | Must Have | `pytest`, `scripts/smoke-test.sh` |
| FR-02 | Build a minimal, non-root (`uid 10001`), digest-pinned container image and publish immutable `sha-<7>` tags to GHCR on `main`. | Must Have | `ci.yml` (`image` job), `scripts/smoke-test.sh` |
| FR-03 | Automate GitOps promotion by updating `k8s/base/kustomization.yaml` only after every CI, IaC, and security gate passes. | Must Have | `ci.yml` (`bump` job), Argo CD sync |
| FR-04 | Provision AWS baseline infrastructure (2-AZ VPC, private compute subnets, least-privilege SGs, IAM/OIDC roles, S3 state + DynamoDB lock) via Terraform, validated locally on LocalStack. | Must Have | `scripts/localstack-apply.sh`, `terraform validate` |
| FR-05 | Enforce multi-window SLO burn-rate alerting (`99.5%` availability, `p95 < 300ms`) excluding `/healthz` probes. | Must Have | `promtool test rules`, incident drill |

## 4. Security & Non-Functional Requirements (DevSecOps)
| ID | Requirement | Standard / Control | Verification Method |
| --- | --- | --- | --- |
| SEC-01 | Shift-left CI gates must block merge/deploy on Python SAST findings (Medium/High), vulnerable dependencies, or leaked secrets. | OWASP A03, A06, A07 | `scripts/security-scan.sh` (`bandit`, `pip-audit`, `trivy fs --scanners secret`) |
| SEC-02 | Container images must have zero fixable `HIGH`/`CRITICAL` CVEs and publish an SPDX SBOM plus SLSA build provenance attestation. | OWASP A06, A08, SLSA | `ci.yml` (`trivy image`, SBOM artifact, `actions/attest-build-provenance`) |
| SEC-03 | Application responses must enforce defensive HTTP security headers, disable OpenAPI docs by default, sanitize `X-Request-ID`, sanitize 500 errors, and apply per-client rate limiting. | OWASP A01, A03, A04, A05, A09 | `tests/test_app.py`, `scripts/smoke-test.sh` |
| SEC-04 | Kubernetes pods must run hardened (`runAsNonRoot`, `readOnlyRootFilesystem`, `drop: [ALL]`, `seccompProfile`) behind a default-deny `NetworkPolicy`. | OWASP A01, A05, A10 | `k8s/base/deployment.yaml`, `k8s/base/networkpolicy.yaml`, `scripts/iac-scan.sh` |
| SEC-05 | Security scan findings must be exported as SARIF and uploaded to GitHub Code Scanning. | SecOps Visibility | `ci.yml` (`github/codeql-action/upload-sarif`) |

## 5. Scope Boundaries
- **In Scope**: FastAPI service hardening, automated CI/CD & DevSecOps gates, LocalStack Terraform execution, real-AWS Terraform validation, KIND + Argo CD GitOps deployment, Prometheus/Grafana monitoring, incident drills, ADRs, and operational SOPs.
- **Out of Scope (Current Phase)**: Production-grade real-AWS operation (the environment was applied once as a one-day demo and destroyed; no long-running deployment), external WAF/CDN integration, and multi-cluster service mesh.

## 6. Success Metrics (KPIs)
- **CI Gate Coverage**: 100% of pushes to `main` gated by lint, unit tests, SAST, SCA, secret scan, IaC scan, container CVE scan, smoke test, and LocalStack apply.
- **Vulnerability SLA**: 0 unaccepted fixable `HIGH`/`CRITICAL` CVEs in container image or Python runtime dependencies.
- **Recovery Objective**: Alert detection + GitOps rollback recovery under 10 minutes during fault-injection drills.
