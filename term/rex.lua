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

local function dir_name(path)
	return path:match("^(.*)/[^/]+$")
end

local function viewer_path()
	local override = os.getenv("REX_IMG_VIEW")
	if override and override ~= "" and file_exists(override) then
		return override
	end

	local home = os.getenv("HOME") or ""
	local canonical = home .. "/src/laptop/bin/rex-img-view"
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
			local sibling = repo_dir .. "/bin/rex-img-view"
			if file_exists(sibling) then
				return sibling
			end
		end
	end

	return "rex-img-view"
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
	return (path:gsub("%%(%x%x)", function(hex)
		return string.char(tonumber(hex, 16))
	end))
end

local function add_unique(list, seen, value)
	if value and value ~= "" and not seen[value] then
		seen[value] = true
		table.insert(list, value)
	end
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
	if not has_image_ext(cleaned) then
		return nil
	end

	if cleaned:sub(1, 2) == "~/" and home ~= "" then
		local expanded = home .. cleaned:sub(2)
		if file_exists(expanded) then
			return expanded
		end
		return nil
	end

	if cleaned:sub(1, 1) == "/" then
		if file_exists(cleaned) then
			return cleaned
		end
		return nil
	end

	for _, cwd in ipairs(cwds) do
		local full = cwd .. "/" .. cleaned
		if file_exists(full) then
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
		if has_image_ext(name) then
			local full = dir .. "/" .. name
			if file_exists(full) then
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

		local cmd = { viewer_path() }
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

rex.bind("cmd+shift+i", "preview_images")
