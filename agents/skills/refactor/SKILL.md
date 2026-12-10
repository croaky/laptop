---
name: refactor
description: Make it simpler and more resilient, if possible
---

Review `git diff origin/main...HEAD` (against `origin/main`, not local `main`) and the surrounding files, packages, and interfaces.

Check whether the change makes sense, improves the system, and can be simpler or more resilient.
Cut net code where possible:
- Defensive checks that callers guarantee or that fail cleanly downstream.
- Overly generic functions and small one-use helpers.
- Redundant or low-value tests.

Check that new or changed names are idiomatic and inline docs are clear and in STE.

There may be no worthwhile edits. If so, say so and stop.

Otherwise, apply the edits, commit, and push without `--wait`. While CI runs, shorten the change description with `soc edit` (in STE) and edit or delete stale change comments. Then verify CI passes, and fix any failure.
