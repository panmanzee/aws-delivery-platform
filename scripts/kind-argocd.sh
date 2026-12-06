#!/usr/bin/env bash
# kind + argo cd sync of k8s/base. Exits non-zero if Argo CD never reaches Synced/Healthy.
set -euo pipefail
cd "$(dirname "$0")/.."
EV=docs/evidence; mkdir -p $EV
export DOCKER_CONFIG=${DOCKER_CONFIG:-/tmp/adp-dockercfg}; mkdir -p "$DOCKER_CONFIG"
[ -f "$DOCKER_CONFIG/config.json" ] || echo '{}' > "$DOCKER_CONFIG/config.json"

KIND_VERSION=v0.25.0
KIND_SHA256=b22ff7e5c02b8011e82cc3223d069d178b9e1543f1deb21e936d11764780a3d8  # kind-linux-amd64, from the release's .sha256sum
ARGO_VERSION=v2.13.2
ARGO_SHA256=f83402481b99cf804ddcc69acebf26eddbf433380a189fff395b6061ed4a83c9  # manifests/install.yaml at that tag

# kind goes to ~/.local/bin: no root needed
export PATH="$HOME/.local/bin:$PATH"
if ! command -v kind >/dev/null; then
  mkdir -p "$HOME/.local/bin"
  curl -sSfLo "$HOME/.local/bin/kind" "https://kind.sigs.k8s.io/dl/$KIND_VERSION/kind-linux-amd64"
  chmod +x "$HOME/.local/bin/kind"
fi
# verify the binary this script manages (a kind installed by a package manager is left alone)
if [ "$(command -v kind)" = "$HOME/.local/bin/kind" ]; then
  echo "$KIND_SHA256  $HOME/.local/bin/kind" | sha256sum -c - >/dev/null || { echo "kind binary checksum mismatch (expected $KIND_VERSION)" >&2; exit 1; }
fi

kubectl() { docker exec -i adp-control-plane kubectl --kubeconfig /etc/kubernetes/admin.conf "$@"; }
kind get clusters | grep -q adp || kind create cluster --name adp --wait 120s 2>&1 | tail -3
kubectl create ns argocd 2>/dev/null || true
# download first, verify the checksum, then apply the verified file
ARGO_MANIFEST=$(mktemp)
curl -sSfLo "$ARGO_MANIFEST" "https://raw.githubusercontent.com/argoproj/argo-cd/$ARGO_VERSION/manifests/install.yaml"
echo "$ARGO_SHA256  $ARGO_MANIFEST" | sha256sum -c - >/dev/null || { echo "Argo CD manifest checksum mismatch" >&2; exit 1; }
kubectl apply -n argocd --server-side -f - < "$ARGO_MANIFEST" >/dev/null
rm -f "$ARGO_MANIFEST"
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
