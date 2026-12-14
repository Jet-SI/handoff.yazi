-- 1. Load external config (optional)
local home = os.getenv("HOME")
local tmp = (os.getenv("TMPDIR") or ""):gsub("/+$", "")
if tmp == "" then tmp = "/tmp" end
local config = {
	share_apps = { m = "Mail", n = "Notes" },
	-- macOS periodically removes old temporary files. Keep compiled helpers between uses.
	cache_dir = home and home ~= "" and (home .. "/Library/Caches/handoff.yazi")
		or (tmp .. "/handoff-swift-cache"),
	archive_dir = tmp .. "/handoff-archive",
	archive_cleanup_minutes = 1440,
	airdrop_timeout_seconds = 300,
}
local ok, custom_config = pcall(require, "handoff.config")
if ok and type(custom_config) == "table" then
	-- Yazi exposes module fields through __index, not pairs(module).
	for k in pairs(config) do
		if custom_config[k] ~= nil then config[k] = custom_config[k] end
	end
end

local TITLE = "Handoff"
local AIRDROP_LABEL = "AirDrop"

-- init.lua lives outside the plugin, so user settings survive ya pkg upgrade.
local get_options = ya.sync(function(state) return state.options end)

local function shell_escape(value)
	-- Escape single quotes for shell: replace ' with '"'"'
	return "'" .. tostring(value):gsub("'", "'\"'\"'") .. "'"
end

local function command_succeeded(ok, _, code)
	if type(ok) == "number" then return ok == 0 end
	if code ~= nil then return ok == true and code == 0 end
	return ok == true
end

local function run_command(cmd)
	local ok_run, why, code = os.execute(cmd)
	return command_succeeded(ok_run, why, code)
end

local function run_command_capture(cmd)
	local handle = io.popen(cmd .. " 2>&1")
	if not handle then return false, "Failed to start command", nil end
	local output = handle:read("*a") or ""
	local ok_close, why, code = handle:close()
	return command_succeeded(ok_close, why, code), output, code
end

local function notify(level, content, title, timeout)
	ya.notify({
		title = title or TITLE,
		content = content,
		level = level,
		timeout = timeout or 3,
	})
end

local function notify_error(content, title, timeout)
	notify("error", content, title, timeout)
end

local function notify_warn(content, title, timeout)
	notify("warn", content, title, timeout)
end

local function run_command_or_notify(cmd, failure_content, title)
	if run_command(cmd) then return true end
	notify_error(failure_content, title)
	return false
end

local function trim_output(output, max_len)
	output = tostring(output or ""):gsub("%s+$", "")
	if output == "" then return output end
	max_len = max_len or 240
	if #output <= max_len then return output end
	return output:sub(1, max_len - 1) .. "…"
end

local function assets_dir()
	local root = os.getenv("YAZI_CONFIG_HOME")
	if not root or root == "" then
		local xdg = os.getenv("XDG_CONFIG_HOME")
		root = (xdg and xdg ~= "" and xdg or (home or "") .. "/.config") .. "/yazi"
	end
	return root .. "/plugins/handoff.yazi/assets"
end

local function run_swift_script(name, args)
	local assets = assets_dir()
	local helper = "/bin/bash " .. shell_escape(assets .. "/swift-helper.sh")
		.. " " .. shell_escape(config.cache_dir) .. " " .. name
	local ready, path = run_command_capture("(" .. helper .. " --cached 2>/dev/null)")
	if not ready then
		notify("info", "First use · Preparing " .. (name == "airdrop" and "AirDrop" or "clipboard")
			.. "… This may take a few seconds.", TITLE, 5)
		ready, path = run_command_capture("(" .. helper .. " 2>/dev/null)")
	end

	local cmd
	if ready then
		cmd = shell_escape(path:gsub("\n$", ""))
	else
		-- Still allow the Swift interpreter if the cache isn't writable.
		cmd = "swift " .. shell_escape(assets .. "/" .. name .. ".swift")
	end
	if name == "airdrop" then
		cmd = "HANDOFF_AIRDROP_TIMEOUT=" .. shell_escape(config.airdrop_timeout_seconds) .. " " .. cmd
	end
	for _, arg in ipairs(args) do cmd = cmd .. " " .. shell_escape(arg) end
	local success, output = run_command_capture(cmd)
	if not success and output ~= "" then
		notify_error("Swift execution failed:\n" .. trim_output(output, 200), TITLE, 5)
	end
	return success
