-- Rex configuration.
-- laptop.sh links ~/.config/rex/init.lua to this file.

local image_exts = {
	png = true,
	jpg = true,
	jpeg = true,
	gif = true,
	webp = true,
}

local shell_names = {
	ash = true,
	bash = true,
	csh = true,
	dash = true,
	fish = true,
	ksh = true,
	mksh = true,
	nu = true,
	sh = true,
	tcsh = true,
	zsh = true,
}

local remote_names = {
	["mosh-client"] = true,
	slogin = true,
	ssh = true,
}

local function file_exists(path)
	local f = io.open(path, "r")
	if not f then
		return false
	end
	f:close()
	return true
end

local function is_regular_file(path)
	local link = rex.exec({ "/bin/test", "-L", path })
	if link and link.ok then
		return false
	end
	local file = rex.exec({ "/bin/test", "-f", path })
	return file ~= nil and file.ok == true
end

local function dir_exists(path)
	local res = rex.exec({ "/bin/test", "-d", path })
	return res ~= nil and res.ok == true
end

local function dir_name(path)
	return path:match("^(.*)/[^/]+$")
end

local function add_unique(list, seen, value)
	if value and value ~= "" and not seen[value] then
		seen[value] = true
		table.insert(list, value)
	end
end

local function repo_tool_path(env_var, name)
	local override = os.getenv(env_var)
	if override and override ~= "" and file_exists(override) then
		return override
	end

	local home = os.getenv("HOME") or ""
	local canonical = home .. "/src/laptop/bin/" .. name
	if file_exists(canonical) then
		return canonical
	end

	local config = os.getenv("REX_CONFIG")
	if not config or config == "" then
		local xdg = os.getenv("XDG_CONFIG_HOME")
		if xdg and xdg ~= "" then
			config = xdg .. "/rex/init.lua"
		else
			config = home .. "/.config/rex/init.lua"
		end
	end

	local resolved = rex.exec({ "readlink", config })
	if resolved and resolved.ok and resolved.stdout ~= "" then
		local target = resolved.stdout:gsub("%s+$", "")
		local term_dir = dir_name(target)
		local repo_dir = term_dir and dir_name(term_dir)
		if repo_dir then
			local sibling = repo_dir .. "/bin/" .. name
			if file_exists(sibling) then
				return sibling
			end
		end
	end

	return name
end

local function resolve_footer_dir(token, home)
	if not token or token == "" then
		return nil
	end
	if token:sub(1, 2) == "~/" and home ~= "" then
		local full = home .. token:sub(2)
		if dir_exists(full) then
			return full
		end
	elseif token:sub(1, 1) == "/" then
		if dir_exists(token) then
			return token
		end
	end
	-- Warp CLI shortens long paths in its footer as ~/…/<leaf> or ~/.../<leaf>.
	local leaf = token:match("…/([^/%s]+)$") or token:match("%.%.%./([^/%s]+)$")
	if leaf and home ~= "" then
		local res = rex.exec({
			"/bin/sh",
			"-c",
			'for d in "$1"/work/*/"$2" "$1"/src/"$2"; do [ -d "$d" ] && printf "%s\\n" "$d" && break; done',
			"_",
			home,
			leaf,
		})
		if res and res.ok and res.stdout ~= "" then
			return (res.stdout:gsub("%s+$", ""))
		end
	end
	return nil
end

local function footer_cwds(block_id, home)
	local cwds = {}
	local seen = {}
	local ok, screen = pcall(rex.block.call, "com.superlogical.terminal", "format", {
		block_id = block_id,
		format = "text",
		unwrap = true,
		trim = true,
	})
	if not ok or type(screen) ~= "table" or type(screen.content) ~= "string" then
		return cwds
	end

	local lines = {}
	for line in (screen.content .. "\n"):gmatch("([^\n]*)\n") do
		table.insert(lines, line)
	end
	for i = #lines, math.max(1, #lines - 4), -1 do
		for token in lines[i]:gmatch("[^%s]+") do
			local dir = resolve_footer_dir(token, home)
			if dir then
				add_unique(cwds, seen, dir)
			end
		end
	end
	return cwds
