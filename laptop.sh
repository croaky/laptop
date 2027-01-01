#!/bin/bash

# ./laptop.sh

# - terminals (Rex, Warp)
# - shell (bash 5)
# - symlinks for dotfiles to `$HOME`
# - text editor (Neovim)
# - programming language toolchains (Go, Rust)
# - language servers (Bash, Go, HTML, Lua, TypeScript)
# - macOS settings (hot corners off, click wallpaper to reveal desktop off,
#   window shortcuts)
# - CLIs (awscli, bat, fd, fzf, gh, git, op, openssh, rg, tree, ubi, warp)
# - my commands (browse, calc, procman, tun)
# - databases (Postgres dev and test clusters)
# - local host names (`bin/hostctl` edits /etc/hosts)

# This script can be safely run multiple times.
# Tested with macOS Tahoe on arm64.

set -eu

DIR="$(cd "$(dirname "$0")" && pwd)"

# LINK_DIR is the main clone, also when the script runs from a worktree.
# The dotfile links point into LINK_DIR. A link into a worktree breaks
# when mergetree deletes the worktree, and then git loses ~/.gitconfig.
# git prints the .git directory of the main clone as the common
# directory. When git cannot answer, the links point into DIR.
LINK_DIR="$DIR"
if common="$(git -C "$DIR" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"; then
  LINK_DIR="$(dirname "$common")"
fi

# Symlinks
(
  # Agents
  mkdir -p "$HOME/.agents"
  ln -sf "$LINK_DIR/agents/AGENTS.md" "$HOME/.agents/AGENTS.md"
  # Other tools (such as Rex) also put skills in ~/.agents/skills, so keep
  # it a directory and link each skill inside it. Remove an older directory
  # link or a nested link from a previous run.
  if [ -L "$HOME/.agents/skills" ] && [ "$(readlink "$HOME/.agents/skills")" = "$LINK_DIR/agents/skills" ]; then
    rm "$HOME/.agents/skills"
  fi
  mkdir -p "$HOME/.agents/skills"
  if [ -L "$HOME/.agents/skills/skills" ] && [ "$(readlink "$HOME/.agents/skills/skills")" = "$LINK_DIR/agents/skills" ]; then
    rm "$HOME/.agents/skills/skills"
  fi
  for skill in "$LINK_DIR/agents/skills"/*; do
    [ -d "$skill" ] || continue
    ln -sfn "$skill" "$HOME/.agents/skills/${skill##*/}"
  done

  # CLI
  mkdir -p "$HOME/.config/bat/themes"
  ln -sf "$LINK_DIR/cli/bat.xml" "$HOME/.config/bat/themes/CatppuccinFrappe.tmTheme"
  mkdir -p "$HOME/.config/dprint"
  ln -sf "$LINK_DIR/cli/dprint.jsonc" "$HOME/.config/dprint/dprint.jsonc"
  # ~/.ssh holds known_hosts and the private ssh config. Only the user
  # reads it. chmod also fixes a ~/.ssh that exists with another mode.
  install -d -m 700 "$HOME/.ssh"
  chmod 700 "$HOME/.ssh"
  ln -sf "$LINK_DIR/cli/ssh" "$HOME/.ssh/config"
  mkdir -p "$HOME/.warp_cli"
  ln -sf "$LINK_DIR/cli/warp.toml" "$HOME/.warp_cli/settings.toml"
  # Warp makes the router ID from the file name, not from the `name`
  # field. cli/warp.toml sets base_model to
  # "custom-router:local:base-router", so the link is base-router.yaml.
  # The Warp app and the Warp Agent CLI both read this directory.
  mkdir -p "$HOME/.warp/custom_model_routers"
  ln -sf "$LINK_DIR/cli/warp-router.yaml" "$HOME/.warp/custom_model_routers/base-router.yaml"

  # Git
  ln -sf "$LINK_DIR/git/gitconfig" "$HOME/.gitconfig"
  ln -sf "$LINK_DIR/git/gitignore" "$HOME/.gitignore"

  # Postgres
  ln -sf "$LINK_DIR/postgres/psqlrc" "$HOME/.psqlrc"

  # Shells
  ln -sf "$LINK_DIR/shell/hushlogin" "$HOME/.hushlogin"
  # A login shell reads ~/.bash_profile, and another interactive
  # shell reads ~/.bashrc. Both read the same file.
  ln -sf "$LINK_DIR/shell/bashrc" "$HOME/.bashrc"
  ln -sf "$LINK_DIR/shell/bashrc" "$HOME/.bash_profile"
  # The login shell was zsh, with ~/.zshrc linked to shell/zshrc.
  # That file is gone, so remove the link. Keep a ~/.zshrc of another
  # kind.
  if [ -L "$HOME/.zshrc" ] && [ "$(readlink "$HOME/.zshrc")" = "$LINK_DIR/shell/zshrc" ]; then
    rm "$HOME/.zshrc"
  fi

  # Terminals
  # Rex replaced Ghostty, and term/ghostty is gone, so remove the link
  # to it. Keep a Ghostty config of another kind.
  if [ -L "$HOME/.config/ghostty/config" ] && [ "$(readlink "$HOME/.config/ghostty/config")" = "$LINK_DIR/term/ghostty" ]; then
    rm "$HOME/.config/ghostty/config"
    rmdir "$HOME/.config/ghostty" 2>/dev/null || true
  fi
  mkdir -p "$HOME/.config/rex"
  ln -sf "$LINK_DIR/term/rex.lua" "$HOME/.config/rex/init.lua"
  mkdir -p "$HOME/.warp/themes"
  ln -sf "$LINK_DIR/term/warp.yml" "$HOME/.warp/themes/catppuccin_frappe.yml"

  # Vim
  mkdir -p "$HOME/.config/nvim"
  ln -sf "$LINK_DIR/vim/init.lua" "$HOME/.config/nvim/init.lua"
)

