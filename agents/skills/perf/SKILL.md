---
name: perf
description: Use Sockeye to find and fix slow requests, slow PostgreSQL queries and latency regressions. Verify improvements after deployment.
---

Read the project's `AGENTS.md`, database rules and deployment runbook.
Confirm the repo, Sockeye instance and active services. Stay within the
requested scope. For a review only, report the evidence and stop before edits.

## Find the work

Run `soc help perf`. Use the open findings if the installed CLI supports
them. Otherwise, build a work list for this run from the measurements below.
Do not invent finding IDs or run commands the CLI does not support.

- Run `soc deploy live --repo REPO` and `soc perf status REPO/SERVICE --json`.
  Check the source, coverage, gaps and loss before interpreting counts.
- Read `soc perf REPO/SERVICE --since 24h --json`. Compare with `--since 7d`
  and a comparable earlier window. Separate application requests from
  telemetry, health checks and long-lived streams.
- Record the route pattern, time bounds, release, count, errors and available
  p50, p95 and p99 values. Use `soc perf usage` for reach where available.

Use project targets first. Otherwise investigate recurring interactive
requests above 250 ms p95 or 1 s p99, or a 25% p95 regression.
Look for queries over 100 ms, pool waits over 25 ms or more than 20 queries
per request. These are investigation guides, not alert settings.
Check the sample size and route purpose. Do not change alert thresholds.
Rank by affected users, frequency and time lost. Group routes with one cause.

## Confirm the cause

Use `soc perf REPO/SERVICE -q 'route="GET /items/{id}"' --since 24h --diagnostics --json`.
Replace the example with the exact pattern from the route list.
Use `--from` and `--to` for fixed windows. Diagnostics cover only 48 hours.
Use `soc perf events` and `soc logs` for matching requests where available.
Events are selective. Missing counters are unknown. Do not infer a slow
request's cause from a route mean or a service-wide pool sample.

Trace the route through the Go handler to its SQL and external calls.
Separate pool wait, query execution, overlap and other work. Concurrent
query durations can sum to more than the request's elapsed time. Use the
wall-time split when available. Do not add summed SQL time to pool wait.

- For SQL, reproduce with representative parameters and production-sized
  data on a restored database. Start with `EXPLAIN`. Use
  `EXPLAIN (ANALYZE, BUFFERS)` to compare actual rows, estimates, loops,
  reads and spills. Check repeated calls and lock waits separately.
  `ANALYZE` executes the statement. Never analyze a production write.
  On production, use only approved, bounded, read-only checks with timeouts.
- For Go, use focused benchmarks, allocation counts and `pprof` where
  available. Measure rendering, serialization, subprocesses and external
  calls before blaming PostgreSQL.

Keep credentials, raw parameters and personal data out of reports.
If evidence is missing, identify the smallest useful measurement. Do not
guess at an index, cache, larger pool or larger machine.

## Fix, ship and verify

For each confirmed cause, run `createtree` and `soc edit`. Add a regression
test or benchmark. Make the smallest change that preserves behavior,
authorization and freshness. Compare the same workload before and after.
Reject changes that shift the cost elsewhere or increase errors.

Follow project approval and migration rules. Run the project checks.
Commit with the measurements, run `soc push --wait`, then `mergetree` on
green. Check for automatic deployment before running a manual deploy.
Verify the live SHA on the intended service. Link the change to the
finding if supported. Stop on a failed rollout and
follow the project's recovery procedure.

Compare complete, non-overlapping windows before and after the release.
Match traffic, route, status mix and sample size. A merge, a faster local
benchmark or no traffic does not prove production recovery. Resolve an
open finding only when the measurements meet its recovery rule.

Refresh the work list after each fix. Continue until no actionable item
remains. Do not retry a blocked item without new evidence. Report each
route, cause, change, live SHA, counts and before/after timings. Separate
verified fixes, items awaiting traffic, intentional costs and blockers.
Give the next check for each unresolved item.
