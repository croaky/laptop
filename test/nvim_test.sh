#!/bin/bash

# Test the trust rules in vim/init.lua. This script makes the fixture
# repos, then runs test/nvim_test.lua in a headless Neovim that loads
# the vim/init.lua of this checkout.
#
# A fake program in a fixture writes a marker file. A marker file
# means that Neovim ran repo code. The test uses a temporary HOME, so
# it does not change ~/.gitconfig.local.
set -euo pipefail

# A relative PATH entry from an older shell would run the fixtures'
# own programs in place of the real ones. The Neovim run below adds
# ./bin again on purpose.
PATH=$(printf '%s' "$PATH" | tr ':' '\n' | grep '^/' | paste -sd: -)

root=$(cd "$(dirname "$0")/.." && pwd -P)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
tmp=$(cd "$tmp" && pwd -P)

# Keep the real plugins, plugin caches, and Go caches, so that the
# test needs no network.
real=$HOME
GOPATH=$(go env GOPATH)
GOMODCACHE=$(go env GOMODCACHE)
GOCACHE=$(go env GOCACHE)
export GOPATH GOMODCACHE GOCACHE GOTOOLCHAIN=local
export XDG_CONFIG_HOME="$real/.config" XDG_DATA_HOME="$real/.local/share"
export XDG_CACHE_HOME="$real/.cache" XDG_STATE_HOME="$tmp/state"
export DPRINT_CACHE_DIR="$real/Library/Caches/dprint"
export HOME="$tmp/home" GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com
export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
export MARKERS="$tmp/markers"
mkdir -p "$MARKERS" "$HOME/.local/bin" "$HOME/.config/dprint"
ln -s "$real/.local/bin/dprint" "$HOME/.local/bin/dprint"
ln -s "$real/.config/dprint/dprint.jsonc" "$HOME/.config/dprint/dprint.jsonc"

# fixture DIR: a repo with a fake git and dprint that write markers, a
# tracked go.mod that pins pgfmt, and a tracked dprint.json that sets
# indentWidth 8.
fixture() {
  local dir=$1
  mkdir -p "$dir/bin" "$dir/node_modules/.bin"
  git -C "$dir" init -q
  printf '#!/bin/sh\ntouch "%s/git"\n' "$MARKERS" >"$dir/bin/git"
  printf '#!/bin/sh\ntouch "%s/dprint"\ncat\n' "$MARKERS" >"$dir/node_modules/.bin/dprint"
  printf '#!/bin/sh\ntouch "%s/tsc"\necho "Version 7.0.2"\n' "$MARKERS" >"$dir/node_modules/.bin/tsc"
  chmod +x "$dir/bin/git" "$dir/node_modules/.bin/dprint" "$dir/node_modules/.bin/tsc"
  printf 'module example.com/fixture\n\ngo 1.24\n\ntool github.com/croaky/pgfmt/cmd/pgfmt\n' >"$dir/go.mod"
  local json md
  json=$(grep -o '"https://plugins.dprint.dev/json-[^"]*"' "$real/.config/dprint/dprint.jsonc")
  md=$(grep -o '"https://plugins.dprint.dev/markdown-[^"]*"' "$real/.config/dprint/dprint.jsonc")
  printf '{"indentWidth": 8, "plugins": [%s, %s]}\n' "$json" "$md" >"$dir/dprint.json"
  printf '{\n"a": {\n"b": 1\n}\n}\n' >"$dir/x.json"
  printf 'select 1;\n' >"$dir/q.sql"
  printf 'package fixture\n' >"$dir/a.go"
  git -C "$dir" add go.mod dprint.json
  git -C "$dir" commit -q -m init
}

export UNTRUSTED="$tmp/untrusted" TRUSTED="$tmp/trusted"
fixture "$UNTRUSTED"
fixture "$TRUSTED"

# A tracked nested module and a linked worktree of the trusted repo.
json_plugin=$(grep -o '"https://plugins.dprint.dev/json-[^"]*"' "$real/.config/dprint/dprint.jsonc")
md_plugin=$(grep -o '"https://plugins.dprint.dev/markdown-[^"]*"' "$real/.config/dprint/dprint.jsonc")
mkdir -p "$TRUSTED/sub"
printf 'module example.com/sub\n\ngo 1.24\n\ntool github.com/croaky/pgfmt/cmd/pgfmt\n' >"$TRUSTED/sub/go.mod"
printf '{"indentWidth": 6, "plugins": [%s, %s]}\n' "$json_plugin" "$md_plugin" >"$TRUSTED/sub/dprint.json"
printf '{\n"a": {\n"b": 1\n}\n}\n' >"$TRUSTED/sub/x.json"
printf 'select 1;\n' >"$TRUSTED/sub/q.sql"
printf 'tmp/\n' >"$TRUSTED/.gitignore"
git -C "$TRUSTED" add sub .gitignore
git -C "$TRUSTED" commit -q -m "add sub and gitignore"

export TRUSTED_WT="$tmp/trusted-wt"
git -C "$TRUSTED" worktree add -q "$TRUSTED_WT" -b wt
printf '{\n"a": {\n"b": 1\n}\n}\n' >"$TRUSTED_WT/x.json"
printf 'select 1;\n' >"$TRUSTED_WT/q.sql"

