#!/usr/bin/env bash
# kind + argo cd sync of k8s/base. Exits non-zero if Argo CD never reaches Synced/Healthy.
set -euo pipefail
cd "$(dirname "$0")/.."
EV=docs/evidence; mkdir -p $EV
export DOCKER_CONFIG=${DOCKER_CONFIG:-/tmp/adp-dockercfg}; mkdir -p "$DOCKER_CONFIG"
[ -f "$DOCKER_CONFIG/config.json" ] || echo '{}' > "$DOCKER_CONFIG/config.json"

# kind goes to ~/.local/bin: no root needed
export PATH="$HOME/.local/bin:$PATH"
if ! command -v kind >/dev/null; then
  mkdir -p "$HOME/.local/bin"
  curl -sSfLo "$HOME/.local/bin/kind" https://kind.sigs.k8s.io/dl/v0.25.0/kind-linux-amd64
  chmod +x "$HOME/.local/bin/kind"
fi

kubectl() { docker exec -i adp-control-plane kubectl --kubeconfig /etc/kubernetes/admin.conf "$@"; }
kind get clusters | grep -q adp || kind create cluster --name adp --wait 120s 2>&1 | tail -3
kubectl create ns argocd 2>/dev/null || true
kubectl apply -n argocd --server-side -f https://raw.githubusercontent.com/argoproj/argo-cd/v2.13.2/manifests/install.yaml >/dev/null
kubectl -n argocd rollout status deploy/argocd-repo-server --timeout=300s
kubectl -n argocd rollout status statefulset/argocd-application-controller --timeout=300s
kubectl apply -f - < k8s/argocd/application.yaml

state=""
for _ in $(seq 1 60); do   # up to 6 minutes
  state=$(kubectl -n argocd get application delivery-api -o jsonpath='{.status.sync.status}/{.status.health.status}' 2>/dev/null || true)
  echo "argo cd: ${state:-no status yet}"
  [ "$state" = "Synced/Healthy" ] && break
  sleep 6
done

{
  echo "## kind nodes"; kubectl get nodes -o wide
  echo "## argo cd application"; kubectl -n argocd get application delivery-api -o jsonpath='{.status.sync.status} {.status.sync.revision} {.status.health.status}{"\n"}'
  echo "## delivery namespace"; kubectl -n delivery get deploy,pods,svc -o wide
  echo "## healthz from inside the pod"
  kubectl -n delivery exec deploy/delivery-api -- python -c "import urllib.request;print(urllib.request.urlopen('http://127.0.0.1:8080/healthz').read().decode())"
} 2>&1 | tee $EV/kind-argocd.txt

if [ "$state" != "Synced/Healthy" ]; then
  echo "FAIL: Argo CD application is '$state', expected Synced/Healthy" >&2
  exit 1
fi
