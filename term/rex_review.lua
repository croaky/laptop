-- Neovim code review buffer launched by bin/rex-review in a Rex split.
-- Renders a unified git diff, tracks exact file:line locations, and
-- sends review comments to the originating Rex pane with `rex send`.

local repo = vim.env.REX_REVIEW_REPO or vim.fn.getcwd()
local target_session = vim.env.REX_REVIEW_SESSION or ""
local target_block = vim.env.REX_REVIEW_BLOCK or ""

local mode = "uncommitted" -- "uncommitted" or "branch"
local line_map = {}
local file_count = 0
local ns = vim.api.nvim_create_namespace("rex_review")

local buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_set_current_buf(buf)
vim.bo[buf].buftype = "nofile"
vim.bo[buf].bufhidden = "wipe"
vim.bo[buf].swapfile = false
vim.bo[buf].filetype = "diff"
vim.wo.number = true
vim.wo.relativenumber = false
vim.wo.wrap = false
vim.wo.cursorline = true

local function run_cmd(argv)
	local out = vim.system(argv, { cwd = repo, text = true }):wait()
	return out.code, out.stdout or "", out.stderr or ""
end

-- The git-trust script in the laptop checkout that holds this file.
-- Rex starts the review pane with no shell, so PATH does not hold the
-- bin directory of the checkout. `git trust` then fails because git
-- cannot find git-trust, and a trusted repo shows as not trusted.
-- bin/rex-review also runs the script by its path.
local git_trust = vim.fn.fnamemodify(vim.fn.resolve(debug.getinfo(1, "S").source:sub(2)), ":h:h") .. "/bin/git-trust"
if vim.fn.executable(git_trust) ~= 1 then
	git_trust = "git-trust"
end

local function is_trusted()
	local ok, proc = pcall(vim.system, { git_trust, "--check", repo }, { cwd = "/", text = true })
	return ok and proc:wait().code == 0
end

local function git_lines(args)
	local argv = { "git", "--no-pager" }
	for _, a in ipairs(args) do
		table.insert(argv, a)
	end
	local code, stdout = run_cmd(argv)
	if stdout == "" then
		return code, {}
	end
	return code, vim.split(stdout, "\n", { plain = true, trimempty = true })
end

local function build_diff(diff_mode)
	local active_mode = diff_mode or mode
	local lines = {}
	if active_mode == "branch" then
		local base = "main"
		local code = select(1, git_lines({ "rev-parse", "--verify", "--quiet", base }))
		if code ~= 0 then
			base = "origin/main"
		end
		local _, diff = git_lines({ "diff", "--no-color", base .. "...HEAD" })
		for _, l in ipairs(diff) do
			table.insert(lines, l)
		end
		return lines
	end

	local _, tracked = git_lines({ "diff", "--no-color", "HEAD" })
	for _, l in ipairs(tracked) do
		table.insert(lines, l)
	end

	local _, untracked = git_lines({ "ls-files", "--others", "--exclude-standard" })
	for _, rel in ipairs(untracked) do
		local _, udiff = git_lines({ "diff", "--no-color", "--no-index", "--", "/dev/null", rel })
		for _, l in ipairs(udiff) do
			table.insert(lines, l)
		end
	end

	return lines
end

local function index_diff(lines)
	line_map = {}
	file_count = 0
	local current_file = nil
	local new_line = nil

	for row, text in ipairs(lines) do
		if text:sub(1, 11) == "diff --git " then
			file_count = file_count + 1
			local bpath = text:match(" b/(.+)$")
			if bpath then
				current_file = bpath
			end
			new_line = nil
			line_map[row] = { file = current_file, line = 1 }
		elseif text:sub(1, 6) == "+++ b/" then
			current_file = text:sub(7)
			line_map[row] = { file = current_file, line = 1 }
		elseif text:sub(1, 4) == "+++ " then
			local p = text:sub(5)
			if p ~= "/dev/null" then
				current_file = p
			end
		elseif text:sub(1, 3) == "@@ " then
			local start_str = text:match("%+(%d+)")
			new_line = tonumber(start_str) or 1
			line_map[row] = { file = current_file, line = new_line }
		elseif new_line ~= nil then
			local prefix = text:sub(1, 1)
			if prefix == "+" or prefix == " " then
				line_map[row] = { file = current_file, line = new_line }
				new_line = new_line + 1
			elseif prefix == "-" then
				line_map[row] = { file = current_file, line = new_line }
			end
		end
	end
end

local function update_statusline()
	local label = mode == "uncommitted" and "Uncommitted" or "Branch vs main"
	local files_label = file_count == 1 and "1 file" or (file_count .. " files")
	vim.wo.statusline = string.format(
		" Review: %s (%s)  %%=  ]f/[f file · ]h/[h hunk · c comment · Enter open · r refresh · m mode · q quit ",
		label,
		files_label
	)
