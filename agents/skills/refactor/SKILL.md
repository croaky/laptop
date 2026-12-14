---
name: refactor
description: Make it simpler and more resilient, if possible
---

Review `git diff origin/main...HEAD` (against `origin/main`, not local `main`). Read the surrounding files, callers, sibling implementations, and related docs before you decide.

Check the change for simplicity and resilience:
- Cut unnecessary code: defensive checks that callers guarantee or that fail cleanly downstream, overly generic functions, small one-use helpers, and redundant or low-value tests.
- Find bugs and weak spots: edge cases, nil/null or timezone handling, error handling, query cost or missing indexes, and drift from sibling patterns.
- Check names, inline docs, and user-facing docs for clarity, consistency, and STE.
- Review the change description and comments (`soc show`) for accuracy, brevity, and stale notes.

Apply clear improvements, commit, and push without `--wait`. While CI runs, tighten the change description with `soc edit` (in STE) and edit or delete stale change comments. Verify CI passes, and fix any failure.

If no code edits are worthwhile, still fix stale comments or description mismatches. Report the areas you checked and any borderline trade-offs you chose not to change.
