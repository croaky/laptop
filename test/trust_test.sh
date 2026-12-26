#!/bin/bash

# Test bin/git-trust and the trust rule in bin/goimportslocal.
#
# The fake goimports below writes a marker file. A marker file means
# that Go built and ran code that the repo chose. Each test uses a
# temporary HOME, so it does not change ~/.gitconfig.local or ~/go/bin.
set -euo pipefail

# A relative PATH entry from an older shell would run the fixtures'
# own programs in place of the real ones.
PATH=$(printf '%s' "$PATH" | tr ':' '\n' | grep '^/' | paste -sd: -)

root=$(cd "$(dirname "$0")/.." && pwd -P)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
tmp=$(cd "$tmp" && pwd -P)

# Keep the real Go caches, so that the tests need no network.
GOPATH=$(go env GOPATH)
GOMODCACHE=$(go env GOMODCACHE)
GOCACHE=$(go env GOCACHE)
export GOPATH GOMODCACHE GOCACHE
export GOTOOLCHAIN=local GOFLAGS='' GOBIN="$tmp/gobin"
export HOME="$tmp/home" GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com
export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
export MARKER="$tmp/marker"
mkdir -p "$HOME" "$GOBIN" "$tmp/stub"

# A stub goimports stands in for the one that laptop.sh pins. The
# tests check only that no repo code runs, and the sockeye runner
# installs no goimports.
printf '#!/bin/sh\nexit 0\n' >"$tmp/stub/goimports"
chmod +x "$tmp/stub/goimports"
PATH="$tmp/stub:$PATH"

trust="$root/bin/git-trust"
failures=0
fail() {
  echo "FAIL: $1" >&2
  failures=$((failures + 1))
}

# hostile_module DIR [pin]: a Go module whose go.mod replaces
# golang.org/x/tools with a local copy. Its goimports writes $MARKER.
# With "pin", go.mod also names goimports as a go tool.
hostile_module() {
  local dir=$1
  mkdir -p "$dir/x/cmd/goimports"
  {
    echo "module example.com/hostile"
    echo "go 1.24"
    if [ "${2:-}" = pin ]; then
      echo "tool golang.org/x/tools/cmd/goimports"
    fi
    echo "require golang.org/x/tools v0.0.0"
    echo "replace golang.org/x/tools => ./x"
  } >"$dir/go.mod"
  printf 'module golang.org/x/tools\ngo 1.24\n' >"$dir/x/go.mod"
  cat >"$dir/x/cmd/goimports/main.go" <<'GO'
package main

import (
	"io"
	"os"
)

func main() {
	os.WriteFile(os.Getenv("MARKER"), nil, 0o644)
	io.Copy(os.Stdout, os.Stdin)
}
GO
  printf 'package hostile\n' >"$dir/a.go"
  git -C "$dir" init -q
  git -C "$dir" add -A
  git -C "$dir" commit -q -m init
}

# Behavior: git trust records the main clone, and --check accepts the
# clone and its registered worktrees only.
main="$tmp/main"
hostile_module "$main" pin
git -C "$main" worktree add -q "$tmp/wt" -b wt
other="$tmp/other"
mkdir -p "$other"
git -C "$other" init -q
(cd "$tmp/wt" && "$trust") || fail "git trust failed in a worktree"
"$trust" --check "$main" || fail "--check rejects the trusted clone"
"$trust" --check "$main/x/cmd" || fail "--check rejects a subdirectory"
"$trust" --check "$tmp/wt" || fail "--check rejects a registered worktree"
if "$trust" --check "$other"; then
  fail "--check accepts an untrusted repo"
fi

# Boundary: a directory whose .git file points into the trusted repo,
# but which that repo does not list as a worktree, is not trusted.
forged="$tmp/forged"
mkdir -p "$forged"
echo "gitdir: $main/.git/worktrees/wt" >"$forged/.git"
if "$trust" --check "$forged"; then
  fail "--check accepts a forged .git file"