end

local function is_trusted_dir(dir)
	local tool = repo_tool_path("GIT_TRUST_BIN", "git-trust")
	local res = rex.exec({ tool, "--check", dir })
	return res ~= nil and res.ok == true
end

local function git_repo_root(cwds)
	for _, cwd in ipairs(cwds) do
		if is_trusted_dir(cwd) then
			local res = rex.exec({ "/opt/homebrew/bin/git", "-C", cwd, "rev-parse", "--show-toplevel" })
			if not res then
				res = rex.exec({ "git", "-C", cwd, "rev-parse", "--show-toplevel" })
			end
			if res and res.ok and res.stdout ~= "" then
				return (res.stdout:gsub("%s+$", ""))
			end
		end
	end
	return nil
end

local function has_control_bytes(s)
	return s:find("[%z\001-\031\127]") ~= nil or s:find("\194[\128-\159]") ~= nil
end

local function strip_file_url(s)
	if s:sub(1, 7) ~= "file://" then
		return s
	end
	-- Strip file://hostname/path or file:///path to /path.
	local path = s:match("^file://[^/]*(/.*)$")
	if not path then
		return s
	end
	local decoded = path:gsub("%%(%x%x)", function(hex)
		return string.char(tonumber(hex, 16))
	end)
	if has_control_bytes(decoded) then
		return nil
	end
	return decoded
end

local function candidate_cwds(block_id)
	local cwds = {}
	local seen = {}

	local ok_proc, proc = pcall(rex.block.call, "com.superlogical.terminal", "process", {
		block_id = block_id,
	})
	if ok_proc and type(proc) == "table" then
		if proc.foreground and proc.foreground.cwd then
			add_unique(cwds, seen, proc.foreground.cwd)
		end
		if type(proc.ancestors) == "table" then
			for _, ancestor in ipairs(proc.ancestors) do
				if ancestor.cwd then
					add_unique(cwds, seen, ancestor.cwd)
				end
			end
		end
		if proc.child and proc.child.cwd then
			add_unique(cwds, seen, proc.child.cwd)
		end
	end

	local ok_pwd, pwd = pcall(rex.block.call, "com.superlogical.terminal", "pwd", {
		block_id = block_id,
	})
	if ok_pwd and type(pwd) == "table" and pwd.pwd then
		add_unique(cwds, seen, strip_file_url(pwd.pwd))
	end

	return cwds
end

local function comm_basename(comm)
	if type(comm) ~= "string" or comm == "" then
		return ""
	end
	local base = comm:match("([^/]+)$") or comm
	return (base:gsub("^%-", ""))
end

local function is_warp_process(fg)
	if type(fg) ~= "table" or type(fg.pid) ~= "number" or fg.pid <= 0 then
		return false
	end
	local name = fg.name or ""
	if name == "warp" or name:sub(1, 9) == "warp-tui-" then
		return true
	end
	local argv0 = comm_basename(fg.argv0)
	if argv0 == "warp" or argv0:sub(1, 9) == "warp-tui-" then
		return true
	end
	local invoked = comm_basename(fg.invoked_path)
	return invoked == "warp" or invoked:sub(1, 9) == "warp-tui-"
end

local function read_process_cwd(pid)
	local res = rex.exec({
		"/usr/bin/env",
		"-u",
		"LC_ALL",
		"LC_CTYPE=UTF-8",
		"/usr/sbin/lsof",
		"-a",
		"-d",
		"cwd",
		"-Fn",
		"-p",
		tostring(pid),
	})
	if not res or not res.ok or res.stdout == "" then
		return nil
	end
	local saw_cwd = false
	for line in res.stdout:gmatch("[^\r\n]+") do
		if line == "fcwd" then
			saw_cwd = true
		elseif saw_cwd and line:sub(1, 1) == "n" then
			local path = line:sub(2)
			if path:sub(1, 1) == "/" and not has_control_bytes(path) then
				return path
			end
			return nil
		end
	end
	return nil
