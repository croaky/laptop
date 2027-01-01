-- Paths
-- Keep only absolute directories on PATH, package.path, and
-- package.cpath. A relative entry, such as ./bin or ./?.lua, makes
-- Neovim and each program it starts run a file from the current repo.
-- A shell or a terminal app can pass one on, and LuaJIT adds ./?.lua
-- and ./?.so by default.
local function absolute_entries(value, sep)
	return table.concat(
		vim.tbl_filter(function(entry)
			return entry:sub(1, 1) == "/"
		end, vim.split(value or "", sep, { plain = true })),
		sep
	)
end
vim.env.PATH = absolute_entries(vim.env.PATH, ":")
package.path = absolute_entries(package.path, ";")
package.cpath = absolute_entries(package.cpath, ";")
vim.opt.runtimepath:prepend("~/.vim")
vim.opt.packpath = vim.opt.runtimepath:get()

-- Leader key
vim.g.mapleader = " "

-- No remote plugin uses these providers. Detection starts python3 in
-- the current directory, which can import a module from the repo.
for _, provider in ipairs({ "node", "perl", "python3", "ruby" }) do
	vim.g["loaded_" .. provider .. "_provider"] = 0
end

-- The laptop checkout that holds this file. ~/.config/nvim/init.lua is
-- a symlink to it.
local laptop = vim.fn.fnamemodify(vim.fn.resolve(debug.getinfo(1, "S").source:sub(2)), ":p:h:h")

-- trusted_dir reports whether dir is in a trusted repo. It resolves
-- symlinks and ".." first, so git-trust judges the physical path. It
-- refuses a path that is not absolute: Neovim expands ~ but git does
-- not, so git would open another directory.
local function trusted_dir(dir)
	local real = dir:sub(1, 1) == "/" and vim.uv.fs_realpath(dir)
	return real and vim.system({ laptop .. "/bin/git-trust", "--check", real }):wait().code == 0 or false
end

-- A fugitive:// URL starts git with the config of its repository.
function _G.fugitive_trusted(url)
	return trusted_dir(vim.fn["fugitive#Parse"](url)[2] or "")
end

-- Filetypes
-- Neovim ships ftplugin, indent, and syntax files for hundreds of
-- languages, and some of them run code on a key press or on open. Load
-- them only for these filetypes. Other files open as plain text. To
-- use another language, add its filetype here.
local filetypes = {}
for _, group in ipairs({
	-- Code
	"bash go gomod gosum gowork hml javascript lua rust sh sql typescript",
	-- Web and docs
	"css html markdown scss text",
	-- Config
	"gitconfig gitignore json jsonc toml vim yaml",
	-- Git
	"diff fugitive fugitiveblame git gitcommit gitrebase",
	-- Neovim and plugin windows
	"checkhealth fzf help man netrw qf query replacer",
}) do
	for name in group:gmatch("%S+") do
		filetypes[name] = true
	end
end

-- allowed_names splits a filetype such as "a.b" and keeps the names in
-- the list.
local function allowed_names(filetype)
	return vim.tbl_filter(function(name)
		return filetypes[name]
	end, vim.split(filetype, ".", { plain = true }))
end

-- Turn on Neovim's loaders, then replace their autocmds. The groups keep
-- their names and run before the plugins' own FileType autocmds. A
-- plugin that turns the loaders on again finds them on.
vim.cmd("filetype plugin indent on")
vim.cmd("syntax enable")
for _, loader in ipairs({
	{
		group = "filetypeplugin",
		undo = "undo_ftplugin",
		did = "did_ftplugin",
		files = "ftplugin/%s.{vim,lua} ftplugin/%s_*.{vim,lua} ftplugin/%s/*.{vim,lua}",
	},
	{ group = "filetypeindent", undo = "undo_indent", did = "did_indent", files = "indent/%s.{vim,lua}" },
}) do
	vim.api.nvim_create_autocmd("FileType", {
		group = vim.api.nvim_create_augroup(loader.group, { clear = true }),
		callback = function(args)
			if vim.b[loader.undo] then
				vim.cmd(vim.b[loader.undo])
				vim.b[loader.undo] = nil
			end
			vim.b[loader.did] = nil
			for _, name in ipairs(allowed_names(args.match)) do
				vim.cmd("runtime! " .. loader.files:gsub("%%s", name))
			end
		end,
	})
end
vim.api.nvim_create_autocmd("FileType", {
	group = vim.api.nvim_create_augroup("syntaxset", { clear = true }),
	callback = function(args)
		if not vim.b.ts_highlight then
			vim.bo.syntax = table.concat(allowed_names(args.match), ".")
		end
	end,
})