# macOS
# Each setting below applies again on each run. To keep a different
# value, delete its block here.
#
# Hot corners off. A corner set to Mission Control opens when a drag
# crosses it, and a dragged screenshot cannot reach its window. Value 1
# means no action. F3 still opens Mission Control. The Dock reads the
# value when it starts. killall fails when no Dock runs, such as over
# SSH, and set -e must not stop the script for that.
dock_changed=0
for corner in tl tr bl br; do
  if [ "$(defaults read com.apple.dock "wvous-$corner-corner" 2>/dev/null)" != 1 ]; then
    defaults write com.apple.dock "wvous-$corner-corner" -int 1
    dock_changed=1
  fi
done
if [ "$dock_changed" -eq 1 ]; then
  killall Dock 2>/dev/null || true
fi

# "Click wallpaper to reveal desktop" off. When it is on, a screenshot
# drag across the wallpaper moves all windows to the screen edges. The
# setting is in "System Settings > Desktop & Dock".
if [ "$(defaults read com.apple.WindowManager EnableStandardClickToShowDesktop 2>/dev/null)" != 0 ]; then
  defaults write com.apple.WindowManager EnableStandardClickToShowDesktop -bool false
fi

# Window shortcuts: Control-Option-Left, -Right, and -Return run Left,
# Right, and Fill in "Window > Move & Resize" of every app. So no window
# manager app is necessary. An app reads them when it starts. "Return
# to Previous Size" in the same menu undoes Fill. \UF702 is the left
# arrow key, \UF703 the right arrow key, and \U21A9 the return key.
defaults write -g NSUserKeyEquivalents -dict-add \
  "Left" '^~\UF702' \
  "Right" '^~\UF703' \
  "Fill" '^~\U21A9'

# Homebrew
# Homebrew packages follow Homebrew's current formulae, so they get
# security updates. Go tools and downloaded binaries are not here. Each
# is installed below at a pinned version, except my own commands, which
# track main (see "My commands").
BREW="/opt/homebrew"

if [ ! -d "$BREW" ]; then
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
fi

export PATH="$BREW/bin:$PATH"

PG_VERSION="${PG_VERSION:-18}"

brew analytics off

# Remove the taps that an older run added, before brew update-reset.
# It moves each tap to its remote HEAD, and a formula is code. ubi is a
# pinned download below.
if brew tap | grep -qx "ubicloud/cli"; then
  if brew list --formula ubi >/dev/null 2>&1; then
    brew uninstall ubi
  fi
  brew untap ubicloud/cli