end

local function local_hostnames()
	local hosts = { [""] = true, localhost = true }
	for _, args in ipairs({ { "/bin/hostname" }, { "/bin/hostname", "-s" } }) do
		local res = rex.exec(args)
		if res and res.ok and res.stdout ~= "" then
			local h = res.stdout:gsub("%s+$", ""):lower()
			if h ~= "" then
				hosts[h] = true
			end
		end
	end
	return hosts
end

local function local_file_url_path(s)
	if type(s) ~= "string" then
		return nil
	end
	if s:sub(1, 7) ~= "file://" then
		if s:sub(1, 1) == "/" and not has_control_bytes(s) then
			return s
		end
		return nil
	end
	local host, path = s:match("^file://([^/]*)(/.*)$")
	if not path then
		return nil
	end
	local hosts = local_hostnames()
	if not hosts[host:lower()] then
		return nil
	end
	local decoded = path:gsub("%%(%x%x)", function(hex)
		return string.char(tonumber(hex, 16))
	end)
	if has_control_bytes(decoded) then
		return nil
	end
	return decoded
end

local function is_remote_process(fg)
	if type(fg) ~= "table" then
		return false
	end
	return remote_names[comm_basename(fg.name)] == true
		or remote_names[comm_basename(fg.argv0)] == true
		or remote_names[comm_basename(fg.invoked_path)] == true
end