end

-- 2. Data helpers (CWD & selected items)
-- Open the hovered directory, or the current directory when hovering a file.
local get_open_target = ya.sync(function()
	local h = cx.active.current.hovered
	if h and h.cha.is_dir then return tostring(h.url) end
	return tostring(cx.active.current.cwd)
end)
local get_selected_urls = ya.sync(function()
	local urls = {}
	-- Current Yazi returns File objects. Older versions supplied URLs directly.
	for _, file in pairs(cx.active.selected) do
		table.insert(urls, tostring(file.url or file))
	end
	if #urls == 0 then
		local h = cx.active.current.hovered
		if h then table.insert(urls, tostring(h.url)) end
	end
	return urls
end)

-- 3. Shared file helpers
local function is_directory(path)
	return run_command("test -d " .. shell_escape(path))
end

local function any_directory(urls)
	for _, u in ipairs(urls) do
		if is_directory(u) then return true end
	end
	return false
end

local function get_selected_urls_or_notify()
	local urls = get_selected_urls()
	if #urls == 0 then
		notify_warn("Select one or more items first.")
		return nil
	end
	return urls
end

-- 4. Swift clipboard helpers
local function copy_file_objects(urls, failure_context)
	if run_swift_script("clipboard", urls) then return true end
	notify_error(failure_context or "Couldn't copy the selected items to the clipboard.")
	return false
end

local function open_airdrop_finder(urls)
	for _, u in ipairs(urls) do
		if not run_command("open -a " .. shell_escape(AIRDROP_LABEL) .. " " .. shell_escape(u)) then
			return false
		end
	end
	return true
end

local function share_via_airdrop(urls)
	if run_swift_script("airdrop", urls) then
		return true
	end

	if not open_airdrop_finder(urls) then
		notify_error("Couldn't share the selected items via AirDrop.")
		return false
	end

	notify_warn("Native AirDrop wasn't available. Opened Finder AirDrop instead.", TITLE, 4)
	return true
end

local function ensure_zip_temp_dir()
	if run_command("mkdir -p " .. shell_escape(config.archive_dir)) then return true end
	notify_error("Couldn't create the temporary archive folder.", TITLE, 6)
	return false
end

local function cleanup_old_zip_artifacts()
	-- Only clean our own temporary subdirectories, even with a custom archive_dir.
	run_command(
		"find " .. shell_escape(config.archive_dir)
			.. " -maxdepth 2 -depth \\( -type f -path '*/handoff.????????/*.zip'"
			.. string.format(" -mmin +%d", config.archive_cleanup_minutes)
			.. " -o -type d -name 'handoff.????????' -empty -mmin +1 \\)"
			.. " -delete > /dev/null 2>&1 &"
	)
end

local function build_zip_name(urls, dir)
	local base_name = "Archive"
	if #urls == 1 then
		base_name = (urls[1]:match("([^/]+)/*$") or "Archive"):gsub("%s+", "_")
	end
	return string.format("%s/%s_%s.zip", dir, base_name, os.date("%m%d_%H%M"))
end

