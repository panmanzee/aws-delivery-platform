#!/usr/bin/env bash
# Shift-left DevSecOps checks: Python SAST (bandit), dependency SCA (pip-audit),
# and repository secret scanning (trivy fs --scanners secret).
# Used by verify-all.sh and by the security job in .github/workflows/ci.yml.
set -euo pipefail
cd "$(dirname "$0")/.."

TRIVY=aquasec/trivy:0.58.1@sha256:ab70a02200597efa04748f210f793936eb647cbcdb0ea69cc30b226d6f5a22c7

echo "== bandit SAST (app/)"
bandit -r app -ll -q

echo "== pip-audit SCA (requirements.txt)"
pip-audit -r requirements.txt --strict --progress-spinner off

echo "== trivy secret scan (working tree)"
docker run --rm -v "$PWD:/w" -w /w "$TRIVY" fs --scanners secret --severity HIGH,CRITICAL \
  --exit-code 1 --quiet --skip-dirs '**/.terraform' --skip-dirs '**/.venv' .
