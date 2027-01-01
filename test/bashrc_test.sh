#!/bin/bash

# Test that shell/bashrc runs no program from the current directory.
# Each fake program in the project bin writes a marker file. A marker
# file means that the shell ran repo code.
#
# A $(...) in single quotes is text that the test gives to bash.
# shellcheck disable=SC2016
set -euo pipefail

# A relative PATH entry from an older shell would run the fixture's
# own git in place of the real one.
PATH=$(printf '%s' "$PATH" | tr ':' '\n' | grep '^/' | paste -sd: -)

root=$(cd "$(dirname "$0")/.." && pwd -P)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
tmp=$(cd "$tmp" && pwd -P)

# The login shell is Homebrew bash 5. The CI runner's /bin/bash is
# bash 5 too. The prompt test needs ${PS1@P}, from bash 4.4.
bash=bash
if [ -x /opt/homebrew/bin/bash ]; then
  bash=/opt/homebrew/bin/bash
fi

project="$tmp/project"
markers="$tmp/markers"
stub="$tmp/stub"
export XDG_CACHE_HOME="$tmp/home/.cache"
mkdir -p "$project/bin" "$markers" "$stub" "$tmp/home"
git -C "$project" init -q
for name in git git-current-branch soc; do
  printf '#!/bin/sh\ntouch %q\n' "$markers/$name" >"$project/bin/$name"
  chmod +x "$project/bin/$name"
done

# A branch named $(marker). The program marker is on PATH, so the
# prompt runs it if bash expands the branch name.
printf '#!/bin/sh\ntouch %q\n' "$markers/branch" >"$stub/marker"
chmod +x "$stub/marker"
git -C "$project" checkout -q -b '$(marker)'
# git rev-parse prints HEAD for a branch with no commit.
GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com \
  GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com \
  git -C "$project" commit -q --allow-empty -m init

failures=0
fail() {
  echo "FAIL: $1" >&2
  failures=$((failures + 1))
}

# Start an interactive shell in the project, as a user does after a
# clone or a checkout. The inherited PATH also has a relative entry and
# an empty entry, as an older shell or a terminal app can pass on. The
# shell has no terminal, so it can write job control warnings to
# stderr.
out=$(cd "$project" && HOME="$tmp/home" TERM_PROGRAM="" PATH="./inherited::$stub:$root/bin:$PATH" \
  "$bash" --norc --noprofile -i -c '
    source "$1"
    printf "%s\n" "$PATH"
    prompt=${PS1@P}
    printf "%s\n" "$prompt"
  ' _ "$root/shell/bashrc" 2>"$tmp/err") || fail "bashrc: $(cat "$tmp/err")"
path=$(printf '%s\n' "$out" | sed -n 1p)
prompt=$(printf '%s\n' "$out" | sed -n 2p)

# Behavior: the exported PATH has only absolute directories.
relative=$(printf '%s' "$path" | tr ':' '\n' | grep -v '^/' || true)
[ -z "$relative" ] || fail "PATH has a relative entry: $relative"
case ":$path:" in *::*) fail "PATH has an empty entry" ;; esac

# Behavior: drawing the prompt runs no project git or git-current-branch.
[ ! -e "$markers/git" ] || fail "the prompt ran ./bin/git"
[ ! -e "$markers/git-current-branch" ] || fail "the prompt ran ./bin/git-current-branch"

# Behavior: the prompt shows the branch name as text, and does not
# run it.
[ ! -e "$markers/branch" ] || fail "the prompt ran the branch name"
case $prompt in
  *'$(marker)'*) ;;
  *) fail "the prompt does not show the branch: $prompt" ;;
esac

# Behavior: shell start-up runs no project soc.
[ ! -e "$markers/soc" ] || fail "start-up ran ./bin/soc"