-- General
vim.opt.cmdheight = 1
vim.opt.completeopt = { "menu", "menuone", "noselect" }
vim.opt.cursorcolumn = false
vim.opt.cursorline = false
vim.opt.diffopt:append("vertical")
vim.opt.expandtab = true
vim.opt.fillchars:append({ eob = " " }) -- Hide ~ end-of-file markers
vim.opt.history = 50
vim.opt.joinspaces = false -- Use one space, not two, after punctuation
vim.opt.laststatus = 2 -- Always display status line
vim.opt.list = true
vim.opt.listchars:append({ tab = "»·", trail = "·", nbsp = "·" })
vim.opt.modeline = false -- Disable as a security precaution
-- Clear Neovim's built-in term://* BufReadCmd handler so a tags entry
-- or gf target cannot run a shell command by opening a term:// buffer.
-- :terminal and jobstart(..., { term = true }) do not use this handler.
vim.api.nvim_clear_autocmds({
	group = "nvim.terminal",
	event = "BufReadCmd",
	pattern = "term://*",
})
vim.opt.mouse = ""
vim.opt.number = true
vim.opt.shell = laptop .. "/bin/nvim-bash" -- Refuses wildcard expansion
vim.opt.shiftround = true
vim.opt.shiftwidth = 2
vim.opt.shortmess:append("c")
vim.opt.showcmd = true -- Display incomplete commands
vim.opt.signcolumn = "no"
vim.opt.splitbelow = true
vim.opt.splitright = true
vim.opt.swapfile = false
vim.opt.tabstop = 2
vim.opt.textwidth = 80
vim.opt.timeoutlen = 300
vim.opt.updatetime = 300

-- Use Lazy for plugins
local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
vim.opt.rtp:prepend(lazypath)

-- The lockfile lives beside this file in the repo, not in ~/.config/nvim,
-- which only holds a symlink to it. It records the commit of every
-- plugin, lazy.nvim included. laptop.sh restores from it.
local lockfile = vim.fn.fnamemodify(vim.fn.resolve(vim.fn.stdpath("config") .. "/init.lua"), ":h") .. "/lazy-lock.json"