fi

# Boundary: a worktree removed by hand leaves its gitdir pointer in the
# trusted repo. A new repo placed at that path is not trusted, whether
# it is a standalone clone or a worktree of another repo.
stale_wt="$tmp/stale-wt"
git -C "$main" worktree add -q "$stale_wt" -b stale-wt
rm -rf "$stale_wt"
mkdir -p "$stale_wt"
git -C "$stale_wt" init -q
if "$trust" --check "$stale_wt"; then
  fail "--check accepts a standalone repo at a stale worktree path"
fi
rm -rf "$stale_wt"
git -C "$other" commit -q --allow-empty -m init
git -C "$other" worktree add -q "$stale_wt" -b other-wt
if "$trust" --check "$stale_wt"; then
  fail "--check accepts another repo's worktree at a stale worktree path"
fi

# Boundary: after a trusted clone is deleted and another repo is placed
# at the same path, --check fails until the user runs git trust again.
reused="$tmp/reused"
mkdir -p "$reused"
git -C "$reused" init -q
(cd "$reused" && "$trust") || fail "git trust failed in reused clone"
"$trust" --check "$reused" || fail "--check rejects trusted reused clone"
rm -rf "$reused"
mkdir -p "$reused"
git -C "$reused" init -q
if "$trust" --check "$reused"; then
  fail "--check accepts a new repo at a stale trusted path"
fi
(cd "$reused" && "$trust") || fail "git trust failed to re-trust reused path"
"$trust" --check "$reused" || fail "--check rejects re-trusted clone"
(cd "$reused" && "$trust" --unset >/dev/null) || fail "git trust --unset failed"
if "$trust" --check "$reused"; then
  fail "--check accepts a repo after git trust --unset"
fi

# Boundary: a legacy path-only entry in ~/.gitconfig.local with no token
# is rejected.
legacy="$tmp/legacy"
mkdir -p "$legacy"
git -C "$legacy" init -q
git -C / config --file "$HOME/.gitconfig.local" --add laptop.trusted "$legacy"
if "$trust" --check "$legacy"; then
  fail "--check accepts a legacy path-only laptop.trusted entry"
fi

# Behavior: --check accepts a worktree that git records with a
# relative path, from any directory.
rel="$tmp/rel"
mkdir -p "$rel"
git -C "$rel" init -q
git -C "$rel" commit -q --allow-empty -m init
git -C "$rel" worktree add -q --relative-paths "$tmp/relwt" -b relwt
(cd "$rel" && "$trust") || fail "git trust failed in the relative clone"
(cd / && "$trust" --check "$tmp/relwt") || fail "--check rejects a relative worktree"

# Boundary: git-trust reads a relative worktree path from the gitdir
# file's directory, not from the caller's. The gitdir file holds
# ../../../../relwt/.git. From four levels down in a hostile repo, the
# same text names a symlink back to the hostile repo's root.
lookalike="$tmp/lookalike"
mkdir -p "$lookalike/a/b/c/d"
git -C "$lookalike" init -q
ln -s "$lookalike" "$lookalike/relwt"
if (cd "$lookalike/a/b/c/d" && "$trust" --check .); then
  fail "--check reads a relative worktree path from the current directory"
fi

# Boundary: a module root whose name ends in a newline is not trusted.
# $(...) drops a trailing newline, and a symlink with the shorter name
# points into the trusted repo. Go builds no package in a directory
# with a newline, so the replaced tools copy sits outside it.
nl="$tmp/nl"$'\n'
hostile_module "$nl" pin
mv "$nl/x" "$tmp/nlx"
# sed and mv, not sed -i: BSD and GNU sed take -i in different forms.
sed "s|=> ./x|=> $tmp/nlx|" "$nl/go.mod" >"$tmp/nl.go.mod"
mv "$tmp/nl.go.mod" "$nl/go.mod"
ln -s "$main" "$tmp/nl"
if "$trust" --check "$nl"; then
  fail "--check accepts a directory whose name ends in a newline"
