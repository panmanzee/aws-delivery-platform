#!/usr/bin/env bash
# Full local check: lint, tests, image, Trivy, promtool, terraform fmt + validate, LocalStack apply.
# Any failing step fails the script (set -e + pipefail). Exit 0 only when everything passed.
set -euo pipefail
cd "$(dirname "$0")/.."
EV=docs/evidence
mkdir -p "$EV"
export DOCKER_CONFIG=${DOCKER_CONFIG:-/tmp/adp-dockercfg}
mkdir -p "$DOCKER_CONFIG"; [ -f "$DOCKER_CONFIG/config.json" ] || echo '{}' > "$DOCKER_CONFIG/config.json"
pgrep dockerd >/dev/null || { (setsid nohup dockerd >/tmp/dockerd.log 2>&1 < /dev/null &); sleep 3; }

# always remove test containers, also when a step fails
cleanup() { docker rm -f adp-smoke adp-localstack >/dev/null 2>&1 || true; }
trap cleanup EXIT
cleanup

TRIVY=aquasec/trivy:0.58.1@sha256:ab70a02200597efa04748f210f793936eb647cbcdb0ea69cc30b226d6f5a22c7
PROM=prom/prometheus:v2.55.1@sha256:2659f4c2ebb718e7695cb9b25ffa7d6be64db013daba13e05c875451cf51b0d3

command -v aws >/dev/null || pip3 install -q --break-system-packages awscli >/dev/null

echo "== lint + tests"
python3 -m venv /tmp/adp-venv
# shellcheck disable=SC1091
. /tmp/adp-venv/bin/activate
pip install -q -r requirements-dev.txt
{ ruff check app tests && ruff format --check app tests; } 2>&1 | tee "$EV/ruff.txt"
python -m pytest -q 2>&1 | tee "$EV/pytest.txt"
deactivate

echo "== image + smoke test"
docker build -t delivery-api:local . 2>&1 | tail -5 | tee "$EV/docker-build.txt"
docker image inspect delivery-api:local --format 'size={{.Size}} user={{.Config.User}}' | tee -a "$EV/docker-build.txt"
docker run -d --name adp-smoke -p 18080:8080 delivery-api:local >/dev/null
ok=0
for _ in $(seq 1 20); do
  if curl -sf localhost:18080/healthz >/dev/null; then ok=1; break; fi
  sleep 1
done
[ "$ok" = 1 ] || { echo "smoke test: /healthz never answered" >&2; docker logs adp-smoke >&2; exit 1; }
curl -s localhost:18080/ >/dev/null
{ curl -s localhost:18080/healthz; echo; curl -s localhost:18080/metrics | grep -E '^http_requests_total'; } | tee "$EV/smoke.txt"
docker rm -f adp-smoke >/dev/null

echo "== trivy (fails on fixable HIGH/CRITICAL)"
docker run --rm -v /var/run/docker.sock:/var/run/docker.sock -v "$PWD/.trivyignore:/.trivyignore:ro" "$TRIVY" image \
  --severity HIGH,CRITICAL --ignore-unfixed --no-progress --exit-code 1 \
  --ignorefile /.trivyignore delivery-api:local 2>&1 | tee "$EV/trivy.txt"

echo "== promtool"
docker run --rm -v "$PWD/monitoring/rules:/r" -w /r --entrypoint promtool "$PROM" check rules slo.yml 2>&1 | tee "$EV/promtool.txt"
docker run --rm -v "$PWD/monitoring/rules:/r" -w /r --entrypoint promtool "$PROM" test rules slo_test.yml 2>&1 | tee -a "$EV/promtool.txt"

echo "== terraform fmt + validate"
terraform fmt -check -recursive infra 2>&1 | tee "$EV/tf-fmt.txt"
: > "$EV/tf-validate.txt"
for d in infra/bootstrap infra/envs/localstack infra/envs/aws; do
  echo "## $d" >> "$EV/tf-validate.txt"
  rm -rf "$d/.terraform"   # a leftover S3-backend init from an earlier apply would make validate talk to LocalStack
  terraform -chdir="$d" init -backend=false -input=false -no-color >/dev/null
  terraform -chdir="$d" validate -no-color 2>&1 | tee -a "$EV/tf-validate.txt"
done

echo "== localstack apply"
bash scripts/localstack-apply.sh
docker logs adp-localstack 2>&1 | tail -40 > "$EV/localstack-log-tail.txt"
echo "ALL CHECKS PASSED"
