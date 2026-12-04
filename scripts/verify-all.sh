#!/usr/bin/env bash
# full local check: lint, tests, image, trivy, promtool, localstack
set -uo pipefail
cd "$(dirname "$0")/.."
EV=docs/evidence
mkdir -p "$EV"
export DOCKER_CONFIG=${DOCKER_CONFIG:-/tmp/adp-dockercfg}
mkdir -p "$DOCKER_CONFIG"; [ -f "$DOCKER_CONFIG/config.json" ] || echo '{}' > "$DOCKER_CONFIG/config.json"
pgrep dockerd >/dev/null || (setsid nohup dockerd >/tmp/dockerd.log 2>&1 < /dev/null &); sleep 2

command -v aws >/dev/null || pip3 install -q --break-system-packages awscli >/dev/null 2>&1
python3 -m venv /tmp/adp-venv && . /tmp/adp-venv/bin/activate
pip install -q -r requirements-dev.txt
{ ruff check app tests && ruff format --check app tests; } 2>&1 | tee "$EV/ruff.txt"
python -m pytest -q 2>&1 | tee "$EV/pytest.txt"
deactivate

docker build -t delivery-api:local . 2>&1 | tail -5 | tee "$EV/docker-build.txt"
docker image inspect delivery-api:local --format 'size={{.Size}} user={{.Config.User}}' | tee -a "$EV/docker-build.txt"
docker rm -f adp-smoke >/dev/null 2>&1
docker run -d --name adp-smoke -p 18080:8080 delivery-api:local >/dev/null; sleep 4
{ curl -s localhost:18080/healthz; echo; curl -s localhost:18080/metrics | grep -E '^http_requests_total'; } | tee "$EV/smoke.txt"
docker rm -f adp-smoke >/dev/null

docker run --rm -v /var/run/docker.sock:/var/run/docker.sock aquasec/trivy:0.58.1 image \
  --severity HIGH,CRITICAL --ignore-unfixed --no-progress delivery-api:local 2>&1 | tee "$EV/trivy.txt" | tail -25

docker run --rm -v "$PWD/monitoring/rules:/r" -w /r --entrypoint promtool prom/prometheus:v2.55.1 test rules slo_test.yml 2>&1 | tee "$EV/promtool.txt"
docker run --rm -v "$PWD/monitoring/rules:/r" -w /r --entrypoint promtool prom/prometheus:v2.55.1 check rules slo.yml 2>&1 | tee -a "$EV/promtool.txt"

terraform fmt -check -recursive infra > "$EV/tf-fmt.txt" 2>&1; echo "fmt exit code: $?" >> "$EV/tf-fmt.txt"
bash scripts/localstack-apply.sh
docker logs adp-localstack 2>&1 | tail -40 > "$EV/localstack-log-tail.txt"
docker rm -f adp-localstack >/dev/null
