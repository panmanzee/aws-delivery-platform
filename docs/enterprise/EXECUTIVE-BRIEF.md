# Executive Summary: AWS Delivery Platform

| Field | Value |
| --- | --- |
| Summary | Automated, security-gated software delivery platform for `delivery-api` covering CI/CD, OWASP Top 10 controls, supply chain provenance, Infrastructure as Code, GitOps, and SLO-based incident response. |
| Created | 2026-12-17 |
| Status | Implemented (LocalStack, KIND and a one-day real-AWS run verified) |
| Owner | Pongpanot Sribenjaluk |
| Repository | [panmanzee/aws-delivery-platform](https://github.com/panmanzee/aws-delivery-platform) |

## Overview
Manual deployments introduce configuration drift, undetected security vulnerabilities, and slow incident recovery. The AWS Delivery Platform standardizes service delivery into a single automated pipeline: every code change is tested, scanned for security defects and exposed credentials, packaged into a hardened container with a Software Bill of Materials (SBOM) and build provenance attestation, and promoted declaratively via GitOps only after all gates pass.

## Business & Operational Outcomes
- **Automated Release Governance:** Eight parallel CI jobs enforce code quality, unit tests, static security analysis (SAST), dependency auditing (SCA), secret detection, Infrastructure-as-Code scanning, container CVE scanning, and live container smoke tests prior to image promotion.
- **Application & Network Defense-in-Depth:** The API enforces defensive HTTP security headers, disables public OpenAPI endpoints by default, applies per-client rate limiting, sanitizes request identifiers and error responses, runs as a non-root read-only container, and isolates pod traffic via a default-deny Kubernetes `NetworkPolicy`.
- **Measured Incident Recovery:** Multi-window SLO burn-rate alerting (`99.5%` availability target) was validated through a live fault-injection drill, triggering `AvailabilityFastBurn` and confirming clean GitOps rollback recovery via `git revert`.

## Delivery Lifecycle & Ownership
| Phase | Objective | Owner | Primary Artifact |
| --- | --- | --- | --- |
| 1. Requirements | Define scope, functional targets, security controls, and acceptance criteria. | Platform Engineering | [PRD.md](PRD.md) |
| 2. Architecture | Document system design, trust boundaries, and architectural trade-offs. | Cloud / Platform Engineering | [DESIGN.md](DESIGN.md), [docs/adr/](../adr/) |
| 3. Implementation | Build hardened FastAPI service, Terraform modules, Kubernetes manifests, and CI/CD pipeline. | Software & DevSecOps Engineering | `app/`, `infra/`, `k8s/`, `.github/workflows/ci.yml` |
| 4. Verification | Execute automated tests, OWASP Top 10 control audit, and container/IaC scans. | Security & QA | [owasp-top10.md](../security/owasp-top10.md), `docs/evidence/` |
| 5. Operations | Maintain incident/security runbooks and validate recovery through fault drills. | SRE / Operations | [SOP-INCIDENT-AND-SECURITY.md](SOP-INCIDENT-AND-SECURITY.md), [postmortem-2026-12-05.md](../postmortem-2026-12-05.md) |

## Environment & Scope Status
- **Verified in Execution:** Application test suite, OWASP Top 10 runtime controls, Bandit SAST, `pip-audit` SCA, Trivy container/IaC/secret scans with SARIF Code Scanning, SPDX SBOM generation, SLSA build provenance workflow, KIND + Argo CD GitOps reconciliation, Prometheus/Grafana SLO alerting, and rollback drill.
- **Emulated and real-AWS:** AWS Terraform modules (VPC, subnets, EC2, IAM, OIDC, S3 state, DynamoDB lock) are applied and verified against LocalStack 3.8; the real-AWS environment (`infra/envs/aws`: VPC, NAT, ALB, 2 EC2, IAM, OIDC roles, ECR repo, budget) was applied once in `ap-southeast-7` on 2026-12-23 (42 resources, targets healthy, `/healthz` 200) and destroyed the same day. HTTPS and VPC-endpoint egress remain validate-only.