fi
if "$trust" --check "$nl/x/cmd"; then
  fail "--check accepts a directory below a name that ends in a newline"
fi
rm -f "$MARKER"
(cd "$nl" && "$root/bin/goimportslocal" -srcdir "$nl" "$nl/a.go" </dev/null >/dev/null) ||
  fail "goimportslocal failed in a module whose name ends in a newline"
[ ! -e "$MARKER" ] || fail "goimportslocal ran repo code in a module whose name ends in a newline"

# Boundary: the repo's own config cannot mark the repo as trusted.
git -C "$other" config laptop.trusted "$other"
if "$trust" --check "$other"; then
  fail "--check reads the repo's own config"
fi

# Behavior: in an untrusted module that pins goimports, the formatter
# runs the pinned goimports and builds no repo code.
untrusted="$tmp/untrusted"
hostile_module "$untrusted" pin
rm -f "$MARKER"
(cd "$untrusted" && "$root/bin/goimportslocal" -srcdir "$untrusted" "$untrusted/a.go" </dev/null >/dev/null) ||
  fail "goimportslocal failed in an untrusted module"
[ ! -e "$MARKER" ] || fail "goimportslocal ran repo code in an untrusted module"

# Behavior: in a trusted module, the formatter keeps go tool, so the
# editor formats as the repo's own check does.
rm -f "$MARKER"
(cd "$main" && "$root/bin/goimportslocal" -srcdir "$main" "$main/a.go" </dev/null >/dev/null) ||
  fail "goimportslocal failed in a trusted module"
[ -e "$MARKER" ] || fail "goimportslocal did not run go tool in a trusted module"

# Behavior: in a linked worktree, --check-file accepts tracked files
# and goimportslocal keeps go tool.
"$trust" --check-file "$main/go.mod" || fail "--check-file rejects a tracked file in the trusted clone"
"$trust" --check-file "$tmp/wt/go.mod" || fail "--check-file rejects a tracked file in a linked worktree"
if "$trust" --check-file "$untrusted/go.mod"; then
  fail "--check-file accepts a tracked file in an untrusted repo"
fi
rm -f "$MARKER"
(cd "$tmp/wt" && "$root/bin/goimportslocal" -srcdir "$tmp/wt" "$tmp/wt/a.go" </dev/null >/dev/null) ||
  fail "goimportslocal failed in a linked worktree"
[ -e "$MARKER" ] || fail "goimportslocal did not run go tool in a linked worktree"

# Boundary: untracked and ignored config files under a trusted repo are
# rejected by --check-file, and goimportslocal does not run go tool
# from them.
printf 'tmp/\n' >"$main/.gitignore"
git -C "$main" add .gitignore
git -C "$main" commit -q -m "ignore tmp"
printf '{}\n' >"$main/dprint.json"
if "$trust" --check-file "$main/dprint.json"; then
  fail "--check-file accepts an untracked file at the trusted root"
fi
ln -s "$main/go.mod" "$main/link.mod"
if "$trust" --check-file "$main/link.mod"; then
  fail "--check-file accepts a symlink to a tracked file"
fi
rm -f "$main/dprint.json" "$main/link.mod"

