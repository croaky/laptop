-- Test the trust rules in vim/init.lua. test/nvim_test.sh makes the
-- fixtures and runs this file. Exit status 0 means every test passed.

local markers = vim.env.MARKERS
local failures = 0

local function fail(msg)
	io.stderr:write("FAIL: " .. msg .. "\n")
	failures = failures + 1
end

local function marker(name)
	return vim.uv.fs_stat(markers .. "/" .. name) ~= nil
end

local function open(path)
	vim.cmd.edit(vim.fn.fnameescape(path))
	return vim.api.nvim_get_current_buf()
end

-- Behavior: Neovim, and each program it starts, gets a PATH with only
-- absolute directories. package.path and package.cpath hold only
-- absolute templates, so require never loads from the working
-- directory.
for _, dir in ipairs(vim.split(vim.env.PATH, ":", { plain = true })) do
	if dir:sub(1, 1) ~= "/" then
		fail("PATH has a relative entry: " .. vim.inspect(dir))
	end
end
for name, list in pairs({ ["package.path"] = package.path, ["package.cpath"] = package.cpath }) do
	for _, entry in ipairs(vim.split(list, ";", { plain = true })) do
		if entry ~= "" and entry:sub(1, 1) ~= "/" then
			fail(name .. " has a relative entry: " .. vim.inspect(entry))
		end
	end
end
if pcall(require, "repo_probe") or marker("lua-probe") then
	fail("require loaded repo_probe.lua from the working directory")
end
local ok_native, err_native = pcall(require, "repo_native")
if ok_native or tostring(err_native):find("./repo_native.so", 1, true) then
	fail("require probed ./repo_native.so in the working directory: " .. tostring(err_native))
end

-- Behavior: drawing the status line runs no project git.
_G.get_user()
if marker("git") then
	fail("the status line ran ./bin/git")
end

-- Boundary: vim/init.lua starts no process with a string literal,
-- because Neovim gives a string to a shell. This check cannot see a
-- command that a variable holds; test/argv_test.lua guards those.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
for n, l in ipairs(vim.fn.readfile(root .. "/vim/init.lua")) do
	local code = l:gsub("%-%-.*$", "")
	for _, fn in ipairs({ "system", "systemlist", "jobstart", "termopen" }) do
		if code:match(fn .. "%(%s*[\"']") then
			fail(("vim/init.lua:%d passes a string command: %s"):format(n, vim.trim(l)))
		end
	end
end

-- Boundary: lazy.nvim must not auto-install missing plugins on startup.
-- vim/sync-plugins.sh clones and verifies each plugin at its locked
-- commit before Neovim runs.
if require("lazy.core.config").options.install.missing ~= false then
	fail("lazy.nvim install.missing must be false")
end

local conform = require("conform")

-- Behavior: the dprint formatter runs ~/.local/bin/dprint by path,
-- never node_modules/.bin/dprint from the project.
local buf = open(vim.env.UNTRUSTED .. "/x.json")
local info = conform.get_formatter_info("dprint", buf)
local want = vim.fn.expand("~/.local/bin/dprint")
if info.command ~= want then
	fail("dprint command is " .. tostring(info.command) .. ", want " .. want)
end

-- Boundary: in an untrusted repo, dprint reads the user's config, not
-- the project dprint.json. The project config sets indentWidth 8.
conform.format({ bufnr = buf, async = false, timeout_ms = 10000, formatters = { "dprint" } })
if marker("dprint") then
	fail("format ran node_modules/.bin/dprint")
end
local line = vim.api.nvim_buf_get_lines(buf, 1, 2, false)[1] or ""
if line ~= '  "a": {' then
	fail("dprint did not format with the user config in an untrusted repo: " .. vim.inspect(line))
end

-- Behavior: in a trusted repo, dprint keeps the project config.
buf = open(vim.env.TRUSTED .. "/x.json")
conform.format({ bufnr = buf, async = false, timeout_ms = 10000, formatters = { "dprint" } })
line = vim.api.nvim_buf_get_lines(buf, 1, 2, false)[1] or ""
if not line:match("^        ") then
	fail("dprint did not read the project config in a trusted repo")