# Behavior: an exported PS1 stays as set.
exported_ps1=$(HOME="$tmp/home" TERM_PROGRAM="" PS1='custom$ ' \
  "$bash" --norc --noprofile -i -c '
    source "$1"
    printf "%s\n" "$PS1"
  ' _ "$root/shell/bashrc" 2>/dev/null)
[ "$exported_ps1" = 'custom$ ' ] || fail "exported PS1 changed: $exported_ps1"

# Behavior: Warp skips PS1 setup and soc completion.
soc_stub="$tmp/soc-bin"
soc_cache="$tmp/cache"
soc_calls="$tmp/soc-calls"
mkdir -p "$soc_stub" "$soc_cache"
cat >"$soc_stub/soc" <<EOF
#!/bin/sh
printf '1\n' >>"$soc_calls"
printf 'SOC_COMPLETION_LOADED=1\n'
EOF
chmod +x "$soc_stub/soc"

warp_out=$(cd "$project" && HOME="$tmp/home" XDG_CACHE_HOME="$soc_cache" TERM_PROGRAM="WarpTerminal" PATH="$soc_stub:$PATH" \
  "$bash" --norc --noprofile -i -c '
    source "$1"
    printf "%s\n%s\n" "$PS1" "${SOC_COMPLETION_LOADED-0}"
  ' _ "$root/shell/bashrc" 2>/dev/null)
warp_ps1=$(printf '%s\n' "$warp_out" | sed -n 1p)
warp_soc=$(printf '%s\n' "$warp_out" | sed -n 2p)
case $warp_ps1 in
  *git_prompt_info*) fail "Warp set PS1 with git_prompt_info: $warp_ps1" ;;
esac
[ "$warp_soc" = "0" ] || fail "Warp loaded soc completion"
[ ! -e "$soc_calls" ] || fail "Warp ran soc"

# Behavior: soc completion caches output and rebuilds when soc changes.
run_soc_shell() {
  HOME="$tmp/home" XDG_CACHE_HOME="$soc_cache" TERM_PROGRAM="" PATH="$soc_stub:$PATH" \
    "$bash" --norc --noprofile -i -c '
      source "$1"
      printf "%s\n" "${SOC_COMPLETION_LOADED-0}"
    ' _ "$root/shell/bashrc" 2>/dev/null
}

loaded1=$(run_soc_shell)
[ "$loaded1" = "1" ] || fail "first shell did not load soc completion"
calls1=$(wc -l <"$soc_calls" | tr -d ' ')
[ "$calls1" = "1" ] || fail "first shell ran soc $calls1 times"

loaded2=$(run_soc_shell)
[ "$loaded2" = "1" ] || fail "second shell did not load cached soc completion"
calls2=$(wc -l <"$soc_calls" | tr -d ' ')
[ "$calls2" = "1" ] || fail "second shell ran soc instead of using cache ($calls2)"

touch -t 203001010000 "$soc_stub/soc"
loaded3=$(run_soc_shell)
[ "$loaded3" = "1" ] || fail "third shell did not reload soc completion"
calls3=$(wc -l <"$soc_calls" | tr -d ' ')
[ "$calls3" = "2" ] || fail "updating soc did not rebuild cache ($calls3)"

# Behavior: warp passes --auto-approve, renames a default Rex tab to
# the directory name, keeps a custom label, and skips rex outside Rex.
rex_stub="$tmp/rex-bin"
rex_log="$tmp/rex-log"
warp_log="$tmp/warp-log"
mkdir -p "$rex_stub"
cat >"$rex_stub/rex" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >>"$rex_log"
if [ "\$1" = "window" ] && [ "\$2" = "inspect" ]; then
  printf 'window: window:01\nlabel: %s\n' "\${FAKE_REX_LABEL}"
fi
EOF
cat >"$rex_stub/warp" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >>"$warp_log"
EOF
chmod +x "$rex_stub/rex" "$rex_stub/warp"

run_warp_in_dir() {
  local dir=$1 term_program=$2 rex_block=$3 label=$4
  shift 4
  rm -f "$rex_log" "$warp_log"
  (cd "$dir" && HOME="$tmp/home" TERM_PROGRAM="$term_program" REX_BLOCK="$rex_block" \
    FAKE_REX_LABEL="$label" \
    "$bash" --norc --noprofile -i -c '
      source "$1"
      PATH="$2:$PATH"
      shift 2
      warp "$@"
    ' _ "$root/shell/bashrc" "$rex_stub" "$@" 2>/dev/null)
}

run_warp_in_dir "$project" "rex" "block:1" "Window 035f1ab3" --resume abc
rex_calls=$(cat "$rex_log" 2>/dev/null || true)
warp_args=$(cat "$warp_log" 2>/dev/null || true)
[ "$rex_calls" = "$(printf 'window inspect\nwindow rename -- project')" ] ||
  fail "default Rex tab rename mismatch: $rex_calls"
[ "$warp_args" = "--auto-approve --resume abc" ] || fail "warp args mismatch: $warp_args"

run_warp_in_dir "$tmp/home" "rex" "block:1" "Window deadbeef"
rex_calls=$(cat "$rex_log" 2>/dev/null || true)
[ "$rex_calls" = "$(printf 'window inspect\nwindow rename -- ~')" ] ||
  fail "home Rex tab rename mismatch: $rex_calls"

run_warp_in_dir "$project" "rex" "block:1" "bulk email"
rex_calls=$(cat "$rex_log" 2>/dev/null || true)
[ "$rex_calls" = "window inspect" ] || fail "custom Rex tab label changed: $rex_calls"

run_warp_in_dir "$project" "" "" "Window 035f1ab3"
[ ! -e "$rex_log" ] || fail "warp called rex outside Rex"
warp_args=$(cat "$warp_log" 2>/dev/null || true)
[ "$warp_args" = "--auto-approve" ] || fail "warp outside Rex args mismatch: $warp_args"

# Boundary: with no git-current-branch on PATH, a repo alias of that
# name does not run when the shell draws the prompt.
git -C "$project" config alias.current-branch "!touch '$markers/alias'"
(cd "$project" && HOME="$tmp/home" TERM_PROGRAM="" "$bash" --norc --noprofile -i -c '
  source "$1"
  PATH=/usr/bin:/bin:/opt/homebrew/bin
  : "${PS1@P}"
' _ "$root/shell/bashrc" 2>/dev/null)
[ ! -e "$markers/alias" ] || fail "the prompt ran a repo alias"

# The completion tests need bash-completion@2 from Homebrew.
if [ -r /opt/homebrew/etc/profile.d/bash_completion.sh ]; then
  git -C "$project" branch 'x$(marker)'
  git -C "$project" branch plain
  git -C "$project" tag 'x;marker'
  git -C "$project" update-ref 'refs/remotes/origin/x`marker`' HEAD
  mkdir -p "$project/share/bash-completion/completions"
  printf '#!/bin/sh\n' >"$project/bin/tool"
  chmod +x "$project/bin/tool"
  printf 'touch %q\n' "$markers/completion" >"$project/share/bash-completion/completions/tool"
  printf 'x := $(shell touch %s)\nall:\n' "$markers/make" >"$project/Makefile"
  replies=$(cd "$project" && HOME="$tmp/home" TERM_PROGRAM="" "$bash" --norc --noprofile -i -c '
    source "$1"
    for cmd in ./bin/tool "$PWD/bin/tool"; do
      _comp_load -- "$cmd"
    done
    for cmd in make gmake; do
      complete -p "$cmd" >/dev/null || _comp_load -- "$cmd"
      complete -p "$cmd"
    done
    for sub in checkout log "log main.." "log main..." switch; do
      read -ra COMP_WORDS <<<"git $sub"
      [[ $sub == *.. || $sub == *... ]] || COMP_WORDS+=("")
      COMP_CWORD=$((${#COMP_WORDS[@]} - 1))
      COMP_LINE=${COMP_WORDS[*]} COMP_POINT=${#COMP_LINE}
      __git_wrap__git_main git "${COMP_WORDS[COMP_CWORD]}" "${COMP_WORDS[COMP_CWORD - 1]}"
      printf "%s\n" "${COMPREPLY[@]}"
    done
    _comp_load -- man && echo brew-loaded
  ' _ "$root/shell/bashrc" 2>/dev/null)
  [ ! -e "$markers/completion" ] || fail "completion sourced a repo file"
  [ ! -e "$markers/make" ] || fail "completion ran the Makefile"
  case $replies in *marker*) fail "git completion offers a name that bash can run" ;; esac
  case $replies in *_comp_cmd_make*) fail "make completion runs make" ;; esac
  case $replies in *plain*) ;; *) fail "git completion lost an ordinary branch" ;; esac
  case $replies in *brew-loaded*) ;; *) fail "Homebrew completion does not load" ;; esac

  # Tag file symbols and directory names come from the repo.
  printf '%s\tf\t1\n' '-Omarker' '{-Omarker,x}' 'x!marker' 'x*marker' plain_symbol |
    LC_ALL=C sort >"$project/tags"
  mkdir -p "$project/good" "$project/-Omarker" "$project/x"$'\n'"marker"
  touch "$project/good/f" "$project/-Omarker/f" "$project/x"$'\n'"marker/f"
  git -C "$project" add -- good ./-Omarker "x"$'\n'"marker"
  GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com \
    GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com \
    git -C "$project" commit -q -m dirs
  replies=$(cd "$project" && HOME="$tmp/home" TERM_PROGRAM="" "$bash" --norc --noprofile -i -c '
    source "$1"
    complete_git() {
      COMP_WORDS=(git "$@")
      COMP_CWORD=$((${#COMP_WORDS[@]} - 1))
      COMP_LINE=${COMP_WORDS[*]} COMP_POINT=${#COMP_LINE}
      COMPREPLY=()
      __git_wrap__git_main git "${COMP_WORDS[COMP_CWORD]}" "${COMP_WORDS[COMP_CWORD - 1]}"
      printf "<%s>\n" "${COMPREPLY[@]}"
    }
    complete_git grep ""
    complete_git grep -
    complete_git sparse-checkout set --cone ""
    echo OPTIONS
    complete_git log --onel
  ' _ "$root/shell/bashrc" 2>/dev/null)
  case ${replies%OPTIONS*} in *marker*) fail "git completion offers a hostile name: $replies" ;; esac
  case $replies in *'<plain_symbol '*) ;; *) fail "git completion lost a symbol: $replies" ;; esac
  case $replies in *'<good/>'*) ;; *) fail "git completion lost a directory: $replies" ;; esac
  case $replies in *--oneline*) ;; *) fail "git completion lost an option: $replies" ;; esac
fi

[ "$failures" -eq 0 ] || exit 1
echo "ok bashrc_test"
