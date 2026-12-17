# ADR 0008: Shift-Left DevSecOps Gates, Supply Chain Provenance, and Zero-Trust Pod Networking

## Status
Accepted (2026-12-17)

## Context
The delivery platform already ran Trivy container CVE scans, Trivy IaC misconfiguration scans, non-root containers, and SHA-pinned GitHub Actions. Advancing the platform to a full DevSecOps posture requires catching code, dependency, and secret issues earlier (shift-left), providing cryptographic supply chain transparency (SBOM + provenance), hardening the FastAPI runtime against OWASP Top 10 risks, and restricting pod-level network traffic.

## Decision
1. **Shift-Left Security Script (`scripts/security-scan.sh`)**: Combine `bandit` (Python SAST), `pip-audit` (Python SCA), and `trivy fs --scanners secret` into a single script shared by `verify-all.sh` and the new `security` job in `.github/workflows/ci.yml`.
2. **SARIF Code Scanning Integration**: Export Trivy IaC + secret results as SARIF and upload them via `github/codeql-action/upload-sarif` (pinned by commit SHA, job-scoped `security-events: write`) so findings surface in GitHub's Security tab.
3. **Supply Chain Artifacts**: Generate an SPDX JSON SBOM (`sbom.spdx.json`) on every container build and attach an SLSA Build Provenance Attestation via `actions/attest-build-provenance` on pushes to `main`.
4. **Application OWASP Hardening**: Add defensive HTTP headers, disable OpenAPI docs by default, sanitize `X-Request-ID`, sanitize 500 error responses, add a bounded per-client token-bucket rate limiter, and switch fault injection to `secrets.randbelow`.
5. **Zero-Trust Kubernetes `NetworkPolicy`**: Add `k8s/base/networkpolicy.yaml` (default-deny ingress/egress, allow TCP 8080 from `monitoring`/approved callers, allow DNS-only egress).

## Consequences
- **Positive**: Every release is gated by SAST, SCA, secret scanning, IaC scanning, container CVE scanning, OWASP runtime smoke tests, SBOM generation, and SLSA provenance before Argo CD can promote it.
- **Trade-offs**: Slightly longer CI wall-clock time (mitigated by running `security` in parallel with `app`, `terraform`, and `iac-scan`). Default `kindnet` CNI in `kind` does not enforce `NetworkPolicy` packet drops; live packet enforcement requires Calico/Cilium or EKS VPC CNI.
