# Standard Operating Procedures (SOP): Security & Incident Operations

| Field | Value |
| --- | --- |
| Document ID | SOP-ADP-001 |
| Service | `delivery-api` / AWS Delivery Platform |
| Review Cadence | Quarterly or after any Sev-1/Sev-2 incident |
| Audience | On-Call SRE, DevSecOps Engineer, Engineering Lead |

---

## SOP-01: Triage a Failed CI Security Gate
**Trigger**: The `security`, `iac-scan`, or `image` (Trivy) job fails on a Pull Request or `main`.

1. **Identify the failing scanner** from the GitHub Actions run or the repository **Security -> Code scanning** tab (SARIF alerts).
2. **If `bandit` (SAST) failed**:
   - Inspect the flagged line in `app/`. Fix the insecure pattern (preferred).
   - Only if verified as a false positive, add a scoped inline `# nosec <rule_id>` comment with a written justification and require Security review on the PR.
3. **If `pip-audit` (SCA) or `trivy image` failed**:
   - Check whether a patched package or base image digest is available.
   - Regenerate pinned `requirements.txt` or update the SHA256 base digest in `Dockerfile`.
   - Re-run `bash scripts/security-scan.sh` and `bash scripts/verify-all.sh` locally to verify zero `HIGH`/`CRITICAL` findings.
   - If an upstream fix does not exist yet and risk is accepted temporarily, document the CVE ID, rationale, and expiry date in `.trivyignore` (requires Lead approval).
4. **If `trivy fs --scanners secret` failed**:
   - **Stop immediately** and execute **SOP-02** below. Never suppress a real secret finding.

---

## SOP-02: Leaked Secret Response & Credential Rotation
**Trigger**: Secret scanner flags a credential in a PR, commit, or log, or an engineer suspects credential exposure.

1. **Contain (Target: < 15 minutes)**:
   - Immediately revoke/rotate the exposed secret at the provider (GitHub PAT, AWS IAM role/session, registry token, etc.). Assume any pushed secret is compromised immediately.
2. **Eradicate**:
   - Remove the secret from the working tree and, if committed to a branch, rewrite history (`git filter-repo` or force-push clean branch) before merging.
   - Verify clean scan via `bash scripts/security-scan.sh`.
3. **Investigate**:
   - Audit provider access logs (AWS CloudTrail / GitHub Audit Log) for unauthorized usage during the exposure window.
4. **Document**:
   - File a brief post-incident note in `docs/` recording root cause, exposure window, and preventive guardrail added.

---

## SOP-03: Production SLO Burn Alert (`AvailabilityFastBurn`) & GitOps Rollback
**Trigger**: Prometheus fires `AvailabilityFastBurn` (5m/1h error ratio exceeds 14.4x burn rate on 99.5% SLO).

1. **Assess Blast Radius (Target: < 2 minutes)**:
   - Open Grafana (`delivery-api` SLO dashboard) and confirm 5xx spike is real traffic (note: `/healthz` is excluded from SLO ratios).
   - Check recent Argo CD sync history and `git log -n 5` on `main` for recent `deploy: image sha-...` or app commits.
2. **Execute Rollback (Target: < 5 minutes)**:
   - Revert the offending commit on `main` (`git revert <bad_sha> && git push origin main`) so Git remains the single source of truth.
   - For immediate mitigation during a Sev-1, trigger an Argo CD rollback to the last healthy revision, then follow with `git revert` to prevent auto-sync drift.
3. **Verify Recovery**:
   - Confirm `delivery-api` pods are `2/2 Ready` and `Synced/Healthy` in Argo CD.
   - Watch the 5m error ratio return to `0%` and `AvailabilityFastBurn` transition from `firing` -> `inactive`.
4. **Postmortem**:
   - Write a blameless postmortem within 48 hours (see [postmortem-2026-12-05.md](../postmortem-2026-12-05.md) for the standard template).

---

## SOP-04: Verify Container Supply Chain Provenance & SBOM
**Trigger**: Security audit, compliance check, or pre-production promotion of a GHCR image.

1. **Download SBOM**: Fetch the `delivery-api-sbom` artifact (`sbom.spdx.json`) from the corresponding GitHub Actions `ci.yml` run.
2. **Verify SLSA Build Provenance**:
   ```bash
   gh attestation verify oci://ghcr.io/panmanzee/aws-delivery-platform:sha-<7> \
     --owner panmanzee
   ```
3. **Confirm Digest Match**: Ensure the digest in `k8s/base/kustomization.yaml` (or running pod `imageID`) matches the attested GHCR image digest.

---

## SOP-05: Routine Security & Access Hygiene Audit (Quarterly)
1. Run `bash scripts/verify-all.sh` on a clean checkout and confirm `ALL CHECKS PASSED`.
2. Review `.trivyignore` and remove expired or newly patched exceptions.
3. Verify all GitHub Actions in `.github/workflows/*.yml` remain pinned to full 40-character commit SHAs.
4. Review AWS OIDC trust policy (`infra/modules/github-oidc/`) to confirm subject claim remains strictly scoped to `repo:panmanzee/aws-delivery-platform:environment:prod`.
