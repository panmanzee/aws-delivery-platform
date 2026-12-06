#!/usr/bin/env bash
# usage: drill-snapshot.sh <label>; appends Prometheus + Argo CD state to docs/evidence/drill.txt
set -euo pipefail
if [ $# -ne 1 ] || [ -z "$1" ]; then echo "usage: drill-snapshot.sh <label>" >&2; exit 2; fi
cd "$(dirname "$0")/.."
kubectl() { docker exec -i adp-control-plane kubectl --kubeconfig /etc/kubernetes/admin.conf "$@"; }
P() { kubectl -n monitoring exec deploy/prometheus -- wget -qO- "http://localhost:9090/api/v1/$1"; }
{
  echo "=== $1 $(date -u +%FT%TZ)"
  echo "-- argo cd: $(kubectl -n argocd get application delivery-api -o jsonpath='{.status.sync.status} {.status.sync.revision} {.status.health.status}')"
  echo "-- deployment env: $(kubectl -n delivery get deploy delivery-api -o jsonpath='{.spec.template.spec.containers[0].env}')"
  echo "-- error ratio 5m:"; P 'query?query=job:http_requests:ratio_errors_5m'; echo
  echo "-- error ratio 1h:"; P 'query?query=job:http_requests:ratio_errors_1h'; echo
  echo "-- alerts:"; P alerts; echo
} 2>&1 | tee -a docs/evidence/drill.txt
