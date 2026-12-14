---
name: errs
description: Fix open sockeye errors
---

Run `soc error list --status open` for this repo. Inspect each open error with `soc error show <id>` and triage it.

I will take your recommendation on each error.

For each error that needs a code change, run `createtree`, fix the bug, and commit with a `Fixes: <id>` trailer. Push, run `mergetree`, and run `soc error resolve <id>`.

For an error that needs no code change, run `soc error resolve <id>`.

Continue until no open errors remain.