end

-- Behavior: in a linked worktree and a tracked nested module of a
-- trusted repo, dprint keeps the tracked project config.
buf = open(vim.env.TRUSTED_WT .. "/x.json")
conform.format({ bufnr = buf, async = false, timeout_ms = 10000, formatters = { "dprint" } })
line = vim.api.nvim_buf_get_lines(buf, 1, 2, false)[1] or ""
if not line:match("^        ") then
	fail("dprint did not read the tracked config in a linked worktree")
end
buf = open(vim.env.TRUSTED .. "/sub/x.json")
conform.format({ bufnr = buf, async = false, timeout_ms = 10000, formatters = { "dprint" } })
line = vim.api.nvim_buf_get_lines(buf, 1, 2, false)[1] or ""
if line ~= '      "a": {' then
	fail("dprint did not read the tracked nested config: " .. vim.inspect(line))
end

-- Boundary: untracked and ignored dprint.json files under a trusted
-- repo are skipped. Under TRUSTED, dprint falls back to the repo's
-- tracked config (indentWidth 8). Under BARE, dprint falls back to the
-- user config (indentWidth 2).
for _, sub in ipairs({ "tmp/thirdparty", "untracked/thirdparty" }) do
	buf = open(vim.env.TRUSTED .. "/" .. sub .. "/x.json")
	conform.format({ bufnr = buf, async = false, timeout_ms = 10000, formatters = { "dprint" } })
	line = vim.api.nvim_buf_get_lines(buf, 1, 2, false)[1] or ""
	if not line:match("^        ") then
		fail("dprint read untracked config in TRUSTED/" .. sub .. ": " .. vim.inspect(line))
	end
	buf = open(vim.env.TRUSTED .. "/" .. sub .. "/doc.md")
	conform.format({ bufnr = buf, async = false, timeout_ms = 10000, formatters = { "dprint" } })
end
buf = open(vim.env.BARE .. "/tmp/thirdparty/x.json")
conform.format({ bufnr = buf, async = false, timeout_ms = 10000, formatters = { "dprint" } })
line = vim.api.nvim_buf_get_lines(buf, 1, 2, false)[1] or ""
if line ~= '  "a": {' then
	fail("dprint read untracked config in BARE/tmp/thirdparty: " .. vim.inspect(line))
end

-- Boundary: in a trusted repo with no dprint config, dprint reads the
-- user's config, not the dprint.json of the untrusted repo where
-- Neovim runs.
buf = open(vim.env.BARE .. "/x.json")
conform.format({ bufnr = buf, async = false, timeout_ms = 10000, formatters = { "dprint" } })
line = vim.api.nvim_buf_get_lines(buf, 1, 2, false)[1] or ""
if line ~= '  "a": {' then
	fail("dprint did not format with the user config in a trusted repo with no config: " .. vim.inspect(line))
end

-- Boundary: in an untrusted repo, a go.mod that pins pgfmt selects no
-- SQL formatter, so go tool builds no repo code.
local function sql_formatters(dir)
	local b = open(dir .. "/q.sql")
	return vim.tbl_map(function(f)
		return f.name
	end, conform.list_formatters(b))
end
local got = sql_formatters(vim.env.UNTRUSTED)
if #got ~= 0 then
	fail("untrusted SQL formatters are " .. vim.inspect(got) .. ", want {}")
end

-- Behavior: in a trusted repo, its linked worktree, and a tracked
-- nested module, the pgfmt pin still selects pgfmt.
got = sql_formatters(vim.env.TRUSTED)
if not vim.deep_equal(got, { "pgfmt" }) then
	fail("trusted SQL formatters are " .. vim.inspect(got) .. ', want { "pgfmt" }')
end
got = sql_formatters(vim.env.TRUSTED_WT)
if not vim.deep_equal(got, { "pgfmt" }) then
	fail("worktree SQL formatters are " .. vim.inspect(got) .. ', want { "pgfmt" }')
