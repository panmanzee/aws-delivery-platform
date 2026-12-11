#!/usr/bin/env bash
# End-to-end live demo runner: kind + Argo CD + Prometheus/Grafana + fault drill + rollback + GIF build.
# Uses a local smart-HTTP git container on the kind network during the drill so origin/main is never modified.
set -euo pipefail
cd "$(dirname "$0")/../.."

export PATH="$HOME/.local/node/bin:$HOME/.local/bin:$PATH"
CACHE=${ADP_DEMO_CACHE:-$HOME/.cache/adp-demo}
FRAMES="$CACHE/frames"
LOG="$CACHE/drill-run.log"
mkdir -p "$FRAMES" "$CACHE/pw"
export ARGOCD_PW_FILE="$CACHE/argocd-pw"

# The tapes contain __CACHE__ in place of the cache directory; fill it in before handing the tape to vhs.
run_tape() {
  local tape
  tape=$(mktemp --suffix=.tape)
  sed "s#__CACHE__#$CACHE#g" "$1" > "$tape"
  VHS_NO_SANDBOX=1 vhs "$tape"
  rm -f "$tape"
}

# Ensure cluster is up (per docs/WALKTHROUGH.md)
docker start adp-control-plane >/dev/null 2>&1 || true
for _ in $(seq 1 30); do
  kubectl get pods -n argocd >/dev/null 2>&1 && break
  sleep 2
done
kubectl wait --for=condition=Ready pods --all -n argocd --timeout=120s
kubectl wait --for=condition=Ready pods --all -n delivery --timeout=120s
kubectl wait --for=condition=Ready pods --all -n monitoring --timeout=120s

# Ensure Argo CD starts synced to origin/main baseline
kubectl -n argocd patch application delivery-api --type=merge \
  -p '{"spec":{"source":{"repoURL":"https://github.com/panmanzee/aws-delivery-platform.git"}}}'
kubectl -n argocd annotate app delivery-api argocd.argoproj.io/refresh=hard --overwrite >/dev/null
kubectl -n argocd wait --for=jsonpath='{.status.sync.status}'=Synced app/delivery-api --timeout=60s
kubectl -n argocd wait --for=jsonpath='{.status.health.status}'=Healthy app/delivery-api --timeout=60s

# Prepare clean local git mirror BEFORE starting adp-git container (avoids stale bind-mount inode)
docker rm -f adp-git >/dev/null 2>&1 || true
rm -rf "$CACHE/git-serve" "$CACHE/git-work"
mkdir -p "$CACHE/git-serve"
git clone --bare https://github.com/panmanzee/aws-delivery-platform.git "$CACHE/git-serve/aws-delivery-platform.git" >/dev/null 2>&1
git --git-dir="$CACHE/git-serve/aws-delivery-platform.git" config http.receivepack true
git clone "$CACHE/git-serve/aws-delivery-platform.git" "$CACHE/git-work" >/dev/null 2>&1
git -C "$CACHE/git-work" config user.name "demo"
git -C "$CACHE/git-work" config user.email "demo@local"

cat > "$CACHE/git-http.py" <<'PY'
import http.server, os, subprocess, urllib.parse
ROOT = "/srv/git"
BIN = "/usr/libexec/git-core/git-http-backend"
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self): self.handle_git()
    def do_POST(self): self.handle_git()
    def handle_git(self):
        u = urllib.parse.urlsplit(self.path)
        env = os.environ.copy()
        env["GIT_PROJECT_ROOT"] = ROOT
        env["GIT_HTTP_EXPORT_ALL"] = "1"
        env["PATH_INFO"] = u.path
        env["QUERY_STRING"] = u.query
        env["REQUEST_METHOD"] = self.command
        env["CONTENT_TYPE"] = self.headers.get("Content-Type", "")
        cl = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(cl) if cl else b""
        env["CONTENT_LENGTH"] = str(len(body))
        p = subprocess.run([BIN], input=body, stdout=subprocess.PIPE, env=env)
        head, _, rest = p.stdout.partition(b"\r\n\r\n")
        if not rest and b"\n\n" in p.stdout:
            head, _, rest = p.stdout.partition(b"\n\n")
        status = 200
        hdrs = []
        for line in head.decode("latin1").splitlines():
            if line.lower().startswith("status:"):
                status = int(line.split()[1])
            elif ":" in line:
                k, v = line.split(":", 1)
                hdrs.append((k.strip(), v.strip()))
        self.send_response(status)
        for k, v in hdrs:
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(rest)
    def log_message(self, *args): pass
http.server.ThreadingHTTPServer(("0.0.0.0", 8080), H).serve_forever()
PY

docker run -d --name adp-git --network kind \
  -v "$CACHE/git-serve:/srv/git" \
  -v "$CACHE/git-http.py:/git-http.py:ro" \
  alpine:3.20 sh -c 'apk add --no-cache git git-daemon python3 >/dev/null && python3 /git-http.py' >/dev/null

for _ in $(seq 1 20); do
  kubectl -n argocd exec deploy/argocd-repo-server -- git ls-remote http://adp-git:8080/aws-delivery-platform.git HEAD >/dev/null 2>&1 && break
  sleep 2
done
kubectl -n argocd exec deploy/argocd-repo-server -- git ls-remote http://adp-git:8080/aws-delivery-platform.git HEAD >/dev/null

cat > "$CACHE/fault.patch" <<'PATCH'
--- a/k8s/base/deployment.yaml
+++ b/k8s/base/deployment.yaml
@@ -22,6 +22,9 @@ spec:
         - name: api
           image: ghcr.io/panmanzee/aws-delivery-platform
           imagePullPolicy: IfNotPresent
