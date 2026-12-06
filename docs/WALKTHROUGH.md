# Walkthrough: run the whole thing and see the same output

This walkthrough runs the checks, brings up a kind cluster that pulls the image from GHCR, shows Prometheus scraping it, and repeats the incident drill. Every "expected output" block below is copied from a real run in `docs/evidence/`. Times and hashes differ on another run.

Needs: docker, terraform 1.9, python 3.12, an internet connection. About 3 GB of RAM for kind plus the monitoring pods (measured: `adp-control-plane 1.669GiB`, `docs/evidence/monitoring.txt`). Do not run this on a small machine at the same time as LocalStack.

## 0. Everything at once

```bash
bash scripts/verify-all.sh; echo "exit=$?"
```

The script runs lint, tests, image build, smoke test, Trivy, promtool, `terraform fmt` and `validate` for three configurations, and the LocalStack apply. Any failing step stops it with a non-zero exit. Expected end of a good run: `ALL CHECKS PASSED` and `exit=0`. `docs/evidence/verify-all.txt` also shows a deliberate failure (an unused import) ending at the lint step with exit 1. Read that file once: a check that cannot fail proves nothing.

The rest of this page runs the parts one by one.

## 1. Tests and lint

```bash
pip install -r requirements-dev.txt
ruff check app tests && ruff format --check app tests
python -m pytest -q
```

Expected: `5 passed`. The tests check `/healthz`, the request counter, fault injection (`FAULT_ERROR_PERCENT=100` makes `/` return 500 while `/healthz` stays 200), that an unhandled exception is counted as a 5xx, and that random 404 paths share one `unmatched` label.

## 2. The pipeline and the registry

Push to `main`. In the Actions tab, the `image` job builds `ghcr.io/panmanzee/aws-delivery-platform:sha-<7>`, scans it with Trivy, and pushes it. The `bump` job then commits `deploy: image sha-<7>` that changes `newTag` in `k8s/base/kustomization.yaml`.

Check that the image is public (no login):

```bash
TOKEN=$(curl -s "https://ghcr.io/token?scope=repository:panmanzee/aws-delivery-platform:pull" | python3 -c 'import sys,json;print(json.load(sys.stdin)["token"])')
curl -s -o /dev/null -w "%{http_code}\n" -H "Authorization: Bearer $TOKEN" \
  -H "Accept: application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.v2+json" \
  https://ghcr.io/v2/panmanzee/aws-delivery-platform/manifests/sha-2db9237
```

Expected: `200`.

## 3. kind and Argo CD

```bash
bash scripts/kind-argocd.sh
```

Expected (`docs/evidence/kind-argocd.txt`): the application `Synced` and `Healthy`, two pods, and the GHCR image in the Deployment (no `kind load` step). The script waits up to 6 minutes and exits 1 if the application never reaches `Synced/Healthy`:

```
deployment.apps/delivery-api   2/2   ...   ghcr.io/panmanzee/aws-delivery-platform:sha-bfe8b71
{"status":"ok"}
```

## 4. Prometheus and Grafana

```bash
bash scripts/kind-monitoring.sh
```

`docs/evidence/monitoring.txt` shows Prometheus, Grafana and the load generator Running, the two scrape targets `up`, both alert rules loaded (`AvailabilityFastBurn`, `LatencyP95High`), and the Grafana search API returning the dashboard `delivery-api SLO` (uid `delivery-api-slo`). Request rate was about 7 requests per second, all code 200.

To check that a healthy service reads 0 and not "no data", see `docs/evidence/slo-healthy.txt` (both ratio rules return `0`, and the `path` label only holds `/` and `/healthz`).

To look at the graphs in a browser run `kubectl -n monitoring port-forward --address 127.0.0.1 svc/grafana 3000:3000` (anonymous viewer access is on, so keep it bound to localhost) and open `http://localhost:3000/d/delivery-api-slo`. The same dashboard JSON lives in `monitoring/grafana/delivery-api-slo.json`.

## 5. The incident drill

Follow the steps in `docs/incident-drill.md`. In short:

1. Add `FAULT_ERROR_PERCENT: "50"` to the container `env` in `k8s/base/deployment.yaml`, commit, push.
2. Watch with `bash scripts/drill-snapshot.sh <label>` every 40 seconds (it appends to `docs/evidence/drill.txt`).

Healthy:

```
=== baseline-healthy 2026-12-05T09:17:17Z
-- argo cd: Synced 5009fc319b22976f923358a14201363a015ccd85 Healthy
-- deployment env:
-- alerts: {"status":"success","data":{"alerts":[]}}
```

About 4 minutes after the push the pods carry the fault and the error ratio climbs. Alert `pending`, then `firing`:

```
=== fault-poll-17 2026-12-05T09:28:28Z
-- argo cd: Synced f61ad90c... Healthy
-- deployment env: [{"name":"FAULT_ERROR_PERCENT","value":"50"}]
-- error ratio 5m: 0.2315...   -- error ratio 1h: 0.0994...
-- alerts: AvailabilityFastBurn state "firing" (activeAt 2026-12-05T09:25:57Z)
```

3. Roll back with Git: `git revert <commit> && git push`. Argo CD syncs about 4 minutes later, the env is empty again, the 5m ratio falls, and the alert clears:

```
=== recover-poll-14 2026-12-05T09:37:36Z
-- argo cd: Synced 438e96a9... Healthy
-- deployment env:
-- error ratio 5m: 0.0482...
-- alerts: {"status":"success","data":{"alerts":[]}}
```

The full table with times is in `docs/postmortem-2026-12-05.md`.

## 6. Clean up

```bash
kind delete cluster --name adp
```

## 7. Terraform on LocalStack

```bash
bash scripts/localstack-apply.sh
```

Expected: `Apply complete! Resources: 29 added` and, afterwards, `terraform plan` exit code 2 (the known `metadata_options` drift). Outputs are in `docs/evidence/apply.txt` and `plan-after-apply.txt`. Running it on real AWS is covered in `docs/REAL-AWS.md`.

## If something goes wrong

- Pods in `ImagePullBackOff`: the tag in `k8s/base/kustomization.yaml` does not exist in GHCR yet, or the package is private. Run the check in step 2.
- Prometheus target missing: the pod needs the `prometheus.io/scrape: "true"` annotation and Prometheus needs its Role in the `delivery` namespace (`k8s/monitoring/stack.yaml`).
- `kind-argocd.sh` ends with `FAIL: Argo CD application is ...`: look at `kubectl -n argocd get application delivery-api -o yaml` (`status.conditions`). Usual causes are a missing GHCR tag or no network from the node.
- The kind node container is `Exited` after a pause (WSL stops Docker when no session is open): keep a session open and run `docker start adp-control-plane`.