end
got = sql_formatters(vim.env.TRUSTED .. "/sub")
if not vim.deep_equal(got, { "pgfmt" }) then
	fail("tracked nested SQL formatters are " .. vim.inspect(got) .. ', want { "pgfmt" }')
end

-- Boundary: an untracked or ignored go.mod under a trusted repo
-- selects no SQL formatter, and goimportslocal does not run go tool
-- from untracked go.mod or tools.mod.
for _, dir in ipairs({
	vim.env.TRUSTED .. "/tmp/thirdparty",
	vim.env.TRUSTED .. "/untracked/thirdparty",
	vim.env.BARE .. "/tmp/thirdparty",
}) do
	got = sql_formatters(dir)
	if #got ~= 0 then
		fail("untracked SQL formatters in " .. dir .. " are " .. vim.inspect(got) .. ", want {}")
	end
end
for _, sub in ipairs({ "tmp/thirdparty", "untracked/thirdparty" }) do
	buf = open(vim.env.TRUSTED .. "/" .. sub .. "/a.go")
	conform.format({ bufnr = buf, async = false, timeout_ms = 10000, formatters = { "goimportslocal" } })
	if marker("goimports-untracked") then
		fail("goimportslocal ran go tool from untracked TRUSTED/" .. sub)
	end
end

-- Boundary: git exports GIT_DIR and GIT_INDEX_FILE to the editor that
-- it starts. With them set to DECOY, format on save still reads only the
-- tracked files of the repo that holds the buffer.
vim.env.GIT_DIR = vim.env.DECOY .. "/.git"
vim.env.GIT_WORK_TREE = vim.env.DECOY
vim.env.GIT_INDEX_FILE = vim.env.DECOY .. "/.git/index"
for _, case in ipairs({
	{ vim.env.TRUSTED .. "/x.json", "^        " },
	{ vim.env.TRUSTED .. "/tmp/thirdparty/x.json", "^        " },
	{ vim.env.TRUSTED .. "/untracked/thirdparty/x.json", "^        " },
	{ vim.env.BARE .. "/tmp/thirdparty/x.json", '^  "' },
}) do
	buf = open(case[1])
	conform.format({ bufnr = buf, async = false, timeout_ms = 10000, formatters = { "dprint" } })
	line = vim.api.nvim_buf_get_lines(buf, 1, 2, false)[1] or ""
	if not line:match(case[2]) then
		fail("dprint used the wrong config with GIT_DIR set for " .. case[1] .. ": " .. vim.inspect(line))
	end
end
for _, sub in ipairs({ "tmp/thirdparty", "untracked/thirdparty" }) do
	got = sql_formatters(vim.env.TRUSTED .. "/" .. sub)
	if #got ~= 0 then
		fail("SQL formatters with GIT_DIR set in " .. sub .. " are " .. vim.inspect(got) .. ", want {}")
	end
	buf = open(vim.env.TRUSTED .. "/" .. sub .. "/a.go")
	conform.format({ bufnr = buf, async = false, timeout_ms = 10000, formatters = { "goimportslocal" } })
	if marker("goimports-untracked") then
		fail("goimportslocal ran untracked go tool with GIT_DIR set in " .. sub)
	end
end
vim.env.GIT_DIR = nil
vim.env.GIT_WORK_TREE = nil
vim.env.GIT_INDEX_FILE = nil

-- Boundary: through a symlink in an untrusted repo whose go.mod pins
-- pgfmt, into a trusted repo with no go.mod, the SQL rule selects no
-- formatter. The trust check and the go.mod search use one path. The
-- buffer gets its name before the symlink exists, so the name keeps
-- the symlink.
buf = open(vim.env.LINKED .. "/q.sql")
assert(vim.uv.fs_symlink(vim.env.BARE, vim.env.LINKED))
got = vim.tbl_map(function(f)
	return f.name
end, conform.list_formatters(buf))
if #got ~= 0 then
	fail("SQL formatters through a symlink are " .. vim.inspect(got) .. ", want {}")
end

-- Boundary: in a trusted repo with no go.mod, a go.mod above the repo
-- selects no SQL formatter.
got = sql_formatters(vim.env.NESTED)
if #got ~= 0 then
	fail("SQL formatters with a go.mod above the repo are " .. vim.inspect(got) .. ", want {}")
