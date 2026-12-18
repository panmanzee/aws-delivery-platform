# Executive Brief & Delivery Plan (Plain-English Overview)

> **Who this page is for:** Hiring managers, HR recruiters, business stakeholders, and non-technical reviewers who want to understand **what this project solves, why it matters, and how it is run like a real company** — without needing to read code. Full technical details live in [PRD.md](PRD.md), [DESIGN.md](DESIGN.md), [owasp-top10.md](../security/owasp-top10.md), and [SOP-INCIDENT-AND-SECURITY.md](SOP-INCIDENT-AND-SECURITY.md).

---

## 1. The Problem (In Plain English)
When a software team updates a web service manually, three expensive things go wrong:
1. **Human mistakes during deployment** cause outages because steps are missed or done differently each time.
2. **Security flaws or leaked passwords** accidentally reach customers because nobody checked every code change automatically.
3. **Slow recovery** when something breaks, because there is no clear alarm and no written recovery procedure.

## 2. What This Platform Delivers
The **AWS Delivery Platform** is an automated software factory with built-in safety gates:
- **Zero-touch, security-checked releases**: Every time a developer changes code, an automated assembly line tests the app, scans for security bugs and leaked secrets, checks the cloud configuration, packages the app safely, and attaches a tamper-proof receipt (SBOM & provenance) before anything can be deployed.
- **Built-in web security (OWASP Top 10)**: The service automatically adds browser security headers, hides internal developer pages, blocks traffic floods (rate limiting), sanitizes error messages so internal details never leak, and isolates network traffic so the app cannot be misused to attack other systems.
- **Proven outage recovery**: An automated alarm watches real user errors. During a live practice drill, a deliberately broken release triggered the alarm, the team rolled back with one Git command, and service recovered cleanly — documented in a written postmortem report.

## 3. Real-Company Delivery Plan & Team Ownership
| Phase | Plain-English Goal | Owner | Deliverable / Proof |
| --- | --- | --- | --- |
| **1. Requirements** | Agree on *what* we are building, *why*, and what success looks like. | Product / Platform Lead | [PRD.md](PRD.md) |
| **2. Architecture & Decisions** | Design *how* it works safely and document every trade-off (including cost & AWS vs. simulator). | Cloud / Platform Engineer | [DESIGN.md](DESIGN.md), [docs/adr/](../adr/) |
| **3. Build & Automated Security Gates** | Write the app, cloud blueprint, and automated quality/security checkpoints. | Software & DevSecOps Engineer | `app/`, `infra/`, `.github/workflows/ci.yml` |
| **4. Verification & Security Audit** | Prove every security rule works (OWASP Top 10, zero high/critical vulnerabilities, live container test). | Security / QA | [owasp-top10.md](../security/owasp-top10.md), `docs/evidence/` |
| **5. Operations & Incident Drills** | Write step-by-step emergency guides (SOPs) and rehearse a real outage rollback. | SRE / Operations | [SOP-INCIDENT-AND-SECURITY.md](SOP-INCIDENT-AND-SECURITY.md), [postmortem-2026-12-05.md](../postmortem-2026-12-05.md) |

## 4. Honest Status At-a-Glance
- **Proven & Running Today**: Application tests, OWASP hardening, automated security scans (SAST, dependency audit, secret scan, container CVE scan, IaC scan, SARIF dashboard), SBOM & build provenance, Kubernetes + Argo CD auto-deploy, Prometheus/Grafana alerts, and live rollback drill.
- **Simulated (No Paid AWS Account Yet)**: The AWS cloud setup (network, servers, permissions) runs against a local AWS simulator (LocalStack) and passes official Terraform validation; it has not yet been applied on a paid real AWS account.
