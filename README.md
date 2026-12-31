# Laptop

Set up a macOS machine as a software development environment.

## Install

Clone onto laptop:

```
export LAPTOP="$HOME/src/laptop"
git clone https://github.com/croaky/laptop.git $LAPTOP
cd $LAPTOP
```

Review:

```
less laptop.sh
```

Run:

```
./laptop.sh
```

The script can safely be run multiple times.
It is tested on the latest version of macOS on an arm64 (Apple Silicon) chip.

The script links the dotfiles to the main clone, `~/src/laptop`,
also when it runs from a change worktree.
So a test run from a worktree is safe after `mergetree` deletes it.
A change to a dotfile, such as `shell/bashrc`,
takes effect after the merge and a `git pull` in `~/src/laptop`.

Run the tests with `test/run.sh`.
They need the tools that `laptop.sh` installs.

`laptop.sh` also sets some macOS settings.
The comments in `laptop.sh` say why, and how to keep a different value.

The script does not do the sections that follow.
They are one-time setup items.

## SSH key

`laptop.sh` installs Homebrew OpenSSH for
[post-quantum key exchange](https://dancroak.com/unix/ssh#post-quantum)
(`mlkem768x25519-sha256`) and faster security updates.

Create an Ed25519 key with a strong passphrase:

```bash
ssh-keygen -t ed25519 -f ~/.ssh/id_ed25519 -C "$(whoami)@$(hostname)"
```

Copy the public key to the macOS clipboard:

```bash
cat ~/.ssh/id_ed25519.pub | pbcopy
```

[Upload the public key to GitHub](https://github.com/settings/keys).

Store the private key in 1Password to keep it off disk and require
Touch ID approval per application:

1. Import `~/.ssh/id_ed25519` into 1Password as an SSH Key item.
2. Delete the private key from disk:

```bash
rm ~/.ssh/id_ed25519
```

3. Enable the SSH agent in 1Password under Settings > Developer.

`cli/ssh` sets `IdentityAgent` to the 1Password SSH agent socket. Do
not run `ssh-agent` or `ssh-add` when you use the 1Password SSH agent.

## Git

Set your Git and GitHub user in `~/.gitconfig.local`
to keep it out of version control:

```
[github]
  user = yourgithubusername
[user]
  name = Your Name
  email = you@example.com
```

### Change worktrees

`createtree`, `mergetree`, and `closetree` use `soc` when origin
matches a configured sockeye server. For other repos, they use
`git create-tree`. `co <change-id>` changes directory to the worktree
of a change.

Install `soc` with `go install ./cmd/soc` from a clone of sockeye.
Run `soc help` for the commands. The sockeye source has the details.

Name each server in `~/.gitconfig.local`:

```gitconfig
[sockeye]
  url = https://personal.example.com
[sockeye "personal"]
  url = https://personal.example.com
[sockeye "work"]
  url = https://work.example.com
```

Then run `soc git setup` and `soc login`.
`~/.gitconfig` is a symlink to `git/gitconfig`, which this repo tracks.
Move what `soc` writes there, such as a `credential` block, to
`~/.gitconfig.local`. `git/gitconfig` includes that file.

### Trusted repos

A cloned repo, or a change that somebody else pushed,
can hold programs. The shell and Neovim do not run them by themselves:

- `PATH` has only absolute directories, so the shell never looks in
  `./bin`. Run a project script by its path, such as `./bin/gotest`.
- Format-on-save runs dprint from `~/.local/bin` and goimports from
  `~/go/bin`, the versions that `laptop.sh` pins.
- Neovim does not start `lua-language-server` and loads no
  `fugitive://` URL.
- In every repo, trusted or not, Neovim reads no `tags` file, and Tab
  after `make` completes only file names.
- Neovim loads filetype files only for the languages that
  `vim/init.lua` lists. Another file opens as plain text.

A trusted repo also gets the code that it chooses:
the `goimports` and `pgfmt` versions that a tracked `go.mod` or
`tools.mod` pins as go tools, its tracked `dprint.json`, and its
`tree.setup` and `tree.teardown` commands in `git create-tree` and
`git delete-tree`. `lua-language-server` starts there too, unless the
repo's top directory has an untracked `.luarc.json`.
Untracked or ignored config files under a trusted repo do not run
repo-selected tools.
`git trust` ignores `GIT_DIR`, `GIT_INDEX_FILE`, and the other Git
repository variables, so it reads the repo that holds the file.
The formatters turn off `go.work`, also in a trusted repo,
because a symlink can put the `go.work` of another repo in effect.
To trust a repo and all its worktrees, run this in the repo:

```
git trust
```

Trust a repo only when you trust each person who can push to it.
`git trust` stores a random token in `.git/laptop-trust` and adds
`<token> <root>` to `laptop.trusted` in `~/.gitconfig.local`.
To remove trust, run this in the repo:

```
git trust --unset
```

## Keyboard

Configure "System Settings > Keyboard":

- Set "Key Repeat" to "Fast".
- Set "Delay Until Repeat" to "Short".
- Set "Modifier Keys > Caps Lock Key" to "^ Control".

Disable "Press and Hold" accent menu
to allow key repeat for all keys:

```bash
defaults write -g ApplePressAndHoldEnabled -bool false
```

## 1.1.1.1 as DNS resolver

Set DNS resolver to [`1.1.1.1`](https://1.1.1.1),
a fast, privacy-focused DNS service from Cloudflare:

- Go to "System Settings > Network > Advanced... > DNS"
- Click "+"
- Enter "1.1.1.1"
- Click "OK"
- Click "Apply"

## Binary malware scans

A macOS feature that scans new binaries for malware
adds an extra ~2s on to every build of Go programs,
disturbing its fast iteration cycle. Disable it by running:

```
sudo spctl developer-mode enable-terminal
```

Then:

- Go to "System Settings > Privacy & Security > Developer Tools"
- Select "Warp" as the terminal program.