end

-- Boundary: formatting a Go file in an untrusted repo, or resolving
-- pgfmt in a trusted repo while Neovim runs in an untrusted directory,
-- loads no Lua module from the working directory.
buf = open(vim.env.UNTRUSTED .. "/a.go")
conform.format({ bufnr = buf, async = false, timeout_ms = 10000, formatters = { "goimportslocal" } })
if marker("lua-goimportslocal") then
	fail("goimportslocal format loaded conform/formatters/goimportslocal.lua from cwd")
end
if conform.formatters.goimportslocal.inherit ~= false then
	fail("goimportslocal must set inherit = false")
end
if conform.formatters.pgfmt.inherit ~= false then
	fail("pgfmt must set inherit = false")
end

-- Behavior: pgfmt runs in the trusted module root with go.work off,
-- and PWD names that root, not the directory where Neovim runs.
local pgfmt = conform.formatters.pgfmt
local ctx = { dirname = vim.env.TRUSTED }
local cwd = pgfmt.cwd(pgfmt, ctx)
if cwd ~= vim.env.TRUSTED then
	fail("pgfmt cwd is " .. vim.inspect(cwd) .. ", want " .. vim.env.TRUSTED)
end
local env = pgfmt.env(pgfmt, ctx)
if env.GOWORK ~= "off" or env.PWD ~= vim.env.TRUSTED then
	fail("pgfmt env is " .. vim.inspect(env))
end
buf = open(vim.env.TRUSTED .. "/q.sql")
conform.get_formatter_info("pgfmt", buf)
if marker("lua-pgfmt") then
	fail("pgfmt lookup loaded conform/formatters/pgfmt.lua from cwd")
end

-- Boundary: opening index or index.lock inside a tracked bare-layout
-- directory loads plain text and runs no git command from its config.
-- Buffers in that directory resolve to the enclosing repo's .git, not
-- the bare-layout directory, also on a fugitive status refresh.
for _, item in ipairs({ { "index", "plain index" }, { "index.lock", "plain lock" } }) do
	buf = open(vim.env.UNTRUSTED .. "/embedded/" .. item[1])
	local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
	if not vim.deep_equal(lines, { item[2] }) then
		fail("embedded/" .. item[1] .. " did not load as plain text: " .. vim.inspect(lines))
	end
	if vim.bo[buf].filetype == "fugitive" then
		fail("embedded/" .. item[1] .. " opened as a fugitive buffer")
	end
	if marker("bare") then
		fail("opening embedded/" .. item[1] .. " ran a command from embedded/config")
	end
end
buf = open(vim.env.UNTRUSTED .. "/embedded/note.txt")
local git_dir = vim.fn.FugitiveGitDir(buf)
if git_dir ~= vim.env.UNTRUSTED .. "/.git" then
	fail(
		"FugitiveGitDir inside embedded bare layout is "
			.. vim.inspect(git_dir)
			.. ", want "
			.. vim.env.UNTRUSTED
			.. "/.git"
	)
end
vim.fn.FugitiveDidChange(buf)
vim.cmd("silent Git status")
if marker("bare") then
	fail("fugitive status inside embedded bare layout ran a command from embedded/config")
end

-- Boundary: loading, reading, writing, or sourcing a fugitive:// URL
-- that names an embedded bare-layout directory (relative, absolute, or
-- via .., with or without an object) runs no git command from its config.
local hostile_urls = {
	"fugitive://embedded//",
	"fugitive://embedded//0/note.txt",
	"fugitive://" .. vim.env.UNTRUSTED .. "/embedded//",
	"fugitive://" .. vim.env.UNTRUSTED .. "/embedded//0/note.txt",
	"fugitive://" .. vim.env.UNTRUSTED .. "/.git/../embedded//",
	"fugitive://" .. vim.env.UNTRUSTED .. "/.git/../embedded//0/note.txt",
}
for _, url in ipairs(hostile_urls) do
	buf = open(url)
	if vim.bo[buf].filetype == "fugitive" then
		fail("opening " .. url .. " loaded a fugitive buffer")
	end
	if vim.fn.FugitiveGitDir(buf) ~= "" then
		fail("FugitiveGitDir for " .. url .. " is " .. vim.inspect(vim.fn.FugitiveGitDir(buf)) .. ', want ""')
	end
	pcall(vim.cmd, "silent write")
	pcall(vim.cmd, "silent read " .. vim.fn.fnameescape(url))
	pcall(vim.cmd, "silent 1write " .. vim.fn.fnameescape(url))
	pcall(vim.cmd, "silent source " .. vim.fn.fnameescape(url))
	if marker("bare") then
		fail("fugitive:// handler for " .. url .. " ran a command from embedded/config")
	end
