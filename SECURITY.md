# Security

Tier: tool that reads untrusted repositories.

`laptop` configures a macOS development workstation: shell startup
(`shell/bashrc`), Git config and helpers (`git/`, `bin/`), Neovim
(`vim/init.lua`), and `laptop.sh`. These tools run when the user enters
directories, switches worktrees, or opens files in cloned repositories.

Claude Security scans this repo. This file holds the permanent threat
model and accepted-risk boundaries. Active open findings live in
`todo/security/`, named `<severity>-<finding id>-<title>.md`.

## Trust boundary

The workstation user is trusted. A newly cloned repository is not
trusted.

`bin/git-trust` (`git trust`) gates every path that executes
repo-chosen code:

- `git trust` pairs a random token in `<root>/.git/laptop-trust` with a
  `laptop.trusted` entry in `~/.gitconfig.local`.
- `vim/init.lua` and `bin/goimportslocal` call
  `git trust --check-file FILE` before using a repo's `go.mod`,
  `tools.mod`, or local `dprint` config, so only tracked regular files
  in a trusted repo select tools or plugins.
- `bin/git-trust` clears the variables that
  `git rev-parse --local-env-vars` lists, so an inherited `GIT_DIR` or
  `GIT_INDEX_FILE` cannot select the index of another repo.
- `shell/bashrc` strips relative entries from `PATH` so a repo cannot
  shadow system commands.
- `shell/bashrc` sources completion files only from fixed directories.
  It does not run `make` for completion. Git completion keeps only
  names that bash reads as text, and drops names from the repo that git
  reads as options.
- `vim/init.lua` removes `vim-fugitive`'s `BufReadCmd index{,.lock}`
  handler, restricts `FugitiveIsGitDir` and `FugitiveGitDir` to
  canonical `.git` paths, and gates the `fugitive://*` handlers so an
  embedded bare-layout directory cannot run commands from its `config`.
  A `fugitive://` URL starts git only for a trusted repo.
- `vim/init.lua` starts `lua_ls` only for a trusted repo. It reads no
  tags file, clears netrw's URL handlers, and turns off the remote
  plugin providers.
- `vim/init.lua` lists the filetypes that load `ftplugin`, `indent`, and
  `syntax` files. Another file opens as plain text.
- `bin/nvim-bash` is Neovim's `shell`. It refuses Neovim's wildcard
  expansion, so a file or directory name runs no code.

## Adversaries

Most likely first:

1. The content of an untrusted cloned repository (`.git/config`, hooks,
   `go.mod`, `dprint.json`, filenames, or branch names).
2. The content of a sockeye change that somebody else pushed and that
   `co` or `createtree` opens.
3. A file that `laptop.sh` or `vim/sync-plugins.sh` downloads from a
   remote URL that can change.

## Accepted risks

Resolve scanner findings in these areas as `accepted_risk` instead of
adding defensive code:

- **Worktrees share repo trust**: `git trust` covers each worktree that
  links both ways with the trusted root, so it trusts every person who
  can push a change to that repo. Without this, every new change
  worktree would need a separate trust step. `README.md` and
  `bin/git-trust` state this when a user runs `git trust`.
- **Hosts blocklist over-blocking**: The remote hosts list that
  `bin/hostctl` fetches can block a domain the user needs (such as
  `github.com` or the sockeye host). `hostctl --unblock` removes a block
  immediately.
- **Local user compromise**: An attacker who already runs commands as
  the workstation user owns `~/.gitconfig.local`, `~/.bashrc`, and
  Neovim configuration.