fi
# cb is the CLI of Crunchy Bridge, which I no longer use.
if brew tap | grep -qx "crunchydata/brew"; then
  if brew list --formula cb >/dev/null 2>&1; then
    brew uninstall cb
  fi
  brew untap crunchydata/brew
fi
# untap keeps the trust entries, so a later tap would be trusted.
brew untrust --tap ubicloud/cli crunchydata/brew
brew untrust --formula ubicloud/cli/ubi crunchydata/brew/cb

brew update-reset
brew bundle --file=- <<EOF
cask "1password"
# The 1Password app unlocks op with Touch ID only when op is in
# /opt/homebrew/bin or /usr/local/bin, so op is a cask, not a
# downloaded binary in ~/.local/bin. Rex also needs a manual macOS
# Files & Folders switch: https://dancroak.com/cmd/laptop#1password-cli
cask "1password-cli"
cask "warp"
cask "warp-agent-cli"

brew "awscli"
brew "bash"
brew "bash-completion@2"
brew "bat"
brew "fd"
brew "flock"
brew "fzf"
brew "gh"
brew "git"
brew "go"
brew "lua-language-server"
brew "neovim"
brew "openssh" # post-quantum SSH: https://dancroak.com/unix/ssh#post-quantum
brew "postgresql@$PG_VERSION"
brew "ripgrep"
brew "rsync"
brew "rust" # cargo/rustc for ~/src/warp
brew "shellcheck"
brew "shfmt"
brew "superhtml"
brew "tree"
brew "tree-sitter-cli" # parser compiler for nvim-treesitter
EOF

brew upgrade
brew autoremove
brew cleanup

# Shells
# The login shell is Homebrew bash 5, not the bash 3.2 at /bin/bash.
# shell/bashrc needs bash 4 or later. chsh accepts only a shell that
# /etc/shells lists, and it asks for the user's password.
add_to_shells() {
  local shell_path="$1"

  if [ -x "$shell_path" ] && ! grep -qxF "$shell_path" /etc/shells; then
    echo "$shell_path" | sudo tee -a /etc/shells >/dev/null
  fi
}

bash_path="$BREW/bin/bash"
add_to_shells "$bash_path"
if [ "$(dscl . -read "/Users/$USER" UserShell | awk '{print $2}')" != "$bash_path" ]; then
  chsh -s "$bash_path"
fi

# Bat
bat cache --build

# Go
# Each tool names a version. A moving version makes the editor format and
# report differently from CI on the day a new release lands. The versions
# match the ones CI pins. A tool changes version in a change to this file.
# - goimports, deadcode: golang.org/x/tools v0.45.0, the version
#   the Checkfiles run.
# - pkgsite: golang.org/x/pkgsite v0.6.0.
# - gopls: 0.23.0, the version the CI runner script installs.
go install golang.org/x/tools/cmd/deadcode@v0.45.0
go install golang.org/x/tools/cmd/goimports@v0.45.0
go install golang.org/x/pkgsite/cmd/pkgsite@v0.6.0
go install golang.org/x/tools/gopls@v0.23.0

# Bash
# Language server built on mvdan.cc/sh that calls shellcheck for
# diagnostics. Replaces bash-language-server, which is npm only.
go install github.com/matkrin/bashd/cmd/bashd@v0.3.1

# TypeScript
# Standalone tsc binary from the GitHub release; no tsserver. TypeScript 7
# names its native compiler tsc. The tsgo link stays for repos whose checks
# still call the preview name.
TSC_VERSION="7.0.2"
TSC_SHA256="902e2fe1cf0799198ef902c6b8c310a450fef629a6baba41d45641ef75c04ebd"
TSC_DIR="$HOME/.local/share/tsgo"
if [ "$("$HOME/.local/bin/tsc" --version 2>/dev/null)" != "Version $TSC_VERSION" ]; then
  mkdir -p "$TSC_DIR" "$HOME/.local/bin"
  TSC_TMP="$(mktemp -d)"
  curl -fsSL "https://github.com/microsoft/typescript-go/releases/download/typescript/v${TSC_VERSION}/typescript-darwin-arm64.tgz" -o "$TSC_TMP/tsc.tgz"
  echo "$TSC_SHA256  $TSC_TMP/tsc.tgz" | shasum -a 256 -c -
  tar -xzf "$TSC_TMP/tsc.tgz" -C "$TSC_DIR" --strip-components=1
  rm -rf "$TSC_TMP"
  ln -sf "$TSC_DIR/lib/tsc" "$HOME/.local/bin/tsc"
  ln -sf "$TSC_DIR/lib/tsc" "$HOME/.local/bin/tsgo"
