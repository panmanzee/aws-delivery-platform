#!/usr/bin/env bash
# Static IaC scan: Trivy misconfiguration checks on infra/ (Terraform) and k8s/ (manifests).
# HIGH/CRITICAL fail the run. Accepted findings are inline `#trivy:ignore:<id> -- reason` comments in the Terraform
# or entries with a reason in .trivyignore. Used by verify-all.sh and by the iac-scan job in ci.yml.
set -euo pipefail
cd "$(dirname "$0")/.."
TRIVY=aquasec/trivy:0.58.1@sha256:ab70a02200597efa04748f210f793936eb647cbcdb0ea69cc30b226d6f5a22c7
for d in infra k8s; do
  echo "== trivy config $d"
  docker run --rm -v "$PWD:/w" -w /w "$TRIVY" config --severity HIGH,CRITICAL --exit-code 1 \
    --quiet --skip-dirs '**/.terraform' --ignorefile /w/.trivyignore "$d"
done
