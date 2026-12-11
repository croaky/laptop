-- Rex configuration.
-- laptop.sh links ~/.config/rex/init.lua to this file.

local image_exts = {
	png = true,
	jpg = true,
	jpeg = true,
	gif = true,
	webp = true,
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
	-- Warp CLI shortens long paths in its footer as ~/…/<leaf>.
	local leaf = token:match("…/([^/%s]+)$")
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
	return s:find("[%z\001-\031\127-\159]") ~= nil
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
		local cwds = candidate_cwds(ctx.block_id)
		for _, cwd in ipairs(footer_cwds(ctx.block_id, home)) do
			table.insert(cwds, cwd)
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

rex.bind("cmd+shift+i", "preview_images")
rex.bind("cmd+shift+g", "code_review")