fi

# dprint
# Standalone binary from the GitHub release; no prettier.
DPRINT_VERSION="0.55.2"
DPRINT_SHA256="e9ba8ed7988f3350501a8cf8af92da616cdec8d9d5c831c069293c587311b49d"
if [ "$("$HOME/.local/bin/dprint" --version 2>/dev/null)" != "dprint $DPRINT_VERSION" ]; then
  mkdir -p "$HOME/.local/bin"
  DPRINT_TMP="$(mktemp -d)"
  curl -fsSL "https://github.com/dprint/dprint/releases/download/${DPRINT_VERSION}/dprint-aarch64-apple-darwin.zip" -o "$DPRINT_TMP/dprint.zip"
  echo "$DPRINT_SHA256  $DPRINT_TMP/dprint.zip" | shasum -a 256 -c -
  unzip -oq "$DPRINT_TMP/dprint.zip" -d "$DPRINT_TMP"
  install "$DPRINT_TMP/dprint" "$HOME/.local/bin/dprint"
  rm -rf "$DPRINT_TMP"
fi

# stylua
# Lua formatter for Neovim's format-on-save and the Checkfile's stylua
# check. Keep equal to stylua_version in sockeye's
# scripts/provision-vm-runners.sh, so the editor formats as CI checks.
STYLUA_VERSION="2.6.0"
STYLUA_SHA256="dab9b66d340ca5ffc8225211f1dcf89b84783e09b8cbec8c518497eba81f3c42"
if [ "$("$HOME/.local/bin/stylua" --version 2>/dev/null)" != "stylua $STYLUA_VERSION" ]; then
  mkdir -p "$HOME/.local/bin"
  STYLUA_TMP="$(mktemp -d)"
  curl -fsSL "https://github.com/JohnnyMorganz/StyLua/releases/download/v${STYLUA_VERSION}/stylua-macos-aarch64.zip" -o "$STYLUA_TMP/stylua.zip"
  echo "$STYLUA_SHA256  $STYLUA_TMP/stylua.zip" | shasum -a 256 -c -
  unzip -oq "$STYLUA_TMP/stylua.zip" -d "$STYLUA_TMP"
  install "$STYLUA_TMP/stylua" "$HOME/.local/bin/stylua"
  rm -rf "$STYLUA_TMP"
fi

# ubi
# The Ubicloud CLI. Standalone binary from the GitHub release.
UBI_VERSION="1.0.0"
UBI_SHA256="2b9d20707fbe95ad44a275011256630d5669f20d95c907e95bab813e560bc696"
UBI_DIR="$HOME/.local/share/ubi/$UBI_VERSION"
if [ ! -x "$UBI_DIR/ubi" ]; then
  UBI_TMP="$(mktemp -d)"
  curl -fsSL "https://github.com/ubicloud/cli/releases/download/${UBI_VERSION}/ubi-darwin-arm64-${UBI_VERSION}.tar.gz" -o "$UBI_TMP/ubi.tar.gz"
  echo "$UBI_SHA256  $UBI_TMP/ubi.tar.gz" | shasum -a 256 -c -
  tar -xzf "$UBI_TMP/ubi.tar.gz" -C "$UBI_TMP"
  mkdir -p "$UBI_DIR"
  install "$UBI_TMP/ubi" "$UBI_DIR/ubi"
  rm -rf "$UBI_TMP"
fi
mkdir -p "$HOME/.local/bin"
ln -sf "$UBI_DIR/ubi" "$HOME/.local/bin/ubi"