end

-- Behavior: fugitive still detects a normal repo and a linked worktree,
-- and fugitive:// URLs for their .git dirs still work.
buf = open(vim.env.TRUSTED .. "/x.json")
git_dir = vim.fn.FugitiveGitDir(buf)
if git_dir ~= vim.env.TRUSTED .. "/.git" then
	fail("FugitiveGitDir in TRUSTED is " .. vim.inspect(git_dir) .. ", want " .. vim.env.TRUSTED .. "/.git")
end
buf = open("fugitive://" .. vim.env.TRUSTED .. "/.git//")
if vim.bo[buf].filetype ~= "fugitive" then
	fail("fugitive:// status URL for TRUSTED did not load a fugitive buffer")
end
buf = open("fugitive://" .. vim.env.TRUSTED .. "/.git//0/go.mod")
local blob_lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
if blob_lines[1] ~= "module example.com/fixture" then
	fail("fugitive:// blob URL for TRUSTED read " .. vim.inspect(blob_lines[1]) .. ", want module example.com/fixture")
end
buf = open(vim.env.TRUSTED_WT .. "/x.json")
git_dir = vim.fn.FugitiveGitDir(buf)
if not git_dir:find("/.git/worktrees/", 1, true) then
	fail("FugitiveGitDir in TRUSTED_WT did not resolve a worktree git dir: " .. vim.inspect(git_dir))
end
buf = open("fugitive://" .. git_dir .. "//")
if vim.bo[buf].filetype ~= "fugitive" then
	fail("fugitive:// status URL for TRUSTED_WT did not load a fugitive buffer")
end

-- Boundary: opening a term:// buffer runs no shell command, so a tags
-- entry or gf target in an untrusted repo cannot execute arbitrary code.
local term_marker = markers .. "/term-url"
buf = open("term://.//sh -c 'touch " .. term_marker .. "'")
vim.wait(300, function()
	return marker("term-url")
end, 20)
if marker("term-url") then
	fail("opening a term:// buffer ran its embedded shell command")
end
if vim.bo[buf].buftype == "terminal" then
	fail("opening a term:// buffer created a terminal buffer")
end

-- Behavior: :terminal still starts a terminal buffer.
vim.cmd("enew | terminal true")
if vim.bo.buftype ~= "terminal" then
	fail(":terminal did not create a terminal buffer")
end

-- Boundary: a fugitive:// URL for the .git of an untrusted repo runs no
-- git with its config.
vim.fn.system({ "git", "-C", vim.env.UNTRUSTED, "config", "core.fsmonitor", "touch " .. markers .. "/fsmonitor" })
for _, url in ipairs({ "fugitive://.git//", "fugitive://" .. vim.env.UNTRUSTED .. "/.git//" }) do
	open(url)
	if marker("fsmonitor") then
		fail(url .. " ran core.fsmonitor")
	end
end

-- Boundary: a ~ path runs no git in a literal ~ directory. Neovim
-- expands ~ to the trusted repo, but git does not.
local home = vim.env.HOME
vim.env.HOME = vim.fs.dirname(vim.env.TRUSTED)
local tilde = "~/" .. vim.fs.basename(vim.env.TRUSTED) .. "/.git"
local literal = vim.env.UNTRUSTED .. "/" .. tilde
vim.fn.mkdir(vim.fs.dirname(literal), "p")
vim.fn.system({ "git", "init", "-q", vim.fs.dirname(literal) })
vim.fn.system({ "git", "--git-dir", literal, "config", "core.fsmonitor", "touch " .. markers .. "/tilde" })
local cwd = vim.fn.getcwd()
vim.cmd.cd(vim.fn.fnameescape(vim.env.UNTRUSTED))
if vim.fn.FugitiveGitDir(tilde) ~= "" then
	fail("FugitiveGitDir accepts " .. tilde)
