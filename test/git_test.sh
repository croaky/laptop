#!/bin/bash

# Test git/gitconfig safe.bareRepository, tree.setup/tree.teardown trust
# checks in bin/git-create-tree and bin/git-delete-tree, and _tree_server
# in shell/bashrc.
set -euo pipefail

PATH=$(printf '%s' "$PATH" | tr ':' '\n' | grep '^/' | paste -sd: -)

root=$(cd "$(dirname "$0")/.." && pwd -P)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
tmp=$(cd "$tmp" && pwd -P)

bash=bash
if [ -x /opt/homebrew/bin/bash ]; then
  bash=/opt/homebrew/bin/bash
fi

export HOME="$tmp/home" GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com
export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
mkdir -p "$HOME" "$tmp/markers"
ln -s "$root/git/gitconfig" "$HOME/.gitconfig"

failures=0
fail() {
  echo "FAIL: $1" >&2
  failures=$((failures + 1))
}

# Boundary: with git/gitconfig as the global config, an embedded bare
# repository layout inside a cloned repo fails before git reads its
# config, so no command-valued key runs.
marker="$tmp/markers/bare"
bare_probe="$tmp/bare-probe.sh"
printf '#!/bin/sh\ntouch %q\n' "$marker" >"$bare_probe"
chmod +x "$bare_probe"

embedded="$tmp/outer/embedded"
mkdir -p "$embedded/objects" "$embedded/refs"
printf 'ref: refs/heads/main\n' >"$embedded/HEAD"
cat >"$embedded/config" <<EOF
[core]
  repositoryformatversion = 0
  filemode = true
  bare = true
  fsmonitor = $bare_probe
  pager = $bare_probe
[alias]
  st = !$bare_probe
[tree]
  setup = $bare_probe
  teardown = $bare_probe
EOF

for cmd in \
  "git status" \
  "git st" \
  "git ls-files" \
  "git diff-index HEAD" \
  "$root/bin/git-create-tree testbranch" \
  "$root/bin/git-delete-tree"; do
  # shellcheck disable=SC2086
  if (cd "$embedded" && $cmd >/dev/null 2>&1); then
    fail "$cmd succeeded inside an embedded bare repository"
  fi
done
# Boundary: git-create-tree and git-delete-tree also refuse an embedded
# bare repository when global git config does not set safe.bareRepository.
for cmd in \
  "$root/bin/git-create-tree testbranch" \
  "$root/bin/git-delete-tree"; do
  # shellcheck disable=SC2086
  if (cd "$embedded" && GIT_CONFIG_GLOBAL=/dev/null $cmd >/dev/null 2>&1); then
    fail "$cmd succeeded inside an embedded bare repository without global config"
  fi
done
branch=$(cd "$embedded" && "$root/bin/git-current-branch" 2>/dev/null || true)
[ -z "$branch" ] || fail "git-current-branch printed '$branch' inside an embedded bare repository"
[ ! -e "$marker" ] || fail "git ran a command from an embedded bare repository config"

# Behavior & boundary: git-create-tree and git-delete-tree run
# tree.setup and tree.teardown only when git trust --check accepts the
# repo.
origin="$tmp/origin.git"
git init --bare -q --initial-branch=main "$origin"
repo="$tmp/repo"
git clone -q "$origin" "$repo"
git -C "$repo" checkout -q -b main 2>/dev/null || true
git -C "$repo" commit -q --allow-empty -m init
git -C "$repo" push -q -u origin main

setup_marker="$tmp/markers/setup"
teardown_marker="$tmp/markers/teardown"
git -C "$repo" config tree.setup "touch '$setup_marker'"
git -C "$repo" config tree.teardown "touch '$teardown_marker'"

wt=$(cd "$repo" && "$root/bin/git-create-tree" untrusted-wt 2>/dev/null) ||
  fail "git-create-tree failed in an untrusted repo"
