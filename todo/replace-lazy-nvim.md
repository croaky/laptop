# Replace lazy.nvim with Neovim built-ins and pinned local plugins

## Problem

`vim/init.lua` loads 18 third-party plugins through `lazy.nvim` from
`~/.local/share/nvim/lazy`. `vim/sync-plugins.sh` already clones and
verifies exact 40-character commits from `vim/lazy-lock.json`, so
`lazy.nvim` adds a second plugin-management layer and runtime code that
`laptop` does not need. Several plugins in `vim/lazy-lock.json` also
duplicate features that current Neovim includes directly.

## Goal

Remove `lazy.nvim` and reduce the third-party plugin list. Use Neovim
built-ins and small local Lua helpers where possible, and load the
remaining pinned plugins through Neovim's native `packpath`.

## Plan

1. Audit the 18 entries in `vim/lazy-lock.json` and classify each one:
   - Replace with Neovim built-ins or small local Lua code in
     `vim/init.lua` (candidates: `nvim-lspconfig` via `vim.lsp.config`
     and `vim.lsp.enable`, `vim-sensible`, `vim-mkdir`, `conform.nvim`
     via `BufWritePre` formatter invocations, `vim-closetag`,
     `nvim-autopairs`, `replacer.nvim`, `vim-eunuch`).
   - Keep as pinned local plugins synced into
     `~/.local/share/nvim/site/pack/laptop/start/` (candidates:
     `catppuccin`, `fzf.vim`, `vim-fugitive`, `vim-test`,
     `vim-projectionist`, `nvim-treesitter`, and syntax plugins still
     needed).
2. Replace `vim/lazy-lock.json` with a simple pinned plugin manifest
   read by `vim/sync-plugins.sh`, targeting
   `~/.local/share/nvim/site/pack/laptop/start/` and dropping the
   `lazy.nvim` entry and `require("lazy").setup(...)` parser.
3. Update `vim/init.lua` to configure Neovim built-ins and the remaining
   native-pack plugins directly, keeping `git trust --check` guards on
   repo-local formatters and tools.
4. Update `laptop.sh`, `test/plugin_sync_test.sh`, `test/nvim_test.sh`,
   and `test/nvim_test.lua` to test the native `pack` layout.

## Validation

- Run `shellcheck`, `stylua --check`, `test/run.sh`, and
  `test/nvim_test.sh` on macOS.
- Run `laptop.sh` and confirm `~/.local/share/nvim/lazy` is no longer
  required and Neovim starts cleanly with LSP, formatting, search, and
  test runners working.
