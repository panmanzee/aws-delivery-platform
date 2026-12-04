# Incident drill: error budget fast burn

Scenario: a bad release makes `/` return 500 for ~17% of requests.

## Signal
`AvailabilityFastBurn` (monitoring/rules/slo.yml): 5m and 1h error ratio both above 14.4 x 0.5% = 7.2%. At that rate a 30-day 99.5% budget is gone in ~2 days. The promtool test feeds this exact case (100 ok + 20 errors per minute) and expects the page; the second test (0 errors) expects no alert.

## Steps
1. Ack the page. Check `sum by (code) (rate(http_requests_total[5m]))`. One path or all?
2. What changed? Last deploy (GitHub Actions run / Argo CD sync history), last Terraform apply.
3. Mitigate first: roll back. Argo CD: `argocd app rollback delivery-api <id>` or revert the commit on main. EC2 path: redeploy the previous image tag (ECR tags are immutable).
4. Confirm: 5m error ratio back under 0.5%, alert resolves.
5. Write up: timeline, impact (budget used), root cause, one follow-up that prevents it (canary or a smoke test in CI).

## Drill status
Rule logic is tested with promtool (docs/evidence/promtool.txt). A live drill against a running Prometheus + app has not been done yet.
