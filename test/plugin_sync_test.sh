#!/bin/bash

# Test vim/sync-plugins.sh fail-closed lockfile verification.
set -euo pipefail

PATH=$(printf '%s' "$PATH" | tr ':' '\n' | grep '^/' | paste -sd: -)

root=$(cd "$(dirname "$0")/.." && pwd -P)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
tmp=$(cd "$tmp" && pwd -P)

export HOME="$tmp/home" GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com
export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
mkdir -p "$HOME" "$tmp/remotes/folke" "$tmp/remotes/example"

sync_script="$root/vim/sync-plugins.sh"
failures=0
fail() {
  echo "FAIL: $1" >&2
  failures=$((failures + 1))
}

# make_remote OWNER REPO FILE CONTENT: create a bare repo with one commit
# and print its commit SHA.
make_remote() {
  local owner=$1 name=$2 file=$3 content=$4
  local work="$tmp/work-$owner-$name"
  local bare="$tmp/remotes/$owner/$name.git"
  mkdir -p "$work/$(dirname "$file")" "$tmp/remotes/$owner"
  git -C "$work" init -q --initial-branch=main
  printf '%s\n' "$content" >"$work/$file"
  git -C "$work" add -A
  git -C "$work" commit -q -m init
  git clone --bare -q "$work" "$bare"
  git -C "$work" rev-parse HEAD
}

# Behavior: the repo's real vim/init.lua and vim/lazy-lock.json match.
"$sync_script" --check-lockfile "$root/vim/init.lua" "$root/vim/lazy-lock.json" ||
  fail "real vim/init.lua and vim/lazy-lock.json failed --check-lockfile"

# Behavior: syncing clones and checks out each plugin at its exact locked
# commit, and --verify succeeds.
lazy_sha=$(make_remote folke lazy.nvim lua/lazy.lua "return {}")
good_sha=$(make_remote example good-plugin lua/good.lua "return {}")

init1="$tmp/init1.lua"
lock1="$tmp/lock1.json"
lazy1="$tmp/lazy1"
cat >"$init1" <<'LUA'
require("lazy").setup({
	{ "example/good-plugin" },
	{ "junegunn/fzf", dir = "/opt/homebrew/opt/fzf" },
}, {
	lockfile = lockfile,
	install = { missing = false },
})
LUA
cat >"$lock1" <<EOF
{
  "good-plugin": { "branch": "main", "commit": "$good_sha" },
  "lazy.nvim": { "branch": "main", "commit": "$lazy_sha" }
}
EOF

LAZY_GIT_BASE="file://$tmp/remotes" "$sync_script" "$init1" "$lock1" "$lazy1" ||
  fail "sync failed on valid locked plugins"
"$sync_script" --verify "$init1" "$lock1" "$lazy1" ||
  fail "--verify failed after valid sync"
[ "$(git -C "$lazy1/good-plugin" rev-parse HEAD)" = "$good_sha" ] ||
  fail "good-plugin is not at its locked commit"

# Boundary: when a remote repo does not hold the locked commit, sync
# fails closed, names the plugin on stderr, runs no branch-tip code, and
# moves no staged plugin (including lazy.nvim and earlier plugins) into
# LAZY_ROOT.
marker="$tmp/evil-marker"
make_remote example evil-plugin plugin/evil.lua "io.open('$marker', 'w'):close()" >/dev/null
missing_sha="1111111111111111111111111111111111111111"

init2="$tmp/init2.lua"
lock2="$tmp/lock2.json"
lazy2="$tmp/lazy2"
cat >"$init2" <<'LUA'
require("lazy").setup({
	{ "example/good-plugin" },
	{ "example/evil-plugin" },
}, {
	lockfile = lockfile,
	install = { missing = false },
})
LUA
cat >"$lock2" <<EOF
{
  "evil-plugin": { "branch": "main", "commit": "$missing_sha" },
  "good-plugin": { "branch": "main", "commit": "$good_sha" },
  "lazy.nvim": { "branch": "main", "commit": "$lazy_sha" }
}
EOF

err2="$tmp/err2"
if LAZY_GIT_BASE="file://$tmp/remotes" "$sync_script" "$init2" "$lock2" "$lazy2" 2>"$err2"; then
  fail "sync succeeded when evil-plugin lacked its locked commit"
fi
grep -q "evil-plugin" "$err2" ||
  fail "error output did not name evil-plugin: $(cat "$err2")"
[ ! -e "$lazy2/evil-plugin" ] ||
  fail "failed sync left $lazy2/evil-plugin on disk"
[ ! -e "$lazy2/good-plugin" ] ||
  fail "failed sync moved earlier plugin $lazy2/good-plugin into lazy root"
[ ! -e "$lazy2/lazy.nvim" ] ||
  fail "failed sync moved $lazy2/lazy.nvim into lazy root"
[ ! -e "$marker" ] ||
  fail "branch-tip code in evil-plugin ran during sync"

# Boundary: a plugin in init.lua with no entry in lazy-lock.json stops
# the run and names the plugin.
init3="$tmp/init3.lua"
cat >"$init3" <<'LUA'
require("lazy").setup({
	{ "example/good-plugin" },
	{ "example/unpinned" },
}, { lockfile = lockfile })
LUA
err3="$tmp/err3"
if LAZY_GIT_BASE="file://$tmp/remotes" "$sync_script" "$init3" "$lock1" "$tmp/lazy3" 2>"$err3"; then
  fail "sync succeeded with an unpinned plugin in init.lua"
fi
grep -q "unpinned" "$err3" ||
  fail "error output did not name unpinned plugin: $(cat "$err3")"
[ ! -e "$tmp/lazy3/unpinned" ] ||
  fail "failed sync created $tmp/lazy3/unpinned"

# Boundary: a missing lockfile stops the run.
if LAZY_GIT_BASE="file://$tmp/remotes" "$sync_script" "$init1" "$tmp/no-lock.json" "$tmp/lazy4" 2>/dev/null; then
  fail "sync succeeded with no lockfile"
fi

[ "$failures" -eq 0 ] || exit 1
echo "ok plugin_sync_test"