require("lazy").setup({
	-- Defaults
	"tpope/vim-sensible",

	-- LSP server configs
	{ "neovim/nvim-lspconfig" },

	-- Treesitter
	{
		"nvim-treesitter/nvim-treesitter",
		branch = "main",
		build = ":TSUpdate",
		dependencies = {
			{ "nvim-treesitter/nvim-treesitter-textobjects", branch = "main" },
			"RRethy/nvim-treesitter-endwise",
		},
	},

	-- Catppuccin theme
	{ "catppuccin/nvim", name = "catppuccin", priority = 1000 },

	-- Fuzzy-finding :Rg, :Commits, :Files
	{ "junegunn/fzf", dir = "/opt/homebrew/opt/fzf" },
	{ "junegunn/fzf.vim" },

	-- :A, .projections.json
	{ "tpope/vim-projectionist" },

	-- :TestFile, :TestNearest
	{ "vim-test/vim-test" },

	-- Editable quickfix
	{ "gabrielpoca/replacer.nvim" },

	-- Filesystem, :Rename, :Git blame
	{ "pbrisbin/vim-mkdir" },
	{ "tpope/vim-eunuch" },
	{
		"tpope/vim-fugitive",
		config = function()
			-- Remove fugitive's deprecated index handler, restrict
			-- FugitiveIsGitDir and FugitiveGitDir to canonical .git paths,
			-- and gate the fugitive://* buffer handlers. Otherwise opening
			-- index, loading a fugitive:// URL, or running fugitive inside
			-- a tracked bare-layout directory passes that directory to
			-- git --git-dir, bypassing safe.bareRepository.
			vim.api.nvim_clear_autocmds({
				group = "fugitive",
				event = "BufReadCmd",
				pattern = "index{,.lock}",
			})
			vim.cmd([[
				function! FugitiveIsGitDir(...) abort
					if !a:0 || type(a:1) !=# type('')
						return !empty(call('FugitiveGitDir', a:000))
					endif
					" git does not expand ~, so judge only an absolute path.
					if a:1 !~# '^/'
						return 0
					endif
					let path = substitute(simplify(resolve(fnamemodify(a:1, ':p'))), '[\/]\+$', '', '')
					if path !~# '\%(^\|[\/]\)\.git\%([\/]\|$\)'
						return 0
					endif
					let path .= '/'
					return getfsize(path.'HEAD') > 10 && (
								\ isdirectory(path.'objects') && isdirectory(path.'refs') ||
								\ getftype(path.'commondir') ==# 'file')
				endfunction

				function! FugitiveGitDir(...) abort
					if v:version < 704
						return ''
					elseif !a:0 || type(a:1) == type(0) && a:1 < 0 || a:1 is# get(v:, 'true', -1)
					if exists('g:fugitive_event')
							return FugitiveIsGitDir(g:fugitive_event) ? g:fugitive_event : ''
						endif
						let dir = get(b:, 'git_dir', '')
						if empty(dir) && (empty(bufname('')) && &filetype !=# 'netrw' || &buftype =~# '^\%(nofile\|acwrite\|quickfix\|terminal\|prompt\)$')
							return FugitiveExtractGitDir(getcwd())
						elseif (!exists('b:git_dir') || b:git_dir =~# '/$\|^fugitive:') && &buftype =~# '^\%(nowrite\)\=$'
							let b:git_dir = FugitiveExtractGitDir(bufnr(''))
							return b:git_dir
						endif
						return FugitiveIsGitDir(dir) ? dir : ''
					elseif type(a:1) == type(0) && a:1 isnot# 0
						if a:1 == bufnr('') && (!exists('b:git_dir') || b:git_dir =~# '/$\|^fugitive:') && &buftype =~# '^\%(nowrite\)\=$'
							let b:git_dir = FugitiveExtractGitDir(a:1)
						endif
						let dir = getbufvar(a:1, 'git_dir')
						return FugitiveIsGitDir(dir) ? dir : ''
					elseif type(a:1) == type('')
						let dir = substitute(exists('+shellslash') ? tr(a:1, '\', '/') : a:1, '/$', '', '')
						return FugitiveIsGitDir(dir) ? dir : ''
					elseif type(a:1) == type({})
						let dir = get(a:1, 'fugitive_dir', get(a:1, 'git_dir', ''))
						return FugitiveIsGitDir(dir) ? dir : ''
					else
						return ''
					endif
				endfunction

				augroup fugitive
					autocmd! BufReadCmd   fugitive://*
					autocmd! BufWriteCmd  fugitive://*
					autocmd! FileReadCmd  fugitive://*
					autocmd! FileWriteCmd fugitive://*
					autocmd BufReadCmd   fugitive://* nested
								\ if v:lua.fugitive_trusted(expand('<amatch>')) |
								\   exe fugitive#BufReadCmd() |
								\   if &path =~# '^\.\%(,\|$\)' |
								\     let &l:path = substitute(&path, '^\.,\=', '', '') |
								\   endif |
								\ endif
					autocmd BufWriteCmd  fugitive://* nested
								\ if v:lua.fugitive_trusted(expand('<amatch>')) |
								\   exe fugitive#BufWriteCmd() |
								\ endif
					autocmd FileReadCmd  fugitive://* nested
								\ if v:lua.fugitive_trusted(expand('<amatch>')) |
								\   exe fugitive#FileReadCmd() |
								\ endif
					autocmd FileWriteCmd fugitive://* nested
								\ if v:lua.fugitive_trusted(expand('<amatch>')) |
								\   exe fugitive#FileWriteCmd() |
								\ endif
					if exists('##SourceCmd')
						autocmd! SourceCmd fugitive://*
						autocmd SourceCmd fugitive://* nested
									\ if v:lua.fugitive_trusted(expand('<amatch>')) |
									\   exe fugitive#SourceCmd() |
									\ endif
					endif
				augroup END
			]])
		end,
	},

	-- Alignment, auto pairs, auto tags
	{ "alvan/vim-closetag" },
	{ "windwp/nvim-autopairs" },

	-- Formatting
	{ "stevearc/conform.nvim" },

	-- Frontend
	{ "leafgarland/typescript-vim" },
	{ "pangloss/vim-javascript" },

	opts_extend = { "sources.default" },
}, {
	lockfile = lockfile,
	-- vim/sync-plugins.sh clones and verifies each plugin at its locked
	-- commit. Never let lazy.nvim clone a missing plugin on startup.
	install = { missing = false },
})

-- Add ~/.vim to runtimepath for custom autoload files
vim.opt.runtimepath:prepend(vim.fn.expand("~/.vim"))

-- Never read a tags file. A repo can ship one, and Neovim runs its file
-- names through a shell and its commands in a weak sandbox. Language
-- servers give the definitions. Set this after the plugins, because
-- vim-sensible and some filetype plugins add tags files.
vim.opt.tags = ""
vim.opt.complete:remove("t")
vim.api.nvim_create_autocmd({ "FileType", "BufEnter" }, {
	callback = function()
		vim.opt_local.tags = ""
		vim.opt_local.complete:remove("t")
	end,
})
-- The LSP tagfunc gives a path to the tag code, which expands it.
vim.api.nvim_create_autocmd("LspAttach", {
	callback = function(args)
		vim.bo[args.buf].tagfunc = ""
	end,
})

-- netrw's URL handlers, such as file://, build an Ex command from the
-- buffer name with no escape. Directory browsing stays.
if vim.fn.exists("#Network") == 1 then
	vim.api.nvim_clear_autocmds({ group = "Network" })
end

-- The tutor filetype maps >> and <CR> to run text from the buffer, so
-- only Neovim's own tutor files get it.
vim.filetype.add({
	extension = {
		tutor = function(path)
			local real = vim.uv.fs_realpath(path) or ""
			local runtime = vim.uv.fs_realpath(vim.env.VIMRUNTIME) .. "/"
			return vim.startswith(real, runtime) and "tutor" or "text"
		end,
	},
})

-- Helper functions
local function map(mode, lhs, rhs, opts)
	opts = vim.tbl_extend("keep", opts or {}, { noremap = true, silent = false })
	vim.keymap.set(mode, lhs, rhs, opts)
end

-- Map key to run argv with the buffer path added as the last
-- argument. jobstart starts the program with no shell, so a $(...) or
-- a quote in a file name stays part of the name.
local function run_file(key, argv, split_cmd)
	map("n", key, function()
		local cmd = vim.list_extend(vim.deepcopy(argv), { vim.fn.expand("%:p") })
		vim.cmd(split_cmd)
		vim.cmd.enew()
		vim.fn.jobstart(cmd, { term = true })
	end, { buffer = 0 })
end

function _G.get_user()
	-- Try to get GitHub username. A list starts git with no shell.
	local github_user = vim.fn.systemlist({ "git", "config", "--get", "github.user" })[1] or ""
	github_user = github_user:gsub("%s+", "")
	if github_user ~= "" then
		return "[" .. github_user .. "] "
	end

	-- Fall back to Unix username
	local unix_user = os.getenv("USER") or os.getenv("USERNAME") or ""
	if unix_user:match("^%w+$") then
		return "[" .. unix_user .. "] "
	else
		return ""
	end
end

-- Netrw
vim.g.netrw_banner = 0
vim.g.netrw_list_hide = ".DS_Store"

-- Quickfix
vim.api.nvim_create_autocmd("FileType", {
	pattern = "qf",
	callback = function()
		map("n", "<Leader>e", function()
			require("replacer").run()
		end, { buffer = 0 })
	end,
})

-- Fuzzy-find files
map("n", "<C-p>", ":Files<CR>")
vim.g.fzf_layout = { window = { width = 0.95, height = 0.9 } }

-- Search contents of files in project
map("n", "\\", ":Rg ", { nowait = true })

-- Search word under cursor
-- K gives the word to rg as one argument, and rg reads it as a fixed
-- string. Some filetypes put quotes, $, and ` in 'iskeyword'. So :grep
-- would give the word to a shell and to the Ex parser.
vim.opt.grepprg = "rg --vimgrep"
local function search(word)
	if word == "" then
		return
	end
	local result = vim.system({ "rg", "--vimgrep", "-F", "-w", "-e", word, "--", "." }, { text = true }):wait()
	vim.fn.setqflist({}, " ", {
		title = "rg " .. word,
		lines = vim.split(result.stdout or "", "\n", { trimempty = true }),
		efm = vim.o.grepformat,
	})
	vim.cmd.cwindow()
end
local function search_word()
	search(vim.fn.expand("<cword>"))
end
local function search_selection()
	local lines = vim.fn.getregion(vim.fn.getpos("v"), vim.fn.getpos("."), { type = vim.fn.mode() })
	vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false)
	search(lines[1] or "")
end
map("n", "K", search_word)
map("x", "K", search_selection)
-- A filetype plugin can map K in its buffer to another command. This
-- autocmd runs after the plugin.
vim.api.nvim_create_autocmd("FileType", {
	callback = function(args)
		map("n", "K", search_word, { buffer = args.buf })
		map("x", "K", search_selection, { buffer = args.buf })
	end,
})

-- Switch between last two files
map("n", "<Leader><Leader>", "<C-^>")

-- Run tests
map("n", "<Leader>t", ":TestFile<CR>")
map("n", "<Leader>s", ":TestNearest<CR>")
vim.g["test#strategy"] = "neovim"
vim.g["test#neovim#start_normal"] = 1
vim.g["test#echo_command"] = 0

-- Move between windows
map("n", "<C-j>", "<C-w>j")
map("n", "<C-k>", "<C-w>k")
map("n", "<C-h>", "<C-w>h")
map("n", "<C-l>", "<C-w>l")

-- Jump target for the sqlFile pattern: a line like
-- `qName = sqlFile("some_query")` maps to ./queries/some_query.sql
-- relative to the current file.
local function sql_file_path()
	local name = vim.api.nvim_get_current_line():match('sqlFile%("([%w_]+)"%)')
	if not name then
		return nil
	end
	local path = vim.fn.expand("%:p:h") .. "/queries/" .. name .. ".sql"
	if vim.uv.fs_stat(path) then
		return path
	end
	return nil
end

-- Jump target for hml render calls: a line like
-- `= render "help/sidebar"` maps to ui/views/help/_sidebar.hml
local function hml_partial_path()
	local line = vim.api.nvim_get_current_line()
	local name = line:match("render%s*%(?%s*[\"']([%w_/-]+)[\"']")
	if not name then
		return nil
	end
	name = name:gsub("^/", "")

	local current_file = vim.fn.expand("%:p")
	local views_idx = current_file:find("ui/views/", 1, true)
	if not views_idx then
		return nil
	end
	local views_dir = current_file:sub(1, views_idx + #"ui/views/" - 2)

	local dir, file = name:match("^(.-)/([^/]+)$")
	local path
	if dir then
		path = views_dir .. "/" .. dir .. "/_" .. file .. ".hml"
	else
		path = vim.fn.expand("%:p:h") .. "/_" .. name .. ".hml"
	end

	if vim.uv.fs_stat(path) then
		return path
	end
	return nil
end

-- LSP Configuration
local on_attach = function(client, bufnr)
	-- Keep Treesitter highlights. Semantic tokens arrive after the server
	-- attaches and repaint the buffer, e.g. gopls marks the package name in
	-- an import path as a namespace, which Catppuccin draws italic yellow.
	client.server_capabilities.semanticTokensProvider = nil
	if client:supports_method("textDocument/completion") then
		vim.lsp.completion.enable(true, client.id, bufnr, { autotrigger = true })
	end
	local function definition()
		local path = sql_file_path()
		if path then
			vim.cmd.edit(vim.fn.fnameescape(path))
		else
			vim.lsp.buf.definition()
		end
	end
	map("n", "gd", definition, { buffer = bufnr })
	-- The tag keys ask the server too. There are no tags.
	map("n", "<C-]>", definition, { buffer = bufnr })
	for _, key in ipairs({ "<C-w>]", "<C-w>}" }) do
		map("n", key, function()
			vim.cmd.split()
			definition()
		end, { buffer = bufnr })
	end
	map("n", "gh", vim.lsp.buf.hover, { buffer = bufnr })
	map("n", "gi", vim.lsp.buf.implementation, { buffer = bufnr })
	map("n", "gn", vim.lsp.buf.rename, { buffer = bufnr })
	map("n", "gr", vim.lsp.buf.references, { buffer = bufnr })
	map("i", "<Tab>", function()
		if vim.fn.pumvisible() == 1 then
			return "<C-n>"
		end
		local col = vim.fn.col(".") - 1
		local line = vim.fn.getline(".")
		if col > 0 and line:sub(col, col):match("[%w_]") then
			return "<C-n>"
		end
		return "<Tab>"
	end, { buffer = bufnr, expr = true })
	map("i", "<S-Tab>", function()
		if vim.fn.pumvisible() == 1 then
			return "<C-p>"
		end
		return "<S-Tab>"
	end, { buffer = bufnr, expr = true })
	map("i", "<CR>", function()
		if vim.fn.pumvisible() == 1 then
			return "<C-y>"
		end
		return "<CR>"
	end, { buffer = bufnr, expr = true })
	vim.api.nvim_create_autocmd("TextChangedI", {
		buffer = bufnr,
		callback = function()
			if vim.fn.pumvisible() == 1 then
				return
			end
			local col = vim.fn.col(".") - 1
			if col <= 0 then
				return
			end
			local line = vim.fn.getline(".")
			local prefix = line:sub(1, col):match("([%w_]+)$")
			if prefix and #prefix >= 2 then
				vim.lsp.completion.get()
			end
		end,
	})
	map("i", "<C-Space>", function()
		vim.lsp.completion.get()
	end, { buffer = bufnr })
end

-- Terminal
vim.api.nvim_set_keymap("t", "<Esc>", "<C-\\><C-n>", { noremap = true })

-- Formatting

-- trusted_file reports whether path is a tracked regular file inside a
-- trusted repo. Only a tracked file in a trusted repo may choose code
-- that runs on save: the go tool versions that it pins and its own
-- dprint config. `git trust` in a repo trusts it. See bin/git-trust.
local function trusted_file(path)
	return vim.system({ laptop .. "/bin/git-trust", "--check-file", path }):wait().code == 0
end

-- pgfmt_root gives the directory of the go.mod that go tool pgfmt reads
-- for a file in dir, or nil when the editor must not run it. Such a
-- repo runs its pinned pgfmt in its sqlfmt check, and the editor runs
-- the same one. The go.mod must be tracked in the trusted repo that
-- holds dir and must pin pgfmt. The search starts from the physical
-- path and stops at the repo root, so the trust check and the go.mod
-- that Go reads refer to one file. A symlink cannot move either of them.
local function pgfmt_root(dir)
	local real = vim.uv.fs_realpath(dir)
	local top = real and vim.fs.root(real, ".git")
	if not top then
		return nil
	end
	local gomod = vim.fs.find("go.mod", { upward = true, path = real, stop = vim.fs.dirname(top) })[1]
	if not gomod or not trusted_file(gomod) then
		return nil
	end
	for line in io.lines(gomod) do
		if line:find("github.com/croaky/pgfmt/cmd/pgfmt", 1, true) then
			return vim.fs.dirname(gomod)
		end
	end
	return nil
end

-- dprint_config gives the dprint config for a file in dir. It is the
-- nearest tracked dprint config at or above dir, inside the trusted
-- repo that holds dir. In all other cases it is the user's config.
-- dprint always gets --config, so it never reads a config from its
-- working directory, which can be an untrusted repo or an untracked
-- directory. The search starts from the physical path, so a symlink
-- cannot move it into another repo.
local function dprint_config(dir)
	local user = vim.fn.expand("~/.config/dprint/dprint.jsonc")
	local real = vim.uv.fs_realpath(dir)
	local top = real and vim.fs.root(real, ".git")
	if not top then
		return user
	end
	local configs = vim.fs.find({
		"dprint.json",
		".dprint.json",
		"dprint.jsonc",
		".dprint.jsonc",
	}, { upward = true, path = real, stop = vim.fs.dirname(top), limit = math.huge })
	for _, config in ipairs(configs) do
		if trusted_file(config) then
			return config
		end
	end
	return user
end

require("conform").setup({
	format_on_save = {
		lsp_format = "fallback",
	},
	notify_on_error = true,
	notify_no_formatters = true,
	formatters_by_ft = {
		css = { "dprint" }, -- ~/.local/bin/dprint (malva plugin)
		go = { "goimportslocal" }, -- $LAPTOP/bin/goimportslocal
		html = { "dprint" }, -- dprint (markup_fmt plugin)
		javascript = { "dprint" }, -- dprint (typescript plugin)
		json = { "dprint" },
		lua = { "stylua" },
		markdown = { "dprint" },
		scss = { "dprint" }, -- dprint (malva plugin)
		sh = { "shfmt" },
		-- An empty list in a repo that pins no pgfmt, or in an untrusted
		-- repo, so a save there neither formats nor warns. go tool builds
		-- what the repo's go.mod names.
		sql = function(bufnr)
			local dir = vim.fs.dirname(vim.api.nvim_buf_get_name(bufnr))
			return pgfmt_root(dir) and { "pgfmt" } or {}
		end,
		typescript = { "dprint" },
	},
	formatters = {
		-- dprint runs from ~/.local/bin, where laptop.sh installs the
		-- pinned binary. conform's stock definition prefers a
		-- node_modules/.bin/dprint in the project. --config names the
		-- config that dprint_config gives, so a dprint.json outside a
		-- trusted repo cannot add a plugin.
		dprint = {
			command = vim.fn.expand("~/.local/bin/dprint"),
			args = function(_, ctx)
				return { "fmt", "--config", dprint_config(ctx.dirname), "--stdin", "$FILENAME" }
			end,
			cwd = require("conform.util").root_file({
				"dprint.json",
				".dprint.json",
				"dprint.jsonc",
				".dprint.jsonc",
			}),
		},
		-- Both run in the directory of the file's go.mod, so go tool and
		-- go list -m read the module of the file. goimportslocal decides
		-- by trust whether to run go tool.
		goimportslocal = {
			inherit = false,
			command = laptop .. "/bin/goimportslocal",
			args = { "-srcdir", "$DIRNAME" },
			cwd = require("conform.util").root_file({ "go.mod" }),
		},
		-- pgfmt runs in the physical directory that pgfmt_root gives. Go
		-- uses an inherited PWD that names the same directory, and
		-- searches for go.work from it. So PWD names the physical path
		-- too, and GOWORK=off turns off a go.work in an untrusted clone.
		pgfmt = {
			inherit = false,
			command = "go",
			args = { "tool", "pgfmt" },
			cwd = function(_, ctx)
				return pgfmt_root(ctx.dirname)
			end,
			require_cwd = true,
			env = function(_, ctx)
				return { GOWORK = "off", PWD = pgfmt_root(ctx.dirname) }
			end,
		},
		shfmt = {
			args = { "--indent", "2" },
		},
	},
})

-- Env
vim.api.nvim_create_autocmd({ "BufRead", "BufNewFile" }, {
	pattern = ".env",
	command = "set filetype=text",
})

-- Language servers
-- A server can load code that the repo names. Each enabled server needs
-- a reason here why it cannot, or the lua_ls trust rule. The list in
-- test/nvim_test.lua must match.
-- - bashd: runs shellcheck, and .shellcheckrc runs no code.
-- - gopls: see "Checked paths" in todo/README.md.
-- - superhtml: reads no config and loads no plugin.
-- - tsc: loads no TypeScript plugin. Its cmd and root_dir below replace
--   the nvim-lspconfig ones, which run node_modules/.bin/tsc.

-- Bash
-- bashd is installed on PATH by laptop.sh (~/go/bin/bashd). It calls
-- shellcheck for diagnostics, so that stays live without nvim-lint.
--
-- bashd tags its shutdown response `result,omitempty`, so a nil result
-- drops a field LSP requires to be present and null. nvim logs
-- INVALID_SERVER_MESSAGE for it, visible under --headless but not on an
-- interactive quit, so it is left alone rather than worked around.
vim.lsp.config("bashd", {
	cmd = { "bashd" },
	filetypes = { "bash", "sh" },
	root_markers = { ".git" },
	on_attach = on_attach,
})
vim.lsp.enable("bashd")

-- Gitcommit
vim.api.nvim_create_autocmd("FileType", {
	pattern = "gitcommit",
	callback = function()
		vim.opt_local.textwidth = 72
		vim.opt_local.complete:append("kspell")
		vim.opt_local.spell = true
	end,
})

-- Go
vim.lsp.config("gopls", {
	on_attach = on_attach,
})
vim.lsp.enable("gopls")
vim.api.nvim_create_autocmd("FileType", {
	pattern = "go",
	callback = function()
		run_file("<Leader>r", { "go", "run" }, "split")

		vim.opt_local.listchars = { tab = "  ", trail = "·", nbsp = "·" }
		vim.opt_local.expandtab = false

		-- Don't highlight tabs as extra whitespace
		vim.opt_local.list = false
	end,
})

-- HTML
-- superhtml is a single binary from Homebrew. Formatting stays with
-- dprint through conform, which wins because a formatter is configured
-- for html and lsp_format is only a fallback.
vim.lsp.config("superhtml", {
	on_attach = on_attach,
})
vim.lsp.enable("superhtml")
vim.api.nvim_create_autocmd("FileType", {
	pattern = "html",
	callback = function()
		-- Treat <li> and <p> tags like the block tags they are
		vim.g.html_indent_tags = "li\\|p"
	end,
})

-- hml
vim.filetype.add({ extension = { hml = "hml" } })
vim.api.nvim_create_autocmd("FileType", {
	pattern = "hml",
	callback = function()
		map("n", "gf", function()
			local path = hml_partial_path()
			if path then
				vim.cmd.edit(vim.fn.fnameescape(path))
			else
				vim.cmd("normal! gf")
			end
		end, { buffer = 0 })
	end,
})

-- Lua
-- lua-language-server runs code that .luarc.json names. So it starts only
-- for a trusted repo, with the repo top as its root, and only when that
-- config is tracked.
local function lua_root(bufnr, on_dir)
	local real = vim.uv.fs_realpath(vim.api.nvim_buf_get_name(bufnr))
	local top = real and vim.fs.root(real, ".git")
	if not top or not trusted_dir(top) then
		return
	end
	for _, name in ipairs({ ".luarc.json", ".luarc.jsonc" }) do
		local config = top .. "/" .. name
		if vim.uv.fs_lstat(config) and not trusted_file(config) then
			return
		end
	end
	on_dir(top)
end
vim.lsp.config("lua_ls", {
	on_attach = on_attach,
	root_dir = lua_root,
	settings = {
		Lua = {
			runtime = { version = "LuaJIT", path = vim.split(package.path, ";") },
			diagnostics = { globals = { "vim" } },
			workspace = {
				library = {
					[vim.fn.expand("$VIMRUNTIME/lua")] = true,
					[vim.fn.expand("$VIMRUNTIME/lua/vim/lsp")] = true,
				},
			},
			telemetry = { enable = false },
		},
	},
})
vim.lsp.enable("lua_ls")
vim.api.nvim_create_autocmd("FileType", {
	pattern = "lua",
	callback = function()
		-- Don't highlight tabs as extra whitespace
		vim.opt_local.list = false
	end,
})

-- Markdown
vim.api.nvim_create_autocmd("FileType", {
	pattern = "markdown",
	callback = function()
		-- Align GitHub-flavored Markdown tables
		map("v", "<Leader>\\", ":EasyAlign*<Bar><Enter>", { buffer = 0 })

		-- Spell-checking
		vim.opt_local.complete:append("kspell")
		vim.opt_local.spell = true

		-- View hyperlinks like rendered output
		vim.opt_local.conceallevel = 0

		-- Add embed code fence block
		map("n", "<Leader>e", function()
			local lines = {
				"```embed",
				"",
				"```",
			}
			local row, _ = unpack(vim.api.nvim_win_get_cursor(0))
			vim.api.nvim_buf_set_lines(0, row, row, false, lines)

			-- Move cursor to the middle line
			vim.api.nvim_win_set_cursor(0, { row + 2, 0 })
		end, { buffer = 0 })
	end,
})

-- SQL
vim.api.nvim_create_autocmd("FileType", {
	pattern = "sql",
	callback = function()
		-- Map <Leader>r to run the current SQL file
		vim.api.nvim_buf_set_keymap(0, "n", "<Leader>r", "", {
			noremap = true,
			silent = true,
			callback = function()
				-- Get the full path of the current file
				local path = vim.fn.expand("%:p")

				-- Read the database name from the .db file
				local db_file = io.open(".db", "r")
				if not db_file then
					print("Cannot read .db file")
					return
				end
				local dbname = db_file:read("*l") or ""
				db_file:close()

				-- The repo writes .db, so accept only a database name. psql
				-- reads a -d value with = or a URI as a connection string,
				-- which can send the SQL file to another server.
				if not dbname:match("^[%w_]+$") then
					vim.notify(".db must hold a database name of letters, digits, and _", vim.log.levels.ERROR)
					return
				end

				-- systemlist with a list starts psql with no shell.
				local output = vim.fn.systemlist({ "psql", "-d", dbname, "-f", path })

				-- Check for command execution errors
				if output == nil then
					print("Error executing psql command")
					return
				end

				-- Open a new split window and set it up
				vim.cmd("new")
				local buf = vim.api.nvim_get_current_buf()

				-- Insert the output into the new buffer
				vim.api.nvim_buf_set_lines(buf, 0, -1, false, output)

				-- Set buffer options for a better experience
				vim.bo[buf].buftype = "nofile"
				vim.bo[buf].bufhidden = "wipe"
				vim.bo[buf].swapfile = false

				-- Move cursor to the top of the output buffer
				vim.cmd("normal! gg")
			end,
		})
	end,
})

-- TypeScript
-- tsc is installed on PATH by laptop.sh (~/.local/bin/tsc).
--
-- root_dir is a function because root_markers does not replace the
-- root_dir function of nvim-lspconfig. That function runs
-- `node_modules/.bin/tsc --version` from the repo, trusted or not.
vim.lsp.config("tsc", {
	cmd = { "tsc", "--lsp", "--stdio" },
	filetypes = { "javascript", "typescript" },
	root_dir = function(bufnr, on_dir)
		on_dir(vim.fs.root(bufnr, { "tsconfig.json", "jsconfig.json", "package.json", ".git" }))
	end,
	on_attach = on_attach,
})
vim.lsp.enable("tsc")
vim.g.markdown_fenced_languages = { "ts=typescript" }

-- Status line
vim.opt.statusline = "%{v:lua.get_user()}%f %h%m%r%=%-14.(%l,%c%V%) %P"

-- Treesitter
-- :Inspect, :InspectTree, :EditQuery
-- https://neovim.io/doc/user/treesitter.html#treesitter-highlight
local ts_parsers = {
	"bash",
	"css",
	"diff",
	"gitcommit",
	"go",
	"html",
	"javascript",
	"json",
	"lua",
	"markdown",
	"scss",
	"sql",
	"typescript",
	"vim",
	"yaml",
}
local ts_installed = require("nvim-treesitter.config").get_installed()
local ts_to_install = vim.iter(ts_parsers)
	:filter(function(p)
		return not vim.tbl_contains(ts_installed, p)
	end)
	:totable()
if #ts_to_install > 0 then
	require("nvim-treesitter.install").install(ts_to_install)
end

-- Keep already-installed parsers in sync with the plugin's queries,
-- which move faster than the grammars on the main branch. Without this,
-- a stale grammar and a newer query drift apart (e.g. diff's
-- `(special) @string.special`), breaking highlighting in commit buffers.
local ts_to_update = vim.iter(ts_parsers)
	:filter(function(p)
		return vim.tbl_contains(ts_installed, p)
	end)
	:totable()
if #ts_to_update > 0 then
	require("nvim-treesitter.install").update(ts_to_update)
end

-- hml is not in nvim-treesitter's registry, so name it here. It comes
-- from the GitHub mirror rather than a local checkout, so a machine
-- that has never cloned hml still highlights .hml, and the queries are
-- copied out of the tarball rather than symlinked into a directory that
-- can move or be deleted.
--
-- The registration goes in the TSUpdate autocmd because install and
-- update reload that table and drop anything added to it directly.
--
-- generate because hml commits grammar.js and its scanner, not the C
-- the CLI writes from them. laptop.sh installs tree-sitter-cli, and
-- generating here builds against the ABI this nvim speaks rather than
-- whatever version last ran. generate_from_json is off for the same
-- reason: the json is generated too, so grammar.js is the only source.
--
-- No revision, so nothing here goes stale as the grammar moves, and
-- ts_to_update would rebuild it on every start for want of one to
-- compare. Installed once. To pick up a grammar change:
-- `:lua require("nvim-treesitter.install").install({ "hml" }, { force = true })`
vim.api.nvim_create_autocmd("User", {
	pattern = "TSUpdate",
	callback = function()
		require("nvim-treesitter.parsers").hml = {
			install_info = {
				url = "https://github.com/croaky/hml",
				branch = "main",
				queries = "queries",
				generate = true,
				generate_from_json = false,
			},
			tier = 0,
		}
	end,
})
if not vim.tbl_contains(ts_installed, "hml") then
	require("nvim-treesitter.install").install({ "hml" })
end

vim.api.nvim_create_autocmd("FileType", {
	callback = function()
		pcall(vim.treesitter.start)
		vim.bo.indentexpr = "v:lua.require'nvim-treesitter'.indentexpr()"
	end,
})

-- Catppuccin Frappe syntax highlighting after Treesitter
-- :so $VIMRUNTIME/syntax/hitest.vim
require("catppuccin").setup({
	flavour = "frappe",
	transparent_background = true,
	integrations = {
		default_integrations = false,
		auto_integrations = true,
	},
})
vim.cmd.colorscheme("catppuccin")
