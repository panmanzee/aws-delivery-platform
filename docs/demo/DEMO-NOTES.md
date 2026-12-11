# Demo Recording Notes

Recorded on **2026-12-10** inside WSL2 Ubuntu (`Linux 6.6.87.2-microsoft-standard-WSL2`, Docker `29.1.3`) against a live `kind` cluster (`adp`, Kubernetes `v1.31.2`) using `vhs v2.0.0`, headless Chromium (`1350x900` for Argo CD, `1440x960` for Grafana/Prometheus) via Playwright, and `ffmpeg 6.1.1`.

## Output Artifacts

- `docs/demo/delivery.gif`: `1200x800`, `39.8 s` (the 42.2 s recording played at 1.06x, every frame kept), `2,157,317` bytes (`2.1 MiB`); `docs/demo/delivery.mp4` has the same frames (`1.9 MB`), `max_colors=192`, infinite loop (`-loop 0`).
- `docs/demo/record-demo.sh`: end-to-end runner orchestrating VHS terminal scenes, Playwright UI captures, and Prometheus polling.
- `docs/demo/scene-01-baseline.tape`, `scene-03-fault.tape`, `scene-04-firing.tape`, `scene-07-rollback.tape`, `scene-08-recovered.tape`: VHS terminal recordings against live `kubectl`, `git`, and `scripts/drill-snapshot.sh`.
- `docs/demo/capture-ui.mjs`: headless Chromium capture script over `kubectl port-forward` (reads Argo CD admin password from the file named by `ARGOCD_PW_FILE`, default `$HOME/.cache/adp-demo/argocd-pw`, never logged or displayed).
- `docs/demo/build-gif.sh`: normalizes terminal MP4s and UI PNGs to `1200x800` and encodes the final GIF via 2-pass `palettegen`/`paletteuse`.

## Prerequisites for a re-run

`vhs`, `ffmpeg`, Node 22 and Playwright with Chromium. The capture script loads Playwright from `PW_MODULE_PATH` and Chromium from `CHROME_PATH` (defaults point at the cache used for this recording); install with `npm i playwright && npx playwright install chromium` and set both variables. `record-demo.sh` keeps its working files in `$HOME/.cache/adp-demo` (override with `ADP_DEMO_CACHE`); the tapes use a `__CACHE__` placeholder that the script fills in.

## Exact Commands Run

```bash
# 1. Cluster, Argo CD, and monitoring setup (3m49s total)
bash scripts/kind-argocd.sh && bash scripts/kind-monitoring.sh

# 2. Live drill recording + GIF build
bash docs/demo/record-demo.sh
# Final Argo CD post-recovery screenshot & GIF stitch after port-forward refresh:
node docs/demo/capture-ui.mjs argocd "$HOME/.cache/adp-demo/frames/10-argocd-ok.png"
bash docs/demo/build-gif.sh "$HOME/.cache/adp-demo/frames" docs/demo/delivery.gif

# 3. Teardown
kind delete cluster --name adp
docker rm -f adp-git
```

## Measured Numbers & Timestamps (UTC)

### Cluster Baseline (`scripts/kind-argocd.sh` + `scripts/kind-monitoring.sh`)
- Cluster node: `adp-control-plane` Ready (`v1.31.2`, container memory `1.629GiB / 11.68GiB`).
- Argo CD (`v2.13.2`): `delivery-api` `Synced` at `194fa7ebb1b67e9bfcf315e050f2f5cef9c66793`, `Healthy`.
- `deployment.apps/delivery-api`: `2/2` Ready, image `ghcr.io/panmanzee/aws-delivery-platform:sha-ca09068`.
- In-pod health probe: `/healthz` returned `{"status":"ok"}`.
- Prometheus active targets: `2` `up` (`10.244.0.12:8080`, `10.244.0.13:8080`); `delivery-api-slo` rules loaded (`4` rules); baseline `code=200` rate `7.874 req/s`.
- Grafana dashboard provisioned: `delivery-api SLO` (`uid: delivery-api-slo`).

### Incident Drill Timeline (`2026-12-10`)
- `00:50:11Z` — Recording started (`record-demo.sh`).
- `00:50:17Z` — `drill-snapshot.sh baseline-healthy`: `Synced 194fa7ebb1b67e9bfcf315e050f2f5cef9c66793 Healthy`, empty `deployment env`, `ratio_errors_5m = 0`, `ratio_errors_1h = 0`, `alerts = []`.
- `00:50:47Z` — Fault commit `361f76d8328463e10faf8c0ca7217324fce8f4a0` (`FAULT_ERROR_PERCENT="50"`) synced by Argo CD and rolled out to `2/2` pods.
- `00:51:17Z` — First non-zero error ratios observed (`5m: 0.0589`, `1h: 0.0216`).
- `00:52:27.715745151Z` — `AvailabilityFastBurn` (`5m > 0.072` and `1h > 0.072`) became `pending`; observed at `00:52:32Z` (`5m: 0.2195`, `1h: 0.0837`).
- `00:54:33Z` — `AvailabilityFastBurn` entered `firing` after the `2m` `for` window (`5m: 0.3858`, `1h: 0.1383`).
- `00:54:50Z` — `drill-snapshot.sh fault-firing`: `Synced 361f76d8328463e10faf8c0ca7217324fce8f4a0 Healthy`, `FAULT_ERROR_PERCENT="50"`, `ratio_errors_5m = 0.4128`, `ratio_errors_1h = 0.1446`, `AvailabilityFastBurn` `firing`.
- `00:55:21Z` — `git revert --no-edit HEAD` (`7040cea2b9a2878a7753dc6e5624143ba7a73b2c`) synced by Argo CD and rolled out.
- `00:55:36Z` — Peak `5m` error ratio observed during drain (`5m: 0.5105`, `1h: 0.1582`).
- `00:59:52Z` — `AvailabilityFastBurn` cleared (`5m: 0.0415`, `1h: 0.1212`, `alerts: []`).
- `01:00:10Z` — `drill-snapshot.sh recovered`: `Synced 7040cea2b9a2878a7753dc6e5624143ba7a73b2c Healthy`, empty `deployment env`, `ratio_errors_5m = 0`, `ratio_errors_1h = 0.1197`, `alerts = []`.

## Notes & What Is Not Shown

- **Local Git mirror during drill:** After capturing the initial GitHub-synced Argo CD UI screenshot (`194fa7e`), Argo CD's `repoURL` was temporarily pointed to an in-network smart-HTTP git container (`adp-git`) cloned from `https://github.com/panmanzee/aws-delivery-platform.git` so the `FAULT_ERROR_PERCENT=50` commit and `git revert` could execute real Argo CD syncs without pushing fault commits to `origin/main`.
- **Port-forward timeout during initial run:** On the first full `record-demo.sh` run, the final screenshot (`10-argocd-ok.png`) hit a 30s navigation timeout because the long-lived `kubectl port-forward` to `argocd-server` dropped while idle during the 10-minute drill. It was immediately captured against the live recovered cluster with a fresh port-forward, and `record-demo.sh` was updated to refresh port-forwards before each UI capture phase (`start_pfs`).
- **Not shown in the GIF:** Cluster creation (`kind-argocd.sh`, `kind-monitoring.sh`), the multi-minute idle Prometheus polling intervals between rollout/firing/recovery, CI/verification checks (`scripts/verify-all.sh`), LocalStack Terraform (`scripts/localstack-apply.sh`), and `infra/envs/aws` (validated only, never run against real AWS).
