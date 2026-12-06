#!/usr/bin/env bash
# Grafana has no image renderer here, so the README screenshot is taken with headless Chromium (pinned image) that
# shares the kind node's network namespace: the Grafana Service (ClusterIP) is reachable from there, no port-forward.
# Run on the machine that hosts the kind cluster, after scripts/kind-monitoring.sh. Output: docs/img/grafana-dashboard.png
# usage: screenshot-dashboard.sh [minutes]   (time range shown, default 30)
set -euo pipefail
cd "$(dirname "$0")/.."
MIN=${1:-30}
CHROME=zenika/alpine-chrome@sha256:eb3378c1ed0079f94db054a5fe1aaa790a254ec0d6bbc67eda052420d86a179d # 124
export DOCKER_CONFIG=${DOCKER_CONFIG:-/tmp/adp-dockercfg}; mkdir -p "$DOCKER_CONFIG"
[ -f "$DOCKER_CONFIG/config.json" ] || echo '{}' > "$DOCKER_CONFIG/config.json"
mkdir -p docs/img
out=$(mktemp -d); chmod 777 "$out"
ip=$(docker exec adp-control-plane kubectl --kubeconfig /etc/kubernetes/admin.conf -n monitoring get svc grafana -o jsonpath='{.spec.clusterIP}')
docker run --rm --network container:adp-control-plane -v "$out:/out" "$CHROME" \
  --no-sandbox --disable-gpu --hide-scrollbars --window-size=1500,985 --virtual-time-budget=25000 \
  --screenshot=/out/grafana-dashboard.png "http://$ip:3000/d/delivery-api-slo/x?orgId=1&kiosk&from=now-${MIN}m&to=now" >/dev/null 2>&1
cp "$out/grafana-dashboard.png" docs/img/grafana-dashboard.png
ls -l docs/img/grafana-dashboard.png