+          env:
+            - name: FAULT_ERROR_PERCENT
+              value: "50"
           ports: [{containerPort: 8080}]
           readinessProbe:
             httpGet: {path: /healthz, port: 8080}
PATCH

# Save Argo CD initial password to file (never echoed)
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d > "$CACHE/argocd-pw"
chmod 600 "$CACHE/argocd-pw"

# Helper to ensure port-forwards are fresh (long drills can exceed idle port-forward timeouts)
start_pfs() {
  kill "${PF_ARGO:-}" "${PF_GRAF:-}" "${PF_PROM:-}" 2>/dev/null || true
  kubectl -n argocd port-forward --address 127.0.0.1 svc/argocd-server 8443:443 >/tmp/pf-argo.log 2>&1 &
  PF_ARGO=$!
  kubectl -n monitoring port-forward --address 127.0.0.1 svc/grafana 3000:3000 >/tmp/pf-graf.log 2>&1 &
  PF_GRAF=$!
  kubectl -n monitoring port-forward --address 127.0.0.1 svc/prometheus 9090:9090 >/tmp/pf-prom.log 2>&1 &
  PF_PROM=$!
  for _ in $(seq 1 20); do
    (echo >/dev/tcp/127.0.0.1/8443) 2>/dev/null &&
    (echo >/dev/tcp/127.0.0.1/3000) 2>/dev/null &&
    (echo >/dev/tcp/127.0.0.1/9090) 2>/dev/null && break
    sleep 1
  done
}
trap 'kill "${PF_ARGO:-}" "${PF_GRAF:-}" "${PF_PROM:-}" 2>/dev/null || true' EXIT
start_pfs

: > "$LOG"
echo "=== START $(date -u +%FT%TZ)" | tee -a "$LOG"

# 1. Baseline terminal + Argo CD UI
run_tape docs/demo/scene-01-baseline.tape
node docs/demo/capture-ui.mjs argocd "$FRAMES/02-argocd-healthy.png"

# Point Argo CD Application to our local smart-HTTP git mirror for the drill
kubectl -n argocd patch application delivery-api --type=merge \
  -p '{"spec":{"source":{"repoURL":"http://adp-git:8080/aws-delivery-platform.git"}}}'
kubectl -n argocd annotate app delivery-api argocd.argoproj.io/refresh=hard --overwrite >/dev/null
sleep 3

# 2. Fault injection via Git + Argo CD sync
run_tape docs/demo/scene-03-fault.tape
echo "=== FAULT_SYNCED $(date -u +%FT%TZ)" | tee -a "$LOG"

# 3. Poll Prometheus until AvailabilityFastBurn fires
prom_q() {
  curl -s "http://127.0.0.1:9090/api/v1/$1"
}

fired=0
for i in $(seq 1 40); do
  r5=$(prom_q 'query?query=job:http_requests:ratio_errors_5m')
  r1h=$(prom_q 'query?query=job:http_requests:ratio_errors_1h')
  al=$(prom_q 'alerts')
  echo "poll-fault-$i $(date -u +%FT%TZ) r5=$r5 r1h=$r1h alerts=$al" >> "$LOG"
  if echo "$al" | grep -q '"state":"firing"'; then
    echo "=== ALERT_FIRING $(date -u +%FT%TZ)" | tee -a "$LOG"
    fired=1
    break
  fi
  sleep 15
done
[ "$fired" = 1 ] || { echo "AvailabilityFastBurn did not fire within timeout" >&2; exit 1; }

# Give Grafana 15s more to show a clear elevated plateau on the graph
sleep 15
start_pfs
run_tape docs/demo/scene-04-firing.tape
node docs/demo/capture-ui.mjs grafana "$FRAMES/05-grafana-firing.png"
node docs/demo/capture-ui.mjs prometheus "$FRAMES/06-prom-firing.png"

# 4. Rollback via git revert + Argo CD sync
run_tape docs/demo/scene-07-rollback.tape
echo "=== ROLLBACK_SYNCED $(date -u +%FT%TZ)" | tee -a "$LOG"

# 5. Poll Prometheus until AvailabilityFastBurn clears
cleared=0
for i in $(seq 1 45); do
  r5=$(prom_q 'query?query=job:http_requests:ratio_errors_5m')
  r1h=$(prom_q 'query?query=job:http_requests:ratio_errors_1h')
  al=$(prom_q 'alerts')
  echo "poll-recover-$i $(date -u +%FT%TZ) r5=$r5 r1h=$r1h alerts=$al" >> "$LOG"
  if echo "$al" | grep -q '"alerts":\[\]'; then
    echo "=== ALERT_CLEARED $(date -u +%FT%TZ)" | tee -a "$LOG"
    cleared=1
    break
  fi
  sleep 15
done
[ "$cleared" = 1 ] || { echo "AvailabilityFastBurn did not clear within timeout" >&2; exit 1; }

# Wait 15s for Grafana to reflect the resolved drop, then capture final scenes
sleep 15
start_pfs
run_tape docs/demo/scene-08-recovered.tape
node docs/demo/capture-ui.mjs grafana "$FRAMES/09-grafana-ok.png"
node docs/demo/capture-ui.mjs argocd "$FRAMES/10-argocd-ok.png"

echo "=== DONE $(date -u +%FT%TZ)" | tee -a "$LOG"
bash docs/demo/build-gif.sh "$FRAMES" docs/demo/delivery.gif