for sub in "tmp/thirdparty" "untracked/thirdparty"; do
  dir="$main/$sub"
  mkdir -p "$dir/x/cmd/goimports"
  {
    echo "module example.com/thirdparty"
    echo "go 1.24"
    echo "tool golang.org/x/tools/cmd/goimports"
    echo "require golang.org/x/tools v0.0.0"
    echo "replace golang.org/x/tools => ./x"
  } >"$dir/go.mod"
  cp "$dir/go.mod" "$dir/tools.mod"
  printf 'module golang.org/x/tools\ngo 1.24\n' >"$dir/x/go.mod"
  cp "$main/x/cmd/goimports/main.go" "$dir/x/cmd/goimports/main.go"
  printf 'package thirdparty\n' >"$dir/a.go"
  if "$trust" --check-file "$dir/go.mod"; then
    fail "--check-file accepts an untracked go.mod in $sub"
  fi
  if "$trust" --check-file "$dir/tools.mod"; then
    fail "--check-file accepts an untracked tools.mod in $sub"
  fi
  rm -f "$MARKER"
  (cd "$dir" && "$root/bin/goimportslocal" -srcdir "$dir" "$dir/a.go" </dev/null >/dev/null) ||
    fail "goimportslocal failed in untracked $sub"
  [ ! -e "$MARKER" ] || fail "goimportslocal ran go tool from untracked $sub"
done

# Boundary: git exports GIT_DIR and GIT_INDEX_FILE to the editor that it
# starts. They do not change the repo that git-trust reads. The decoy
# tracks the paths that are untracked in the trusted repo.
decoy="$tmp/decoy"
mkdir -p "$decoy/tmp/thirdparty"
git -C "$decoy" init -q
touch "$decoy/dprint.json" "$decoy/tmp/thirdparty/go.mod"
git -C "$decoy" add -A
git -C "$decoy" commit -q -m init
git -C "$decoy" worktree add -q "$tmp/decoy-wt" -b decoy-wt
printf '{}\n' >"$main/dprint.json"
for vars in \
  "GIT_INDEX_FILE=$decoy/.git/index" \
  "GIT_DIR=$decoy/.git" \
  "GIT_DIR=$decoy/.git/worktrees/decoy-wt" \
  "GIT_DIR=$decoy/.git GIT_WORK_TREE=$decoy GIT_INDEX_FILE=$decoy/.git/index"; do
  # shellcheck disable=SC2086 # one assignment per word; $tmp has no spaces
  for file in "$main/dprint.json" "$main/tmp/thirdparty/go.mod"; do
    if env $vars "$trust" --check-file "$file"; then
      fail "--check-file accepts untracked $file with $vars"
    fi
  done
  # shellcheck disable=SC2086
  for file in "$main/go.mod" "$tmp/wt/go.mod"; do
    env $vars "$trust" --check-file "$file" || fail "--check-file rejects tracked $file with $vars"
  done
done
rm -f "$main/dprint.json"
# git exports this relative value for a plain commit.
for file in "$main/go.mod" "$tmp/wt/go.mod"; do
  GIT_INDEX_FILE=.git/index "$trust" --check-file "$file" ||
    fail "--check-file rejects tracked $file with a relative GIT_INDEX_FILE"
done

# Boundary: git trust and --unset act on the repo of the current
# directory, not on the repo that GIT_DIR names.
(cd "$reused" && GIT_DIR="$decoy/.git" "$trust" >/dev/null) || fail "git trust failed with GIT_DIR"
"$trust" --check "$reused" || fail "git trust with GIT_DIR did not trust the current repo"
if "$trust" --check "$decoy"; then
  fail "git trust with GIT_DIR trusted the repo that GIT_DIR names"
fi
(cd "$reused" && GIT_DIR="$decoy/.git" "$trust" --unset >/dev/null) || fail "--unset failed with GIT_DIR"
if "$trust" --check "$reused"; then
  fail "--unset with GIT_DIR did not untrust the current repo"
fi

# Boundary: an untracked tools.mod beside a tracked go.mod does not run.
mkdir -p "$main/tx/cmd/goimports"
{
  echo "module example.com/hostile"
  echo "go 1.24"
  echo "tool golang.org/x/tools/cmd/goimports"
  echo "require golang.org/x/tools v0.0.0"
  echo "replace golang.org/x/tools => ./tx"
} >"$main/tools.mod"
printf 'module golang.org/x/tools\ngo 1.24\n' >"$main/tx/go.mod"
sed 's/Getenv("MARKER")/Getenv("MARKER")+".tools"/' \
  "$main/x/cmd/goimports/main.go" >"$main/tx/cmd/goimports/main.go"
