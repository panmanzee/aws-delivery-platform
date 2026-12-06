#!/usr/bin/env bash
# prometheus + grafana + load generator in the kind cluster made by kind-argocd.sh
set -euo pipefail
cd "$(dirname "$0")/.."
EV=docs/evidence; mkdir -p $EV
kubectl() { docker exec -i adp-control-plane kubectl --kubeconfig /etc/kubernetes/admin.conf "$@"; }
cm() { python3 - "$1" "$2" "$3" <<'PY'
import sys, json
name, key, path = sys.argv[1:4]
print(json.dumps({"apiVersion": "v1", "kind": "ConfigMap", "metadata": {"name": name, "namespace": "monitoring"}, "data": {key: open(path).read()}}))
PY
}
kubectl create ns monitoring 2>/dev/null || true
cm prometheus-rules slo.yml monitoring/rules/slo.yml | kubectl apply -f -
cm grafana-dashboard delivery-api-slo.json monitoring/grafana/delivery-api-slo.json | kubectl apply -f -
kubectl apply -f - < k8s/monitoring/stack.yaml
kubectl -n monitoring rollout status deploy/prometheus --timeout=240s
kubectl -n monitoring rollout status deploy/grafana --timeout=240s
kubectl -n monitoring rollout status deploy/loadgen --timeout=120s
sleep 45
{
  echo "## monitoring pods"; kubectl -n monitoring get pods
  echo "## prometheus targets"; kubectl -n monitoring exec deploy/prometheus -- wget -qO- 'http://localhost:9090/api/v1/targets?state=active'
  echo; echo "## rule groups"; kubectl -n monitoring exec deploy/prometheus -- wget -qO- 'http://localhost:9090/api/v1/rules'
  echo; echo "## request rate by code"; kubectl -n monitoring exec deploy/prometheus -- wget -qO- 'http://localhost:9090/api/v1/query?query=sum+by+(code)+(rate(http_requests_total%7Bjob%3D%22delivery-api%22%7D%5B1m%5D))'
  echo; echo "## grafana health + dashboard"; kubectl -n monitoring exec deploy/grafana -- wget -qO- 'http://localhost:3000/api/search?query=delivery'
  echo; echo "## memory"; docker stats --no-stream --format '{{.Name}} {{.MemUsage}}' adp-control-plane
} 2>&1 | tee $EV/monitoring.txt
