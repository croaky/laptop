---
name: commit
description: Create a git commit
---

Stage the changes and commit. Write the message by the Commits and Change descriptions sections of AGENTS.md. In short:

- Subject: `scope: imperative summary`, lowercase except proper nouns, about 50 characters, no trailing period. Name the page, report, or job, not a term the change makes up. Take scope names from `git log`, not its style.
- Body, wrapped at 72: write for an engineer on their first day who did not see this conversation. In order: the need, what users see, how it works (name each table, job, and page with its kind), and next steps.
- Take facts from this conversation, but do not cite it.
- Last, one trailer block: `Requested-by:` when somebody other than me asked (who, where, when), and `Fixes:` for each production error.
- Write in Simplified Technical English. STE limits a sentence, not the message.

Then, push.
If needed, `soc edit` so the description follows the above rules.
