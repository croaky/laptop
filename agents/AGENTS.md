# Global agent rules

## Rex tab names

When `TERM_PROGRAM` is `rex` and `REX_BLOCK` is set, run
`rex window inspect` on your first turn to check the tab label.

Rename the tab only when the label matches `Window <hex>`, `~`, `/`,
or the basename of the current directory. Summarize the user's first
prompt in 1 to 3 lowercase words with no punctuation, then run
`rex window rename -- "<summary>"`.

Examples: `bulk email`, `newsletters`, `refresh research`,
`merge open laptop`, `rex tab names`, `infra pod recap`.

Keep any other label that is already on the tab.
