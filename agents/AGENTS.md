# Global agent rules

## Rex tab names

On your first turn, run this command before you answer, even when the
user's prompt does not need a shell command:

```sh
[ "$TERM_PROGRAM" = "rex" ] && [ -n "$REX_BLOCK" ] && rex window inspect
```

The agent does not see `TERM_PROGRAM` or `REX_BLOCK` in its prompt
context, so it must check the shell environment on the first turn.

If the command prints a label that matches `Window <hex>`, `~`, `/`, or
the basename of the current directory, rename the tab. Summarize the
user's first prompt in 1 to 3 lowercase words with no punctuation, then
run `rex window rename -- "<summary>"`.

Examples: `bulk email`, `newsletters`, `refresh research`,
`merge open laptop`, `rex tab names`, `infra pod recap`.

Keep any other label that is already on the tab.