-- Paths are absolute local Yazi URLs. Only strip whole path components.
local function common_parent(urls)
	local parent = urls[1]:match("^(.*/)") or ""
	for _, url in ipairs(urls) do
		while url:sub(1, #parent) ~= parent do
			parent = parent:sub(1, -2):match("^(.*/)") or ""
		end
	end
	return parent
end

local function notify_zip_failure(output, code)
	local detail = trim_output(output)
	if detail ~= "" then
		notify_error("Couldn't create the archive:\n" .. detail, TITLE, 6)
	else
		notify_error("Couldn't create the archive (exit code: " .. tostring(code or "?") .. ").", TITLE, 6)
	end
	return false
end

local function create_zip_file(urls)
	if #urls == 0 then return false end
	if not ensure_zip_temp_dir() then return false end
	cleanup_old_zip_artifacts()

	notify("info", "Creating archive...", TITLE, 1)

	-- Reserve a fresh directory even when two archives have the same display name.
	local ok, dir, code = run_command_capture("mktemp -d " .. shell_escape(config.archive_dir .. "/handoff.XXXXXXXX"))
	if not ok then return notify_zip_failure(dir, code) end
	dir = dir:gsub("\n$", "")
	local zip_name = build_zip_name(urls, dir)

	local parent = common_parent(urls)
	local names = {}
	for _, u in ipairs(urls) do
		table.insert(names, shell_escape(u:sub(#parent + 1)))
	end
	-- NUL-delimited names also handle newlines and literal @archive and -C names.
	local ok_zip, zip_output, zip_code = run_command_capture(
		"cd " .. shell_escape(parent ~= "" and parent or ".")
			.. " && printf '%s\\0' " .. table.concat(names, " ")
			.. " | COPYFILE_DISABLE=1 LC_ALL=en_US.UTF-8 bsdtar -c --format zip"
			.. " --no-mac-metadata --options zip:hdrcharset=UTF-8 --null -T - -f " .. shell_escape(zip_name)
	)

	if not ok_zip then
		os.remove(zip_name)
		os.remove(dir)
		notify_zip_failure(zip_output, zip_code)
		return nil
	end

	return zip_name
end

local function get_share_urls(urls, app_name)
	if app_name == AIRDROP_LABEL then
		return urls
	end

	if any_directory(urls) then
		local zip_name = create_zip_file(urls)
		if not zip_name then return nil end
		return { zip_name }
	end

	return urls
end

-- 5. Zip helpers
local function item_count(urls)
	return #urls == 1 and "1 item" or (#urls .. " items")
end

local function file_size(path)
	local file = io.open(path, "rb")
	if not file then return "" end
	local bytes = file:seek("end")
	file:close()
	if not bytes then return "" end
	if bytes < 1024 then return " · " .. bytes .. " B" end
	for _, unit in ipairs({ "KB", "MB", "GB", "TB" }) do
		bytes = bytes / 1024
		if bytes < 1024 or unit == "TB" then return string.format(" · %.1f %s", bytes, unit) end
	end
end

local function perform_zip_action(urls)
	local zip_name = create_zip_file(urls)
	if not zip_name then
		return false
	end

	if not copy_file_objects({ zip_name }, "The archive was created, but couldn't be copied to the clipboard.") then
		return false
	end
	notify("info", "ZIP copied · " .. item_count(urls) .. file_size(zip_name))
	return true
end

local function perform_extract_action(urls)
	if #urls ~= 1 then
		notify_warn("Select exactly one archive to extract.", TITLE)
		return false
	end

	local archive = urls[1]
	if not archive:lower():match("%.zip$") then
		notify_warn("Only .zip files are supported for extraction.", TITLE)
		return false
	end

	local dest = archive:match("^(.*)/[^/]+$") or "."
	notify("info", "Extracting archive...", TITLE, 1)

	local extract_cmd = "unzip -nq " .. shell_escape(archive) .. " -d " .. shell_escape(dest)
	local ok_extract, output, code = run_command_capture(extract_cmd)

	if not ok_extract then
		local detail = trim_output(output, 200)
		if detail ~= "" then
			notify_error("Couldn't extract the archive:\n" .. detail, TITLE, 5)
		else
			notify_error("Couldn't extract the archive (exit code: " .. tostring(code or "?") .. ").", TITLE, 5)
		end
		return false
	end

	notify("info", "Extraction complete. Existing files were kept.", TITLE, 2)
	return true
end

-- Opening a subprocess before ya.which can swallow a fast third keystroke.
-- Probe standard bundle locations directly. The picker covers other locations.
local function installed_label(name)
	local bundle = name:gsub("%.app/?$", "")
	local roots = { "/Applications/", "/System/Applications/", "/Applications/Setapp/" }
	if home then table.insert(roots, home .. "/Applications/") end
	if bundle:sub(1, 1) == "/" then roots = { "" } end
	for _, root in ipairs(roots) do
		local info = io.open(root .. bundle .. ".app/Contents/Info.plist", "rb")
		if info then
			info:close()
			return bundle:match("[^/]+$")
		end
	end
end

local function available_apps(apps)
	local candidates = {}
	for key, name in pairs(apps) do
		local label = installed_label(name)
		if label then table.insert(candidates, { on = key, desc = label }) end
	end
	table.sort(candidates, function(a, b) return a.on < b.on end)
	return candidates
end

local function share_menu(urls)
	local apps = {}
	for k, v in pairs(config.share_apps) do
		if k ~= "a" then apps[k] = v end
	end
	local candidates = available_apps(apps)
	for _, app in ipairs(candidates) do app.desc = app.desc .. " · ⌘V" end
	table.insert(candidates, 1, { on = "a", desc = AIRDROP_LABEL })
	if not apps.o then table.insert(candidates, { on = "o", desc = "More apps…" }) end
	local index = ya.which { cands = candidates }
	if not index then return end
	local selected = candidates[index]
	if selected.on == "a" then return share_via_airdrop(urls) end

	local app = apps[selected.on]
	if not app then
		local success, output = run_command_capture(
			[[osascript -e 'POSIX path of (choose application with prompt "Paste files into" as alias)']]
		)
		if not success then
			if not output:find("-128", 1, true) then notify_error("Couldn't open the app picker.") end
			return
		end
		app = output:gsub("/?%s+$", "")
		if app == "" then return end
	end
	local label = (app:match("[^/]+$") or app):gsub("%.app$", "")
	local share_urls = get_share_urls(urls, app)
	if not share_urls then return end
	if not copy_file_objects(share_urls, "Couldn't prepare the selected items for sharing.") then return end
	if run_command_or_notify("open -a " .. shell_escape(app), "Copied, but couldn't open " .. label .. ".") then
		notify("info", "Copied · Press ⌘V in " .. label)
	end
end

-- Keep existing bindings usable alongside "open_app" for arbitrary macOS apps.
local editors = {
	open_vscode = "Visual Studio Code",
	open_cursor = "Cursor",
	open_winc = "winc",
}

local function open_menu()
	local actions = { c = "open_cursor", v = "open_vscode", w = "open_winc", f = "open_finder" }
	local candidates = available_apps({ c = editors.open_cursor, v = editors.open_vscode, w = editors.open_winc })
	for _, app in ipairs(candidates) do
		if app.on == "v" then app.desc = "VS Code" end
		if app.on == "w" then app.desc = "Winc" end
	end
	table.insert(candidates, 1, { on = "f", desc = "Finder" })
	table.insert(candidates, { on = "o", desc = "Other app…" })
	local index = ya.which { cands = candidates }
	if not index then return end
	local key = candidates[index].on
	if key == "o" then
		ya.emit("shell", { "/bin/zsh -f " .. shell_escape(assets_dir() .. "/open_with.zsh") .. " %s", block = true })
		return
	end
	return actions[key]
end

return {
	setup = function(self, opts)
		self.options = opts
	end,

	entry = function(self, job)
		for k, v in pairs(get_options() or {}) do config[k] = v end
		local action = job.args[1]
		if action == "open_menu" then
			action = open_menu()
			if not action then return end
		end
		if action == "open_finder" then
			run_command_or_notify("open " .. shell_escape(get_open_target()), "Couldn't open the folder in Finder.")
			return
		elseif action == "open_app" or editors[action] then
			local app = editors[action] or job.args[2]
			if not app or app == "" then return notify_warn("Specify an app name after open_app.") end
			run_command_or_notify(
				"open -a " .. shell_escape(app) .. " " .. shell_escape(get_open_target()),
				"Couldn't open " .. app .. "."
			)
			return
		end

		local urls = get_selected_urls_or_notify()
		if not urls then return end

		if action == "smart_zip" then
			perform_zip_action(urls)
		elseif action == "extract_here" then
			perform_extract_action(urls)
		elseif action == "share_menu" then
			share_menu(urls)
		elseif action == "copy_file" then
			if copy_file_objects(urls, "Couldn't copy the selected items.") then
				notify("info", "Copied " .. item_count(urls) .. " to clipboard")
			end
		end
	end,
}