# Neovim
# vim/lazy-lock.json pins every plugin, lazy.nvim included.
# vim/sync-plugins.sh clones and verifies each plugin at its locked
# commit before Neovim starts, so Neovim never loads unverified plugin
# code. To update plugins on purpose: nvim --headless "+Lazy! update"
# +qa, then commit the lockfile. nvim reads the lockfile beside the
# target of the init.lua link, so the lockfile is in LINK_DIR.
LAZY_ROOT="$HOME/.local/share/nvim/lazy"
LAZY_INIT="$LINK_DIR/vim/init.lua"
LAZY_LOCK="$LINK_DIR/vim/lazy-lock.json"
"$DIR/vim/sync-plugins.sh" "$LAZY_INIT" "$LAZY_LOCK" "$LAZY_ROOT"
nvim --headless "+Lazy! restore" +qa
"$DIR/vim/sync-plugins.sh" --verify "$LAZY_INIT" "$LAZY_LOCK" "$LAZY_ROOT"
git -C "$LINK_DIR" diff --quiet -- vim/lazy-lock.json || {
  echo "error: restore changed vim/lazy-lock.json" >&2
  exit 1
}

# Postgres
export PATH="$BREW/opt/postgresql@$PG_VERSION/bin:$PATH"
if ! command -v initdb >/dev/null || ! command -v pg_ctl >/dev/null; then
  echo "initdb and/or pg_ctl not found in PATH"
  exit 1
fi

# Report whether a running cluster was started with settings other than
# the ones below. The settings reach a cluster through `pg_ctl -o` at
# start, so a cluster that is already up keeps whatever it was given,
# and editing this file alone changes nothing.
#
# `pg_ctl status` prints the postmaster command line with each token
# quoted on its own, so every wanted `name=value` should appear there
# verbatim. Counting `-c` tokens on both sides catches a setting deleted
# from this file, which searching for the wanted ones cannot see.
postgres_settings_differ() {
  local data_dir="$1"
  local running token wanted wanted_count=0 running_count
  local -a tokens

  running="$(pg_ctl -D "$data_dir" status 2>/dev/null | tr -s '[:space:]' ' ')"
  if [ -z "$running" ]; then
    return 0
  fi

  wanted="$(tr -s '[:space:]' ' ' <<<"$2")"
  read -ra tokens <<<"$wanted"

  for token in "${tokens[@]}"; do
    case "$token" in
    -c | -p | [0-9]*) continue ;;
    esac

    wanted_count=$((wanted_count + 1))

    if [[ "$running" != *"\"$token\""* ]]; then
      return 0
    fi
  done

  running_count="$(awk -F'"-c"' '{ print NF - 1 }' <<<"$running")"
  [ "$wanted_count" -ne "$running_count" ]
}

# Report whether a running cluster runs a postgres program other than
# the one pg_config names. A brew upgrade replaces the program and its
# libraries, but a running server keeps the old program. The old server
# then fails to load the new plpgsql.dylib. Homebrew deletes the old
# Cellar directory, so the two paths differ until a restart.
postgres_program_differs() {
  local running

  running="$(pg_ctl -D "$1" status 2>/dev/null | sed -n '2s/ .*//p')"
  [ -n "$running" ] && [ "$running" != "$(pg_config --bindir)/postgres" ]
}

start_postgres_cluster() {
  local port="$1"
  local data_dir="$2"
  local log_file="$3"
  local opts="$4"

  mkdir -p "$(dirname "$data_dir")"
  mkdir -p "$(dirname "$log_file")"

  if [ ! -f "$data_dir/PG_VERSION" ]; then
    initdb -D "$data_dir" -U postgres

    echo "timezone = 'UTC'" >>"$data_dir/postgresql.conf"
    echo "log_timezone = 'UTC'" >>"$data_dir/postgresql.conf"
  fi

  if pg_ctl -D "$data_dir" status >/dev/null 2>&1; then
    if postgres_program_differs "$data_dir"; then
      echo "Restarting Postgres on the upgraded program for $data_dir"
    elif postgres_settings_differ "$data_dir" "-p $port $opts"; then
      echo "Restarting Postgres with changed settings for $data_dir"
    else
      echo "Postgres is already running with these settings for $data_dir"
      return
    fi

    pg_ctl -D "$data_dir" stop
  elif lsof -i "tcp:$port" >/dev/null 2>&1; then
    echo "Postgres port $port is already in use"
    return
  fi

  pg_ctl -D "$data_dir" -l "$log_file" -o "-p $port $opts" start
}