end

local function refresh(fallback_to_branch)
	local pos = vim.api.nvim_win_get_cursor(0)
	local lines
	if not is_trusted() then
		lines = {
			"Repository is not trusted.",
			"",
			"Run 'git trust' in " .. repo .. " to review changes, then press r.",
		}
		line_map = {}
		file_count = 0
	else
		lines = build_diff()
		if #lines == 0 and fallback_to_branch and mode == "uncommitted" then
			local branch_lines = build_diff("branch")
			if #branch_lines > 0 then
				mode = "branch"
				lines = branch_lines
			end
		end
		if #lines == 0 then
			local label = mode == "uncommitted" and "uncommitted" or "branch"
			lines = {
				"No " .. label .. " changes.",
				"",
				"Press m to toggle mode, r to refresh, or q to close.",
			}
			line_map = {}
			file_count = 0
		else
			index_diff(lines)
		end
	end

	vim.bo[buf].modifiable = true
	vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
	vim.bo[buf].modifiable = false
	update_statusline()

	local max_row = math.max(1, #lines)
	vim.api.nvim_win_set_cursor(0, { math.min(pos[1], max_row), 0 })
end

local function jump_pattern(pattern, flags)
	vim.fn.search(pattern, flags)
end

local function send_comment(start_row, end_row)
	local first = line_map[start_row]
	local last = line_map[end_row]
	if not first or not first.file then
		vim.notify("Move cursor onto a diff hunk to comment", vim.log.levels.WARN)
		return
	end

	local ref = first.file .. ":" .. tostring(first.line or 1)
	if last and last.file == first.file and last.line and last.line ~= first.line then
		local lo = math.min(first.line, last.line)
		local hi = math.max(first.line, last.line)
		ref = string.format("%s:%d-%d", first.file, lo, hi)
	end

	vim.ui.input({ prompt = "Comment (" .. ref .. "): " }, function(text)
		if not text or vim.trim(text) == "" then
			return
		end
		local payload = ref .. ": " .. vim.trim(text) .. " "
		if target_block == "" then
			vim.fn.setreg("+", payload)
			vim.notify("Copied comment to clipboard: " .. ref)
			return
		end

		local argv = { "rex", "send", "-b", target_block }
		if target_session ~= "" then
			table.insert(argv, "-s")
			table.insert(argv, target_session)
		end
		table.insert(argv, payload)

		local code, _, stderr = run_cmd(argv)
		if code ~= 0 then
			vim.notify("rex send failed: " .. vim.trim(stderr), vim.log.levels.ERROR)
			return
		end

		vim.api.nvim_buf_set_extmark(buf, ns, end_row - 1, 0, {
			virt_text = { { "  [sent: " .. vim.trim(text) .. "]", "Comment" } },
			virt_text_pos = "eol",
		})
	end)
end

local function open_at_cursor()
	local row = vim.api.nvim_win_get_cursor(0)[1]
	local loc = line_map[row]
	if not loc or not loc.file then
		return
	end
	local full = repo .. "/" .. loc.file
	if vim.fn.filereadable(full) ~= 1 then
		vim.notify("File not found: " .. loc.file, vim.log.levels.WARN)
		return
	end
	vim.cmd.split(vim.fn.fnameescape(full))
	if loc.line then
		pcall(vim.api.nvim_win_set_cursor, 0, { loc.line, 0 })
		vim.cmd("normal! zz")
	end
end

local map = function(lhs, fn, desc, modes)
	vim.keymap.set(modes or "n", lhs, fn, { buffer = buf, silent = true, desc = desc })
end

map("]f", function()
	jump_pattern("^diff --git ", "W")
end, "Next file")
map("[f", function()
	jump_pattern("^diff --git ", "bW")
end, "Previous file")
map("]h", function()
	jump_pattern("^@@ ", "W")
end, "Next hunk")
map("[h", function()
	jump_pattern("^@@ ", "bW")
end, "Previous hunk")
map("r", function()
	refresh()
end, "Refresh diff")
map("m", function()
	mode = mode == "uncommitted" and "branch" or "uncommitted"
	refresh()
end, "Toggle uncommitted/branch diff")
map("<CR>", open_at_cursor, "Open file at line")
map("gf", open_at_cursor, "Open file at line")
map("c", function()
	local row = vim.api.nvim_win_get_cursor(0)[1]
	send_comment(row, row)
end, "Comment on line")
map("c", function()
	local start_row = vim.fn.line("v")
	local end_row = vim.fn.line(".")
	if start_row > end_row then
		start_row, end_row = end_row, start_row
	end
	vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "n", false)
	vim.schedule(function()
		send_comment(start_row, end_row)
	end)
end, "Comment on selected range", "v")
map("q", function()
	vim.cmd("qa!")
end, "Close review")

refresh(true)