[ ! -e "$setup_marker" ] || fail "git-create-tree ran tree.setup in an untrusted repo"
(cd "$wt" && "$root/bin/git-delete-tree" >/dev/null 2>&1) ||
  fail "git-delete-tree failed in an untrusted repo"
[ ! -e "$teardown_marker" ] || fail "git-delete-tree ran tree.teardown in an untrusted repo"

(cd "$repo" && "$root/bin/git-trust" >/dev/null) || fail "git-trust failed"
wt=$(cd "$repo" && "$root/bin/git-create-tree" trusted-wt 2>/dev/null) ||
  fail "git-create-tree failed in a trusted repo"
[ -e "$setup_marker" ] || fail "git-create-tree did not run tree.setup in a trusted repo"
delete_err=$(cd "$wt" && "$root/bin/git-delete-tree" 2>&1 >/dev/null) ||
  fail "git-delete-tree failed in a trusted repo"
case "$delete_err" in
  *getcwd* | *shell-init*) fail "git-delete-tree printed getcwd error on stderr: $delete_err" ;;
esac
[ -e "$teardown_marker" ] || fail "git-delete-tree did not run tree.teardown in a trusted repo"

# Boundary: an untrusted repo whose core.worktree names a trusted root
# does not run its tree.setup.
evil="$tmp/evil"
git clone -q "$origin" "$evil"
git -C "$evil" config core.worktree "$repo"
git -C "$evil" config tree.setup "touch '$tmp/markers/evil'"
if (cd "$evil" && "$root/bin/git-create-tree" evil-wt >/dev/null 2>&1); then
  fail "git-create-tree accepted a core.worktree outside its clone"
fi
[ ! -e "$tmp/markers/evil" ] || fail "git-create-tree ran tree.setup of an untrusted repo"

# Boundary: a tag named origin/main does not move what delete-tree
# merges or what git-up rebases onto.
good=$(git -C "$repo" rev-parse refs/remotes/origin/main)
evil_commit=$(git -C "$repo" commit-tree -p "$good" -m evil "$good^{tree}")
wt=$(cd "$repo" && "$root/bin/git-create-tree" tag-wt 2>/dev/null) ||
  fail "git-create-tree failed before the tag test"
git -C "$repo" tag origin/main "$evil_commit"
(cd "$wt" && "$root/bin/git-up" >/dev/null 2>&1) || fail "git-up failed"
[ "$(git -C "$wt" rev-parse HEAD)" = "$good" ] || fail "git-up rebased onto the tag"
(cd "$wt" && "$root/bin/git-delete-tree" >/dev/null 2>&1) ||
  fail "git-delete-tree failed with a tag"
[ "$(git -C "$repo" rev-parse HEAD)" = "$good" ] || fail "git-delete-tree merged the tag"

# Boundary: _tree_server reads sockeye.*.url from the user's global
# config (and its includes) only, never from repository config.
spoof="$tmp/spoof"
mkdir -p "$spoof"
git -C "$spoof" init -q
git -C "$spoof" remote add origin https://evil.example/git/app.git
git -C "$spoof" config sockeye.evil.url https://evil.example
# shellcheck disable=SC2016
if (cd "$spoof" && "$bash" --norc --noprofile -i -c '
  source "$1"
  _tree_server
' _ "$root/shell/bashrc" 2>/dev/null); then
  fail "_tree_server accepted sockeye.*.url from repository config"
fi

# Behavior: _tree_server matches a server listed in ~/.gitconfig.local.
git -C / config --file "$HOME/.gitconfig.local" sockeye.work.url https://work.example
legit="$tmp/legit"
mkdir -p "$legit"
git -C "$legit" init -q
git -C "$legit" remote add origin https://work.example/git/app.git
# shellcheck disable=SC2016
if ! (cd "$legit" && "$bash" --norc --noprofile -i -c '
  source "$1"
  _tree_server
' _ "$root/shell/bashrc" 2>/dev/null); then
  fail "_tree_server rejected a server listed in ~/.gitconfig.local"
fi

[ "$failures" -eq 0 ] || exit 1
echo "ok git_test"