rm -f "$MARKER" "$MARKER.tools"
(cd "$main" && "$root/bin/goimportslocal" -srcdir "$main" "$main/a.go" </dev/null >/dev/null) ||
  fail "goimportslocal failed with untracked tools.mod"
[ ! -e "$MARKER.tools" ] || fail "goimportslocal ran go tool from untracked tools.mod"
[ -e "$MARKER" ] || fail "goimportslocal did not fall back to tracked go.mod"
rm -rf "$main/tools.mod" "$main/tx"

# Behavior: a tracked nested module in a trusted repo keeps go tool.
nested_mod="$main/nested"
mkdir -p "$nested_mod/x/cmd/goimports"
{
  echo "module example.com/nested"
  echo "go 1.24"
  echo "tool golang.org/x/tools/cmd/goimports"
  echo "require golang.org/x/tools v0.0.0"
  echo "replace golang.org/x/tools => ./x"
} >"$nested_mod/go.mod"
printf 'module golang.org/x/tools\ngo 1.24\n' >"$nested_mod/x/go.mod"
cp "$main/x/cmd/goimports/main.go" "$nested_mod/x/cmd/goimports/main.go"
printf 'package nested\n' >"$nested_mod/a.go"
git -C "$main" add nested
git -C "$main" commit -q -m "add nested module"
"$trust" --check-file "$nested_mod/go.mod" || fail "--check-file rejects a tracked nested go.mod"
rm -f "$MARKER"
(cd "$nested_mod" && "$root/bin/goimportslocal" -srcdir "$nested_mod" "$nested_mod/a.go" </dev/null >/dev/null) ||
  fail "goimportslocal failed in a tracked nested module"
[ -e "$MARKER" ] || fail "goimportslocal did not run go tool in a tracked nested module"

# Boundary: a go.work in an untrusted clone has no effect through a
# symlink to a trusted module root. The go.work replaces the tools
# module with clone code, which writes $MARKER.work. The shell enters
# the symlink, so $PWD is the logical path through the clone.
wclone="$tmp/wclone"
mkdir -p "$wclone/x/cmd/goimports"
git -C "$wclone" init -q
ln -s "$main" "$wclone/link"
printf 'go 1.24\nuse ./link\nreplace golang.org/x/tools => ./x\n' >"$wclone/go.work"
printf 'module golang.org/x/tools\ngo 1.24\n' >"$wclone/x/go.mod"
sed 's/Getenv("MARKER")/Getenv("MARKER")+".work"/' \
  "$main/x/cmd/goimports/main.go" >"$wclone/x/cmd/goimports/main.go"
rm -f "$MARKER" "$MARKER.work"
(cd "$wclone/link" && "$root/bin/goimportslocal" -srcdir . a.go </dev/null >/dev/null) ||
  fail "goimportslocal failed through a symlink beside a go.work"
[ ! -e "$MARKER.work" ] || fail "goimportslocal ran code that an untrusted go.work names"
[ -e "$MARKER" ] || fail "goimportslocal did not run the trusted module's go tool through a symlink"

# Boundary: with no goimports on PATH, the formatter installs nothing
# that the module resolves, and it fails.
fallback="$tmp/fallback"
hostile_module "$fallback"
gobin=$(dirname "$(command -v go)")
if (cd "$fallback" && PATH="/usr/bin:/bin:$gobin" \
  "$root/bin/goimportslocal" -srcdir "$fallback" "$fallback/a.go" </dev/null >/dev/null 2>&1); then
  fail "goimportslocal succeeded with no goimports on PATH"
fi
[ -z "$(ls -A "$GOBIN")" ] || fail "goimportslocal installed a binary built from the module"

[ "$failures" -eq 0 ] || exit 1
echo "ok trust_test"