local function warp_inner_cwd(warp_pid)
	local ps = rex.exec({ "/bin/ps", "-eo", "pid=,ppid=,tty=,comm=" })
	if not ps or not ps.ok or ps.stdout == "" then
		return nil
	end

	local procs = {}
	local children = {}
	for line in ps.stdout:gmatch("[^\r\n]+") do
		local pid_s, ppid_s, tty, comm = line:match("^%s*(%d+)%s+(%d+)%s+(%S+)%s+(.-)%s*$")
		if pid_s then
			local pid = tonumber(pid_s)
			local ppid = tonumber(ppid_s)
			procs[pid] = { pid = pid, ppid = ppid, tty = tty, comm = comm }
			if not children[ppid] then
				children[ppid] = {}
			end
			table.insert(children[ppid], pid)
		end
	end

	local warp_proc = procs[warp_pid]
	if not warp_proc or warp_proc.tty == "" or warp_proc.tty == "?" or warp_proc.tty == "??" then
		return nil
	end

	-- Walk descendants of Warp CLI and find the top-level shell on Warp's
	-- own PTY (a terminal distinct from Rex's outer TTY).
	local queue = { warp_pid }
	local head = 1
	local shells = {}
	local remote_ttys = {}
	while head <= #queue do
		local cur = queue[head]
		head = head + 1
		for _, child_pid in ipairs(children[cur] or {}) do
			table.insert(queue, child_pid)
			local p = procs[child_pid]
			local tty = p and p.tty or ""
			if tty ~= "" and tty ~= "?" and tty ~= "??" and tty ~= warp_proc.tty then
				local base = comm_basename(p.comm)
				if remote_names[base] then
					remote_ttys[tty] = true
				end
				local parent = procs[p.ppid]
				if shell_names[base] and (not parent or parent.tty ~= tty) then
					table.insert(shells, p)
				end
			end
		end
	end

	if #shells ~= 1 then
		return nil
	end
	local shell = shells[1]
	if remote_ttys[shell.tty] then
		return nil
	end

	local cwd = read_process_cwd(shell.pid)
	if not cwd or not dir_exists(cwd) then
		return nil
	end
	return cwd
end

local function resolve_tab_cwd(block_id)
	local ok_proc, proc = pcall(rex.block.call, "com.superlogical.terminal", "process", {
		block_id = block_id,
	})
	local fg = ok_proc and type(proc) == "table" and proc.foreground or nil
	local fg_cwd = fg and type(fg.cwd) == "string" and dir_exists(fg.cwd) and fg.cwd or nil

	if is_warp_process(fg) then
		return warp_inner_cwd(math.floor(fg.pid)) or fg_cwd
	end

	if is_remote_process(fg) then
		return fg_cwd
	end

	local ok_pwd, pwd = pcall(rex.block.call, "com.superlogical.terminal", "pwd", {
		block_id = block_id,
	})
	if ok_pwd and type(pwd) == "table" and pwd.pwd then
		local owner_pid = type(pwd.owner) == "table" and pwd.owner.pid or nil
		local fg_pid = fg and fg.pid or nil
		if not owner_pid or not fg_pid or owner_pid == fg_pid then
			local path = local_file_url_path(pwd.pwd)
			if path and dir_exists(path) then
				return path
			end
		end
	end

	return fg_cwd
end

local function has_image_ext(path)
	local ext = path:match("%.([A-Za-z0-9]+)$")
	return ext ~= nil and image_exts[ext:lower()] == true
end

local function resolve_image(raw, cwds, home)
	local cleaned = raw:gsub("^[`\"'%(%[<]+", ""):gsub("[`\"'%)%]>,.;:]+$", "")
	cleaned = strip_file_url(cleaned)
	if not cleaned or has_control_bytes(cleaned) or not has_image_ext(cleaned) then
		return nil
	end

	if cleaned:sub(1, 2) == "~/" and home ~= "" then
		local expanded = home .. cleaned:sub(2)
		if is_regular_file(expanded) then
			return expanded
		end
		return nil
	end

	if cleaned:sub(1, 1) == "/" then
		if is_regular_file(cleaned) then
			return cleaned
		end
		return nil
	end

	for _, cwd in ipairs(cwds) do
		local full = cwd .. "/" .. cleaned
		if is_regular_file(full) then
			return full
		end
	end

	return nil
end

local function append_sibling_images(ordered, seen)
	local dir = ordered[1] and dir_name(ordered[1])
	if not dir then
		return
	end
	local res = rex.exec({ "/bin/ls", "-1t", dir })
	if not res or not res.ok or res.stdout == "" then
		return
	end
	for name in res.stdout:gmatch("[^\r\n]+") do
		if not has_control_bytes(name) and has_image_ext(name) then
			local full = dir .. "/" .. name
			if is_regular_file(full) then
				add_unique(ordered, seen, full)
			end
		end
	end
end

local function find_images(content, cwds, home)
	local matches = {}
	for token in content:gmatch("[^%s]+") do
		-- Markdown image links look like ![alt](path/to/img.png).
		local md = token:match("%(([^%)]+)%)$")
		local resolved = resolve_image(md or token, cwds, home)
		if resolved then
			table.insert(matches, resolved)
		end
	end

	-- Keep unique paths in newest-first order, then add nearby images
	-- from the same directory.
	local ordered = {}
	local seen = {}
	for i = #matches, 1, -1 do
		add_unique(ordered, seen, matches[i])
	end
	append_sibling_images(ordered, seen)
	return ordered
end

rex.action({
	name = "preview_images",
	title = "Preview Images from Pane",
	description = "Open a floating lightbox for images mentioned in the current pane.",
	keywords = "image screenshot png preview lightbox",
	run = function(ctx)
		local screen = rex.block.call("com.superlogical.terminal", "format", {
			block_id = ctx.block_id,
			format = "text",
			unwrap = true,
			trim = true,
		})
		if type(screen) ~= "table" or type(screen.content) ~= "string" then
			return
		end

		local home = os.getenv("HOME") or ""
		local cwds = candidate_cwds(ctx.block_id)
		local images = find_images(screen.content, cwds, home)
		if #images == 0 then
			return
		end

		local cmd = { repo_tool_path("REX_IMG_VIEW", "rex-img-view") }
		for _, path in ipairs(images) do
			table.insert(cmd, path)
		end

		local res, err = rex.session.new_layer({
			session_id = ctx.session_id,
			bounds = { 0.04, 0.04, 0.92, 0.92 },
			focus = true,
			layout = rex.layout.block({
				flavor = "com.superlogical.terminal.shell",
				label = "Images",
				options = {
					shell = "none",
					command = cmd,
				},
			}),
		})
		if not res then
			error(err)
		end
		return res
	end,
})

rex.action({
	name = "code_review",
	title = "Code Review Split",
	description = "Open a Neovim diff review split beside the current pane.",
	keywords = "git diff review nvim code",
	run = function(ctx)
		local home = os.getenv("HOME") or ""
		local cwds = {}
		local seen = {}
		local ok_proc, proc = pcall(rex.block.call, "com.superlogical.terminal", "process", {
			block_id = ctx.block_id,
		})
		local fg = ok_proc and type(proc) == "table" and proc.foreground or nil
		if is_warp_process(fg) then
			add_unique(cwds, seen, warp_inner_cwd(math.floor(fg.pid)))
			for _, cwd in ipairs(footer_cwds(ctx.block_id, home)) do
				add_unique(cwds, seen, cwd)
			end
		else
			add_unique(cwds, seen, ctx.block_id and resolve_tab_cwd(ctx.block_id) or nil)
		end
		for _, cwd in ipairs(candidate_cwds(ctx.block_id)) do
			add_unique(cwds, seen, cwd)
		end
		if not is_warp_process(fg) then
			for _, cwd in ipairs(footer_cwds(ctx.block_id, home)) do
				add_unique(cwds, seen, cwd)
			end
		end
		local repo = git_repo_root(cwds)
		if not repo then
			error("No trusted git repository found for this pane. Run 'git trust' first.")
		end

		local cmd = {
			repo_tool_path("REX_REVIEW_BIN", "rex-review"),
			repo,
			ctx.session_id or "",
			ctx.block_id or "",
		}

		local res, err = rex.session.new_split({
			session_id = ctx.session_id,
			anchor_id = ctx.block_id,
			direction = "horizontal",
			side = "after",
			ratio = 0.5,
			focus = true,
			layout = rex.layout.block({
				flavor = "com.superlogical.terminal.shell",
				label = "Review",
				options = {
					shell = "none",
					cwd = repo,
					command = cmd,
				},
			}),
		})
		if not res then
			error(err)
		end
		return res
	end,
})

rex.action({
	name = "new_tab",
	title = "New Tab",
	description = "Open a plain shell tab in the focused pane's working directory, including local Warp CLI panes.",
	keywords = "new tab window warp cwd",
	run = function(ctx)
		local cwd = ctx.block_id and resolve_tab_cwd(ctx.block_id) or nil
		local res, err = rex.session.new_window({
			session_id = ctx.session_id,
			focus = true,
			layout = rex.layout.block({
				flavor = "com.superlogical.terminal.shell",
				options = cwd and { cwd = cwd } or nil,
			}),
		})
		if not res then
			error(err)
		end
		if type(res.block_ids) == "table" and res.block_ids[1] then
			pcall(rex.session.focus_block, {
				session_id = ctx.session_id,
				block_id = res.block_ids[1],
			})
		end
		if res.window_id and ctx.client_id then
			-- Wait briefly so Rex.app processes window_created before
			-- running the queued session.select action.
			rex.exec({ "/bin/sleep", "0.1" })
			pcall(rex.client.queue, "session.select", {
				session_id = ctx.session_id,
				window_id = res.window_id,
			})
		end
		return res
	end,
})

rex.bind("cmd+t", "new_tab")
rex.bind("cmd+shift+i", "preview_images")
rex.bind("cmd+shift+g", "code_review")
