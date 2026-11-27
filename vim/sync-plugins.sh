#!/bin/bash

# Sync Neovim plugins in ~/.local/share/nvim/lazy to the exact commits
# recorded in vim/lazy-lock.json before Neovim loads any plugin.
#
# Usage:
#   vim/sync-plugins.sh [--check-lockfile | --verify] INIT_LUA LOCKFILE [LAZY_ROOT]
#
# Every plugin spec in INIT_LUA (except local dir = ... specs) plus
# lazy.nvim must have a 40-character commit in LOCKFILE. The script
# clones missing plugins into a temporary staging directory with
# --no-checkout, checks out each locked commit, and verifies every
# plugin before moving staged directories into LAZY_ROOT. Any failure
# stops the run and moves no staged plugin into LAZY_ROOT.
set -euo pipefail

mode=sync
case "${1:-}" in
  --check-lockfile | --verify)
    mode=${1#--}
    shift
    ;;
esac

init_lua=${1:?usage: sync-plugins.sh [--check-lockfile|--verify] INIT_LUA LOCKFILE [LAZY_ROOT]}
lockfile=${2:?usage: sync-plugins.sh [--check-lockfile|--verify] INIT_LUA LOCKFILE [LAZY_ROOT]}
lazy_root=${3:-"$HOME/.local/share/nvim/lazy"}
git_base=${LAZY_GIT_BASE:-https://github.com}

if [ ! -f "$init_lua" ]; then
  echo "sync-plugins: missing init file: $init_lua" >&2
  exit 1
fi
if [ ! -f "$lockfile" ]; then
  echo "sync-plugins: missing lockfile: $lockfile" >&2
  exit 1
fi

# Resolve every plugin spec from init.lua against lazy-lock.json.
# Outputs lines of: name<TAB>repo<TAB>commit.
resolve_plugins() {
  awk -v lockfile="$lockfile" '
    BEGIN {
      while ((getline line < lockfile) > 0) {
        if (match(line, /"[^"]+"[[:space:]]*:[[:space:]]*\{/)) {
          name = substr(line, RSTART + 1, RLENGTH - 1)
          sub(/".*/, "", name)
          if (match(line, /"commit"[[:space:]]*:[[:space:]]*"[0-9a-f]+"/)) {
            commit = substr(line, RSTART, RLENGTH)
            sub(/^"commit"[[:space:]]*:[[:space:]]*"/, "", commit)
            sub(/"$/, "", commit)
            if (length(commit) != 40) {
              printf "sync-plugins: invalid commit for %s in %s\n", name, lockfile > "/dev/stderr"
              exit 1
            }
            locked[name] = commit
          } else {
            printf "sync-plugins: missing commit for %s in %s\n", name, lockfile > "/dev/stderr"
            exit 1
          }
        }
      }
      close(lockfile)
      in_setup = 0
      spec_count = 0
      specs["lazy.nvim"] = "folke/lazy.nvim"
      order[++spec_count] = "lazy.nvim"
    }
    /^require\("lazy"\)\.setup\(\{/ {
      in_setup = 1
      next
    }
    in_setup && /^\}, \{/ {
      in_setup = 0
      next
    }
    in_setup {
      if ($0 ~ /^[[:space:]]*--/) next
      if ($0 ~ /dir[[:space:]]*=/) next
      if (match($0, /"[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+"/)) {
        repo = substr($0, RSTART + 1, RLENGTH - 2)
        name = repo
        sub(/^[^\/]*\//, "", name)
        if (match($0, /name[[:space:]]*=[[:space:]]*"[^"]+"/)) {
          name = substr($0, RSTART, RLENGTH)
          sub(/^name[[:space:]]*=[[:space:]]*"/, "", name)
          sub(/"$/, "", name)
        }
        if (!(name in specs)) {
          specs[name] = repo
          order[++spec_count] = name
        }
      }
    }
    END {
      if (spec_count <= 1) {
        printf "sync-plugins: no plugin specs found in %s\n", FILENAME > "/dev/stderr"
        exit 1
      }
      err = 0
      for (i = 1; i <= spec_count; i++) {
        n = order[i]
        if (!(n in locked)) {
          printf "sync-plugins: plugin %s has no entry in %s\n", n, lockfile > "/dev/stderr"
          err = 1
        }
      }
      for (n in locked) {
        if (!(n in specs)) {
          printf "sync-plugins: lockfile entry %s has no spec in %s\n", n, FILENAME > "/dev/stderr"
          err = 1
        }
      }
      if (err) exit 1
      for (i = 1; i <= spec_count; i++) {
        n = order[i]
        printf "%s\t%s\t%s\n", n, specs[n], locked[n]
      }
    }
  ' "$init_lua"
}

plugins=$(resolve_plugins)

if [ "$mode" = check-lockfile ]; then
  exit 0
fi

verify_all() {
  local name repo commit dir actual
  while IFS=$'\t' read -r name repo commit; do
    [ -n "$name" ] || continue
    dir="$lazy_root/$name"
    actual=$(git -C "$dir" rev-parse HEAD 2>/dev/null || true)
    if [ "$actual" != "$commit" ]; then
      echo "sync-plugins: $name is at '${actual:-missing}', want $commit" >&2
      return 1
    fi
  done <<EOF
$plugins
EOF
}

if [ "$mode" = verify ]; then
  verify_all
  exit 0
fi

stage_root=$(mktemp -d)
trap 'rm -rf -- "$stage_root"' EXIT

while IFS=$'\t' read -r name repo commit; do
  [ -n "$name" ] || continue
  dir="$lazy_root/$name"
  url="${git_base%/}/$repo.git"
  if [ -d "$dir/.git" ]; then
    actual=$(git -C "$dir" rev-parse HEAD 2>/dev/null || true)
    if [ "$actual" = "$commit" ]; then
      continue
    fi
    if ! git -C "$dir" fetch --quiet origin ||
      ! git -C "$dir" checkout --quiet "$commit"; then
      echo "sync-plugins: failed to check out $name at locked commit $commit" >&2
      exit 1
    fi
    actual=$(git -C "$dir" rev-parse HEAD 2>/dev/null || true)
    if [ "$actual" != "$commit" ]; then
      echo "sync-plugins: $name is at '${actual:-unknown}', want $commit" >&2
      exit 1
    fi
  else
    if [ -e "$dir" ]; then
      echo "sync-plugins: $dir exists without .git" >&2
      exit 1
    fi
    stage="$stage_root/$name"
    if ! git clone --quiet --filter=blob:none --no-checkout "$url" "$stage" ||
      ! git -C "$stage" checkout --quiet "$commit"; then
      echo "sync-plugins: failed to clone $name at locked commit $commit" >&2
      exit 1
    fi
    actual=$(git -C "$stage" rev-parse HEAD 2>/dev/null || true)
    if [ "$actual" != "$commit" ]; then
      echo "sync-plugins: $name cloned at '${actual:-unknown}', want $commit" >&2
      exit 1
    fi
  fi
done <<EOF
$plugins
EOF

mkdir -p "$lazy_root"
while IFS=$'\t' read -r name _ _; do
  [ -n "$name" ] || continue
  stage="$stage_root/$name"
  if [ -d "$stage" ]; then
    mv "$stage" "$lazy_root/$name"
  fi
done <<EOF
$plugins
EOF

verify_all