# initdb sizes a cluster for a machine it knows nothing about, so out of
# the box a 128 GB laptop plans queries as though it had 4 GB and an
# aging disk. Pass the real numbers at start rather than writing them
# into postgresql.conf, so a data directory that already exists picks
# them up and this file stays the only place they are defined.
#
# shared_buffers is sized to hold a whole database rather than a share
# of RAM. Buffers beyond the largest database cache nothing.
# effective_cache_size and random_page_cost are planner inputs rather
# than allocations: the first tells it how much of a table it can expect
# to find in memory, the second is priced for a spinning disk by
# default and overcharges an index scan on an SSD. There is no
# effective_io_concurrency here because macOS has no posix_fadvise, so
# the server refuses to start with any value but 0.
pg_tuning="-c shared_buffers=8GB \
  -c effective_cache_size=96GB \
  -c work_mem=64MB \
  -c maintenance_work_mem=2GB \
  -c random_page_cost=1.1 \
  -c max_wal_size=16GB"

# A test database is built by the run that needs it, so it has nothing
# to lose to a crash and no reason to pay for durability.
#
# The dev cluster is deliberately not given these, even though it is
# restored daily and could afford to lose one. Four restores, two with
# these settings and two without, averaged 65s and 66s, and the spread
# within either pair was wider than the gap between them. There is no
# speed here to buy, and a cluster that survives a panic is worth more
# than nothing.
pg_durability="-c fsync=off -c synchronous_commit=off -c full_page_writes=off"

# CREATE DATABASE ... TEMPLATE ... STRATEGY FILE_COPY copies the
# template's files byte for byte by default. With clone, Postgres 18
# asks APFS for a copy-on-write clone instead, so the new database
# shares the template's blocks until either one writes them. A copy
# of a 5 GB template then takes no extra disk at first, and its time
# no longer grows with the template's size.
pg_clone="-c file_copy_method=clone"

# go test ./... runs one test binary per CPU. An app that sizes the
# pool of each binary to GOMAXPROCS can then open up to 256
# connections on 16 CPUs. The initdb default of 100 refuses the rest
# with "too many clients already", and those tests fail before they
# run. 300 leaves room for connections that a test opens outside its
# pool. An idle connection costs little, and only a sort spends
# work_mem. The dev cluster serves few connections and keeps the
# default.
pg_test_connections="-c max_connections=300"

# dev databases
start_postgres_cluster 5432 \
  "$HOME/.local/share/postgres/data_dev" \
  "$HOME/.local/share/postgres/log_dev.log" \
  "$pg_tuning $pg_clone"

# test databases
start_postgres_cluster 5433 \
  "$HOME/.local/share/postgres/data_test" \
  "$HOME/.local/share/postgres/log_test.log" \
  "$pg_tuning $pg_durability $pg_clone $pg_test_connections"

# My commands
# Each one tracks main, not a version tag. I write them, and the
# sockeye checks pass before a merge reaches the GitHub mirror that go
# install reads. A pin made each release a tag and a change to this
# file, and a stale pin put back an older build on the next run. The
# Go tools above stay pinned: other people write them, and CI runs the
# same versions. https://dancroak.com/go/checks#my-commands
# go install takes one module for each command, so each has its own
# line. GOPROXY=direct makes go install ask GitHub what main names.
# The Go module proxy caches that answer, so through the proxy a run
# soon after a merge installs the previous build. The checksum
# database still verifies each download.
GOPROXY=direct go install github.com/croaky/browse@main      # headless browser screenshots
GOPROXY=direct go install github.com/croaky/calc@main        # calculator
GOPROXY=direct go install github.com/croaky/procman@main     # run a Procfile.dev
GOPROXY=direct go install github.com/croaky/tun/cmd/tun@main # tunnel a local server

# Local host names for dev servers (blog.localhost and others), and a
# filtered list of ad and tracker names to block. bin/hostctl explains
# the filter.
"$DIR/bin/hostctl"
