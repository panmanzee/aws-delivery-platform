#!/usr/bin/env bash
# usage: smoke-test.sh <image>; runs the container and checks /, /healthz, /metrics and the non-root user.
# Used by verify-all.sh and by the image job in ci.yml, so both run the same check.
set -euo pipefail
if [ $# -ne 1 ] || [ -z "$1" ]; then echo "usage: smoke-test.sh <image>" >&2; exit 2; fi
IMG=$1
PORT=${SMOKE_PORT:-18080}
NAME=adp-smoke
trap 'docker rm -f "$NAME" >/dev/null 2>&1 || true' EXIT
docker rm -f "$NAME" >/dev/null 2>&1 || true
docker run -d --name "$NAME" -p "$PORT:8080" "$IMG" >/dev/null
ok=0
for _ in $(seq 1 20); do
  if curl -sf "localhost:$PORT/healthz" >/dev/null; then ok=1; break; fi
  sleep 1
done
[ "$ok" = 1 ] || { echo "smoke test: /healthz never answered" >&2; docker logs "$NAME" >&2; exit 1; }
curl -sf "localhost:$PORT/" >/dev/null
curl -sf "localhost:$PORT/healthz"; echo
curl -sf "localhost:$PORT/metrics" | grep -E '^http_requests_total'
user=$(docker inspect "$NAME" --format '{{.Config.User}}')
[ "$user" = "10001" ] || { echo "smoke test: container runs as '$user', expected 10001" >&2; exit 1; }
echo "user=$user"