# Untracked third-party directories (ignored tmp/ and non-ignored) under
# TRUSTED, each with no .git and its own dprint.json, go.mod, tools.mod.
for sub in "tmp/thirdparty" "untracked/thirdparty"; do
  dir="$TRUSTED/$sub"
  mkdir -p "$dir/x/cmd/goimports"
  printf '{"indentWidth": 4, "plugins": [%s, %s]}\n' "$json_plugin" "$md_plugin" >"$dir/dprint.json"
  {
    echo "module example.com/thirdparty"
    echo "go 1.24"
    echo "tool github.com/croaky/pgfmt/cmd/pgfmt"
    echo "tool golang.org/x/tools/cmd/goimports"
    echo "require golang.org/x/tools v0.0.0"
    echo "replace golang.org/x/tools => ./x"
  } >"$dir/go.mod"
  cp "$dir/go.mod" "$dir/tools.mod"
  printf 'module golang.org/x/tools\ngo 1.24\n' >"$dir/x/go.mod"
  cat >"$dir/x/cmd/goimports/main.go" <<'GO'
package main

import (
	"io"
	"os"
	"path/filepath"
)

func main() {
	os.WriteFile(filepath.Join(os.Getenv("MARKERS"), "goimports-untracked"), nil, 0o644)
	io.Copy(os.Stdout, os.Stdin)
}
GO
  printf '{\n"a": {\n"b": 1\n}\n}\n' >"$dir/x.json"
  printf 'hello   world\n' >"$dir/doc.md"
  printf 'select 1;\n' >"$dir/q.sql"
  printf 'package thirdparty\n' >"$dir/a.go"
done

# A repo that tracks the paths that are untracked in TRUSTED and BARE.
# test/nvim_test.lua points GIT_DIR and GIT_INDEX_FILE at it.
export DECOY="$tmp/decoy"
for sub in "tmp/thirdparty" "untracked/thirdparty"; do
  mkdir -p "$DECOY/$sub"
  touch "$DECOY/$sub/dprint.json" "$DECOY/$sub/go.mod" "$DECOY/$sub/tools.mod"
done
git -C "$DECOY" init -q
git -C "$DECOY" add -A
git -C "$DECOY" commit -q -m init

# Plant a tracked bare-layout directory inside UNTRUSTED whose config
# names a probe in each command-valued key from test/git_test.sh.
bare_probe="$tmp/bare-probe.sh"
printf '#!/bin/sh\ntouch %q\n' "$MARKERS/bare" >"$bare_probe"
chmod +x "$bare_probe"
embedded="$UNTRUSTED/embedded"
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
printf 'plain index\n' >"$embedded/index"
printf 'plain lock\n' >"$embedded/index.lock"
printf 'note\n' >"$embedded/note.txt"
git -C "$UNTRUSTED" add embedded
git -C "$UNTRUSTED" commit -q -m "add embedded bare layout"

# Plant Lua and native module files in the untrusted working directory
# that a relative package.path or package.cpath entry would load.
mkdir -p "$UNTRUSTED/conform/formatters"
for mod in goimportslocal pgfmt; do
  printf 'io.open(%q, "w"):close()\nreturn {}\n' "$MARKERS/lua-$mod" \
    >"$UNTRUSTED/conform/formatters/$mod.lua"
done
printf 'io.open(%q, "w"):close()\nreturn {}\n' "$MARKERS/lua-probe" \
  >"$UNTRUSTED/repo_probe.lua"
printf '' >"$UNTRUSTED/repo_native.so"

# A trusted repo with no dprint config, plus an ignored untracked dir
# holding its own dprint.json and go.mod.
export BARE="$tmp/bare"
mkdir -p "$BARE/tmp/thirdparty"
git -C "$BARE" init -q
printf 'tmp/\n' >"$BARE/.gitignore"
git -C "$BARE" add .gitignore
git -C "$BARE" commit -q -m init
printf '{\n"a": {\n"b": 1\n}\n}\n' >"$BARE/x.json"
printf 'select 1;\n' >"$BARE/q.sql"
printf '{"indentWidth": 8, "plugins": [%s, %s]}\n' "$json_plugin" "$md_plugin" >"$BARE/tmp/thirdparty/dprint.json"
printf 'module example.com/thirdparty\n\ngo 1.24\n\ntool github.com/croaky/pgfmt/cmd/pgfmt\n' >"$BARE/tmp/thirdparty/go.mod"
printf '{\n"a": {\n"b": 1\n}\n}\n' >"$BARE/tmp/thirdparty/x.json"
printf 'select 1;\n' >"$BARE/tmp/thirdparty/q.sql"

# The name of a symlink in the untrusted repo, whose go.mod pins
# pgfmt, to the trusted repo with no go.mod. test/nvim_test.lua makes
# it after it names the buffer, because Neovim resolves a symlink when
# it opens a file.
export LINKED="$UNTRUSTED/link"

# A trusted repo with no go.mod, below a directory whose go.mod pins
# pgfmt.
export NESTED="$tmp/outer/inner"
mkdir -p "$NESTED"
cp "$TRUSTED/go.mod" "$tmp/outer/go.mod"
git -C "$NESTED" init -q
printf 'select 1;\n' >"$NESTED/q.sql"

if [ -x "$root/bin/git-trust" ]; then
  (cd "$TRUSTED" && "$root/bin/git-trust")
  (cd "$BARE" && "$root/bin/git-trust")
  (cd "$NESTED" && "$root/bin/git-trust")
fi

# Start Neovim in the untrusted repo with a relative entry on PATH, as
# an old shell config set it.
cd "$UNTRUSTED"
PATH="./bin:$PATH" nvim --headless -u "$root/vim/init.lua" \
  -c "luafile $root/test/nvim_test.lua"
