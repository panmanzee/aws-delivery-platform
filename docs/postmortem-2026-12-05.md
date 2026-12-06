# Postmortem: bad release burned the error budget (drill)

Date: 2026-12-05. Status: resolved. Type: planned drill on a kind cluster, not a customer incident. All times are UTC and come from `docs/evidence/drill.txt`.

## Summary

A release set `FAULT_ERROR_PERCENT=50` on the `delivery-api` Deployment. Half of the requests to `/` returned HTTP 500. `/healthz` stayed green, so Kubernetes kept every pod in service. Prometheus fired `AvailabilityFastBurn` about 7 minutes after the pods rolled. A `git revert` of the release commit restored the service, and the alert cleared about 9 minutes after the revert was pushed.

## Impact

For about 15 minutes (09:21 to roughly 09:36) around 23% of all requests to the Service failed (50% of `/`, which was about half of the traffic). The load came from a synthetic load generator, so no user was affected. At the measured rate the 30-day error budget (0.5%) would have run out in about 2 days.

## Timeline

| Time (UTC) | Event | Evidence |
|---|---|---|
| 09:17:17 | Baseline: Argo CD Synced at `5009fc3`, no env fault, no 5xx series, no alerts | `drill.txt` baseline-healthy |
| 09:17:27 | Bad release commit `3108065` pushed to `main` | git log |
| ~09:19 | CI pushes the image and its `bump` job adds commit `f61ad90` (image tag only) | git log |
| 09:21:37 | Argo CD synced `f61ad90`. New pods run with `FAULT_ERROR_PERCENT=50`. Probes pass, pods Ready | `fault-poll-7` |
| 09:22:18 | First 5xx ratio sample, 5m ratio 2.5% | `fault-poll-8` |
| 09:25:57 | Alert expression true (5m ratio above 7.2%, 1h ratio above 7.2%): `AvailabilityFastBurn` pending (`activeAt`) | `fault-poll-14` |
| 09:28:28 | Alert **firing** after the 2 minute `for`. 5m ratio 23.2%, 1h ratio 9.9% | `fault-poll-17` |
| 09:28:37 | Responder reverts `3108065` (`98d8215`) and pushes | git log |
| ~09:33 | Argo CD synced `438e96a`, env fault gone, pods replaced | `recover-poll-8` |
| 09:36:55 | 5m ratio 8.6%, alert still firing | `recover-poll-13` |
| 09:37:36 | 5m ratio 4.8%, `alerts: []`. **Resolved** | `recover-poll-14` |

Detection took about 7 minutes from pods rolling (09:21) to firing (09:28). Mitigation was started within 10 seconds of the page because this was a drill and the responder was watching. Recovery from push to resolved took 9 minutes.

## What went well

- The burn-rate alert caught an error that the health probes did not.
- Rollback was one `git revert`. Argo CD applied it with no manual `kubectl`.
- The CI `bump` commit and the revert did not conflict.

## What went badly

- Argo CD polls Git every 3 minutes by default, so about 4 minutes passed between push and new pods in both directions (09:17 to 09:21, 09:28 to 09:33). A webhook from GitHub would cut that.
- The alert stayed firing for about 4 minutes after the fix was live. The 5m window needs time to forget the errors. This is by design: it avoids flapping.
- The 5xx series does not exist until the first error happens, so `job:http_requests:ratio_errors_5m` returned no data on a healthy service. The alert still worked, but the dashboard panels were empty until then. Fixed on 2026-12-06 (see below).

## Root cause

The release changed behaviour of `/` (injected 50% failure through an environment variable) and no check in the pipeline exercised `/` under load. The readiness and liveness probes only call `/healthz`, which is a different code path.

## Action items

| Action | Owner | Why |
|---|---|---|
| Add a smoke test on `/` after deploy (CI or Argo CD hook) | me | Catch the failure before real traffic |
| Add a GitHub webhook to Argo CD | me | Cut detection-to-deploy delay |
| Make the error-ratio rule return 0 when there are no 5xx (`or vector(0)`) | me | Dashboards show a line on a healthy service. **Done 2026-12-06**, proof in `docs/evidence/slo-healthy.txt` |
| Use a canary rollout (Argo Rollouts) with the same SLO query as the gate | me | Limit the share of users hit |

## Notes on the drill

- A first attempt the same morning (`docs/evidence/drill-attempt1.txt`) fired the alert at 08:41 UTC, but the kind node container stopped before the rollback could be observed (the WSL session that kept Docker alive had ended). I restarted it and ran the whole drill again from a clean baseline. The numbers above are from the second run.
- Fault injection is part of the app (`app/main.py`, env `FAULT_ERROR_PERCENT`, default 0, tested in `tests/test_app.py`).

## Follow-up changes after a review (2026-12-06)

A code review of the repository found two measurement problems that also affect how this drill reads:
- The error ratio counted `/healthz` probe requests in the denominator. Probes are always 200, so they diluted the ratio. The numbers in this postmortem (for example 23% of requests) were measured before the fix; with probes excluded the same fault reads about twice as high (about 50% of the real requests failed, not 23% of all).
- Unhandled exceptions were not counted at all, because the metrics middleware never saw a response. Now an exception counts as a 500 and is re-raised. Metric labels use the route template instead of the raw URL, so random 404 paths cannot create unlimited time series.

## Rerun on 2026-12-06 (after the review fixes)

The drill was repeated on a fresh kind cluster against the fixed rules (probe traffic excluded from the error ratio) to produce the dashboard screenshot in the README. Raw polls: `docs/evidence/drill-rerun.txt`. Argo CD was refreshed by hand after each push (`argocd.argoproj.io/refresh=hard`) instead of waiting for the 3 minute poll, so the rollouts are faster than in the first run. All times UTC.

| Time | Event |
|---|---|
| 18:53:13 | Baseline: Synced at `73c9bbc`, ratio 0, no alerts |
| ~18:54 | Release commit `cb82f08` (`FAULT_ERROR_PERCENT=50`) synced, 5m ratio 2.5% in the first poll |
| 18:55:56 | `AvailabilityFastBurn` pending (5m ratio 18.8%) |
| 18:57:21 | Alert firing (5m ratio 32.6%) |
| ~18:59 | Revert `a1fdd02` pushed, synced by 19:00:14 |
| 19:05:08 | 5m ratio 0, `alerts: []`. Resolved |

The 5m ratio peaks at about 50%, not 23% as in the first run: `/healthz` probe traffic is no longer in the denominator, so half of the counted requests failing reads as 50%. Detection took about 3 minutes from the first error to firing; recovery took about 6 minutes after the revert push.
