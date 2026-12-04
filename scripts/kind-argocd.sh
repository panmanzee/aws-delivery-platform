#!/usr/bin/env bash
# kind + argo cd sync of k8s/base
set -uo pipefail
cd "$(dirname "$0")/.."
EV=docs/evidence; mkdir -p $EV
export DOCKER_CONFIG=/tmp/adp-dockercfg; mkdir -p $DOCKER_CONFIG; [ -f $DOCKER_CONFIG/config.json ] || echo '{}' > $DOCKER_CONFIG/config.json
B=/usr/local/bin
[ -x $B/kind ] || { curl -sLo $B/kind https://kind.sigs.k8s.io/dl/v0.25.0/kind-linux-amd64 && chmod +x $B/kind; }
kubectl() { docker exec -i adp-control-plane kubectl --kubeconfig /etc/kubernetes/admin.conf "$@"; }
kind get clusters | grep -q adp || kind create cluster --name adp --wait 120s 2>&1 | tail -3
kind load docker-image delivery-api:local --name adp 2>&1 | tail -1
kubectl create ns argocd 2>/dev/null
kubectl apply -n argocd --server-side -f https://raw.githubusercontent.com/argoproj/argo-cd/v2.13.2/manifests/install.yaml >/dev/null
kubectl -n argocd rollout status deploy/argocd-repo-server --timeout=300s
kubectl -n argocd rollout status statefulset/argocd-application-controller --timeout=300s
kubectl apply -f - < k8s/argocd/application.yaml
for i in $(seq 1 40); do
  s=$(kubectl -n argocd get application delivery-api -o jsonpath='{.status.sync.status}/{.status.health.status}' 2>/dev/null)
  echo "$s"; [ "$s" = "Synced/Healthy" ] && break; sleep 6
done | tail -1 > /tmp/argostate
{
  echo "## kind nodes"; kubectl get nodes -o wide
  echo "## argo cd application"; kubectl -n argocd get application delivery-api -o jsonpath='{.status.sync.status} {.status.sync.revision} {.status.health.status}{"\n"}'
  echo "## delivery namespace"; kubectl -n delivery get deploy,pods,svc -o wide
  echo "## healthz from inside the pod"
  kubectl -n delivery exec deploy/delivery-api -- python -c "import urllib.request;print(urllib.request.urlopen('http://127.0.0.1:8080/healthz').read().decode())"
} 2>&1 | tee $EV/kind-argocd.txt