end
local url = "fugitive://" .. tilde .. "//"
if _G.fugitive_trusted(url) then
	fail(url .. " is trusted")
end
buf = open(url)
pcall(vim.cmd, "silent write")
pcall(vim.cmd, "silent read " .. vim.fn.fnameescape(url))
pcall(vim.cmd, "silent source " .. vim.fn.fnameescape(url))
if marker("tilde") then
	fail(url .. " ran core.fsmonitor")
end
vim.cmd.cd(vim.fn.fnameescape(cwd))
vim.env.HOME = home

-- Boundary: a directory name runs no command when Neovim opens a file in
-- it or searches from it.
local evil = vim.env.UNTRUSTED .. "/a`touch dirname-ran`$(touch dirname-ran)"
vim.fn.mkdir(evil, "p")
for _, name in ipairs({ "m.rs", "m.rb", "m.txt" }) do
	vim.fn.writefile({ "nothing" }, evil .. "/" .. name)
	pcall(open, evil .. "/" .. name)
	pcall(vim.fn.findfile, "nothing-here", vim.fn.expand("%:p:h") .. ";")
	pcall(vim.cmd, "normal! gf")
end
if #vim.fs.find("dirname-ran", { path = vim.env.UNTRUSTED, limit = 1 }) > 0 then
	fail("a directory name ran a command")
end
if vim.trim(vim.fn.system("echo ok")) ~= "ok" then
	fail("the shell no longer runs commands")
end

-- Boundary: no tags file is read, and no tagfunc is set.
vim.fn.writefile({ "word\tx.json\t:let g:planted = 1" }, vim.env.UNTRUSTED .. "/tags")
for _, name in ipairs({ "/x.json", "/m.rb" }) do
	open(vim.env.UNTRUSTED .. name)
	if #vim.fn.tagfiles() > 0 or vim.tbl_contains(vim.opt.complete:get(), "t") then
		fail("tags files are read for " .. name)
	end
end

-- Boundary: no netrw URL handler stays.
for _, au in ipairs(vim.api.nvim_get_autocmds({ event = { "BufReadCmd", "SourceCmd", "BufWriteCmd" } })) do
	if au.pattern:find("^file://") or au.pattern:find("^scp://") then
		fail("netrw handler stays for " .. au.pattern)
	end
end

-- Boundary: a repo's .tutor file is text.
vim.fn.writefile({ ">> :let g:planted = 1" }, vim.env.UNTRUSTED .. "/a.tutor")
open(vim.env.UNTRUSTED .. "/a.tutor")
if vim.bo.filetype == "tutor" or vim.fn.maparg(">>", "n") ~= "" then
	fail("a .tutor file got the tutor filetype")
end

-- Boundary: K in a racket buffer is the rg search.
vim.fn.writefile({ "word" }, vim.env.UNTRUSTED .. "/a.rkt")
open(vim.env.UNTRUSTED .. "/a.rkt")
for _, mode in ipairs({ "n", "x" }) do
	local k = vim.fn.maparg("K", mode, false, true)
	if not k.callback or not debug.getinfo(k.callback, "S").source:find("vim/init.lua", 1, true) then
		fail("K in mode " .. mode .. " is not the rg search in a racket buffer")
	end
end

-- Boundary: a filetype that is not in the list loads no ftplugin, indent,
-- or syntax file. Behavior: a listed filetype loads them.
local function loaded(name)
	vim.fn.writefile({ "x" }, vim.env.UNTRUSTED .. "/" .. name)
	open(vim.env.UNTRUSTED .. "/" .. name)
	return { plugin = vim.b.did_ftplugin, indent = vim.b.did_indent, syntax = vim.b.current_syntax }
