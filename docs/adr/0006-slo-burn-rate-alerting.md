# ADR 0006: Alert on error-budget burn rate, not on a fixed error percentage

Status: accepted

## Context
Health probes only call `/healthz`. In the drill, a release made half of the `/` requests fail with 500 and every probe stayed green. The service needs an alert based on what users see.

## Decision
- SLI: share of requests that do not return 5xx, excluding `/healthz` (probe traffic is always 200 and would hide errors by dilution). Unhandled exceptions are counted as 500 by the app middleware.
- SLO: 99.5% over 30 days, so the error budget is 0.5%.
- Alert `AvailabilityFastBurn` (`monitoring/rules/slo.yml`): both the 5 minute and the 1 hour error ratio are above 14.4 x 0.5% = 7.2%, for 2 minutes. At burn rate 14.4 the 30-day budget is gone in about 2 days.
- The ratio rules use `or vector(0)` for the 5xx part, so a healthy service reads 0, not "no data".
- Latency: `LatencyP95High`, p95 above 300 ms for 10 minutes (ticket, not page).
- Rules are tested with `promtool test rules` in CI (`monitoring/rules/slo_test.yml`).

## Consequences
- Short blips do not page; sustained problems do. The 1 hour window proves it is sustained, the 5 minute window makes the alert clear soon after the fix (about 4 minutes in the drill).
- Only one fast-burn alert exists. A slow-burn alert (for example burn rate 6 over 6 hours and 30 minutes) would catch slow leaks; it is not written yet.
- Low traffic makes ratios noisy. The thresholds assume steady traffic, which the load generator provides in the demo.