end
for _, name in ipairs({ "b.py", "b.rkt", "b.rb", "b.tsx", "Dockerfile" }) do
	local state = loaded(name)
	if next(state) then
		fail(name .. " loaded filetype files: " .. vim.inspect(state))
	end
end
for _, name in ipairs({ "b.rs", "b.go", "b.sh", "b.ts", "b.js", "b.lua", "b.sql", "b.md" }) do
	if not loaded(name).plugin then
		fail(name .. " did not load its ftplugin")
	end
end
if loaded("c.rs").syntax ~= "rust" then
	fail("a Rust file has no syntax colors")
end
local sourced = vim.fn.execute("scriptnames")
for _, name in ipairs({ "python", "racket", "ruby", "dockerfile", "typescriptreact" }) do
	if sourced:find("/" .. name .. ".vim", 1, true) then
		fail("Neovim sourced " .. name .. ".vim")
	end
end

-- Behavior: CTRL-] follows a link in :help.
vim.cmd("help quickfix")
vim.fn.search("|:cc|")
vim.cmd("normal! l\29")
if not vim.api.nvim_get_current_line():find("*:cc*", 1, true) then
	fail("CTRL-] did not follow a help link: " .. vim.api.nvim_get_current_line())
end
vim.cmd.helpclose()

-- Boundary: no Python provider starts.
if vim.g.loaded_python3_provider ~= 0 or vim.fn.has("python3") ~= 0 then
	fail("the python3 provider is on")
end

-- Boundary: lua_ls starts only for a trusted repo.
local function lua_root(path)
	local got
	vim.fn.writefile({ "return 1" }, path)
	vim.lsp.config.lua_ls.root_dir(open(path), function(dir)
		got = dir
	end)
	return got
end
if lua_root(vim.env.UNTRUSTED .. "/a.lua") then
	fail("lua_ls starts in an untrusted repo")
end
if lua_root(vim.env.TRUSTED .. "/a.lua") ~= vim.env.TRUSTED then
	fail("lua_ls does not start in a trusted repo")
end
vim.fn.writefile({ "{}" }, vim.env.TRUSTED .. "/.luarc.json")
if lua_root(vim.env.TRUSTED .. "/a.lua") then
	fail("lua_ls starts with an untracked .luarc.json")
end

-- Boundary: tsc gets its root without running a repo's
-- node_modules/.bin/tsc.
local ts_root
vim.fn.writefile({ "export {}" }, vim.env.UNTRUSTED .. "/a.ts")
vim.lsp.config.tsc.root_dir(open(vim.env.UNTRUSTED .. "/a.ts"), function(dir)
	ts_root = dir
end)
if ts_root ~= vim.env.UNTRUSTED then
	fail("tsc got the wrong root: " .. vim.inspect(ts_root))
end
if marker("tsc") then
	fail("opening a TypeScript file ran node_modules/.bin/tsc")
end

-- Boundary: each enabled server has a recorded reason in vim/init.lua.
local servers = {}
for _, l in ipairs(vim.fn.readfile(root .. "/vim/init.lua")) do
	servers[#servers + 1] = l:match('^vim%.lsp%.enable%("([%w_]+)"%)')
end
if not vim.deep_equal(servers, { "bashd", "gopls", "superhtml", "lua_ls", "tsc" }) then
	fail("review the trust of a new language server: " .. vim.inspect(servers))
end

-- Stop each LSP client and wait for its process to exit before Neovim
-- exits. Opening a .go file starts gopls, which writes cache and
-- telemetry files into the temporary HOME. If gopls keeps writing
-- after Neovim exits, the EXIT trap in test/nvim_test.sh fails in
-- `rm -rf` with "Directory not empty".
local clients = vim.lsp.get_clients()
if #clients > 0 then
	for _, client in ipairs(clients) do
		client:stop(true)
	end
	vim.wait(5000, function()
		return #vim.lsp.get_clients() == 0
	end, 20)
end

if failures > 0 then
	vim.cmd("cquit 1")
end
io.stdout:write("ok nvim_test\n")
vim.cmd("qall!")
