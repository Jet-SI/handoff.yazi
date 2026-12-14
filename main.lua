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
	-- Merge custom config with defaults
	for k, v in pairs(custom_config) do
		config[k] = v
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

local function swift_env()
	return "CLANG_MODULE_CACHE_PATH=" .. shell_escape(config.cache_dir .. "/clang-module-cache")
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

local function write_temp_file(prefix, suffix, content)
	local path = string.format("/tmp/%s-%d-%06d%s", prefix, os.time(), math.random(0, 999999), suffix or "")
	local file = io.open(path, "w")
	if not file then return nil end
	file:write(content)
	file:close()
	return path
end

local function file_exists(path)
	local file = io.open(path, "rb")
	if not file then return false end
	file:close()
	return true
end

local function hash_source(source)
	-- Try to use shasum for better hash quality
	local handle = io.popen("printf '%s' " .. shell_escape(source) .. " | shasum -a 256 2>/dev/null")
	if handle then
		local output = handle:read("*a")
		handle:close()
		local hash = output and output:match("^(%w+)")
		if hash and #hash >= 16 then
			return hash:sub(1, 16) .. "-" .. #source
		end
	end

	-- Fallback to djb2 hash
	local hash = 5381
	for i = 1, #source do
		hash = (hash * 33 + source:byte(i)) % 4294967296
	end
	return string.format("%08x-%d", hash, #source)
end

local function ensure_swift_binary(source)
	if not run_command("mkdir -p " .. shell_escape(config.cache_dir)) then
		return nil
	end

	local cache_key = hash_source(source)
	local script_path = config.cache_dir .. "/" .. cache_key .. ".swift"
	local binary_path = config.cache_dir .. "/" .. cache_key

	if file_exists(binary_path) then
		return binary_path
	end

	if not file_exists(script_path) then
		local script_file = io.open(script_path, "w")
		if not script_file then return nil end
		script_file:write(source)
		script_file:close()
	end

	notify("info", "Compiling Swift helper...", TITLE, 5)
	local compile_cmd = table.concat({
		swift_env(),
		"swiftc -O",
		shell_escape(script_path),
		"-o",
		shell_escape(binary_path),
		"> /dev/null 2>&1",
	}, " ")

	if run_command(compile_cmd) and file_exists(binary_path) then
		return binary_path
	end

	os.remove(binary_path)
	return nil
end

-- Drop compiled Swift binaries that haven't been used in a week.
-- Guarded by a stamp file so this runs at most once a day, regardless of
-- how many actions are invoked in between.
local function cleanup_old_swift_cache()
	local stamp = config.cache_dir .. "/.last-sweep"
	if file_exists(stamp) and run_command("find " .. shell_escape(stamp) .. " -mmin -1440 | grep -q . 2>/dev/null") then
		return
	end
	run_command(
		"mkdir -p " .. shell_escape(config.cache_dir)
			.. " && touch " .. shell_escape(stamp)
			.. " && find -E " .. shell_escape(config.cache_dir)
			.. " -maxdepth 1 -type f -regex '.*/([0-9a-f]{8}|[0-9a-f]{16})-[0-9]+([.]swift)?'"
			.. " -atime +7 -delete > /dev/null 2>&1 &"
	)
end

local function run_swift_script(source, args)
	cleanup_old_swift_cache()
	local executable_path = ensure_swift_binary(source)
	local script_path = nil
	local cmd = nil

	if executable_path then
		cmd = table.concat({
			swift_env(),
			shell_escape(executable_path),
		}, " ")
	else
		script_path = write_temp_file("handoff", ".swift", source)
		if not script_path then return false end
		cmd = table.concat({
			swift_env(),
			"swift",
			shell_escape(script_path),
		}, " ")
	end

	for _, arg in ipairs(args or {}) do
		cmd = cmd .. " " .. shell_escape(arg)
	end

	-- run_command_capture already redirects stderr into stdout
	local ok_exec, output = run_command_capture(cmd)
	if script_path then
		os.remove(script_path)
	end

	if not ok_exec and output and output ~= "" then
		local trimmed = trim_output(output, 200)
		if trimmed ~= "" then
			notify_error("Swift execution failed:\n" .. trimmed, TITLE, 5)
		end
	end

	return ok_exec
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
local function set_clipboard_files_swift(file_list)
	return run_swift_script([[
		import AppKit
		import Foundation
		let pb = NSPasteboard.general
		pb.clearContents()
		let fm = FileManager.default
		let urls = CommandLine.arguments.dropFirst().map { path -> NSURL in
			var isDir = ObjCBool(false)
			fm.fileExists(atPath: path, isDirectory: &isDir)
			return URL(fileURLWithPath: path, isDirectory: isDir.boolValue) as NSURL
		}
		let paths = Array(CommandLine.arguments.dropFirst())
		let fileNamesType = NSPasteboard.PasteboardType(rawValue: "NSFilenamesPboardType")

		var ok = pb.writeObjects(Array(urls))
		ok = pb.setPropertyList(paths, forType: fileNamesType) || ok

		if paths.count == 1, let first = urls.first as URL? {
			ok = pb.setString(first.absoluteString, forType: .fileURL) || ok
		}

		if !ok { exit(1) }
	]], file_list)
end

local function copy_file_objects(urls, failure_context)
	if set_clipboard_files_swift(urls) then return true end
	notify_error(failure_context or "Couldn't copy the selected items to the clipboard.")
	return false
end

local function share_via_airdrop_swift(file_list)
	local swift_source = string.format([[
		import AppKit
		import Foundation

		final class AirDropDelegate: NSObject, NSSharingServiceDelegate {
			private let app: NSApplication
			private var didFinish = false

			init(app: NSApplication) {
				self.app = app
			}

			private func finish() {
				guard !didFinish else { return }
				didFinish = true
				app.stop(nil)
			}

			func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
				finish()
			}

			func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: any Error) {
				finish()
			}
		}

		let urls = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }
		guard !urls.isEmpty else { exit(1) }

		let app = NSApplication.shared
		app.setActivationPolicy(.accessory)
		app.activate(ignoringOtherApps: true)

		let items: [Any] = urls
		var service = NSSharingService(named: .sendViaAirDrop)
		if service == nil {
			service = NSSharingService.sharingServices(forItems: items).first(where: { $0.title.localizedCaseInsensitiveContains("AirDrop") })
		}

		guard let service else { exit(2) }
		guard service.canPerform(withItems: items) else { exit(3) }

		let delegate = AirDropDelegate(app: app)
		service.delegate = delegate

		Timer.scheduledTimer(withTimeInterval: %d, repeats: false) { _ in
			app.stop(nil)
		}

		service.perform(withItems: items)
		app.run()
	]], config.airdrop_timeout_seconds)
	return run_swift_script(swift_source, file_list)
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
	if share_via_airdrop_swift(urls) then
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

	-- zip updates an existing archive in place. Reserve a fresh directory atomically.
	local ok, dir, code = run_command_capture("mktemp -d " .. shell_escape(config.archive_dir .. "/handoff.XXXXXXXX"))
	if not ok then return notify_zip_failure(dir, code) end
	dir = dir:gsub("\n$", "")
	local zip_name = build_zip_name(urls, dir)

	local ok_zip, zip_output, zip_code = false, "", nil
	if #urls == 1 and is_directory(urls[1]) then
		ok_zip, zip_output, zip_code = run_command_capture(
			"ditto -c -k --sequesterRsrc --keepParent "
				.. shell_escape(urls[1]) .. " " .. shell_escape(zip_name)
		)
	else
		local parent = common_parent(urls)
		local paths_table = {}
		for _, u in ipairs(urls) do
			table.insert(paths_table, shell_escape("./" .. u:sub(#parent + 1)))
		end
		ok_zip, zip_output, zip_code = run_command_capture(
			"cd " .. shell_escape(parent ~= "" and parent or ".")
				.. " && zip -qry -MM " .. shell_escape(zip_name) .. " -- " .. table.concat(paths_table, " ")
		)
	end

	if not ok_zip then
		os.remove(zip_name)
		os.remove(dir)
		notify_zip_failure(zip_output, zip_code)
		return nil
	end

	notify("info", "Archive created successfully", TITLE, 2)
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
local function perform_zip_action(urls)
	local zip_name = create_zip_file(urls)
	if not zip_name then
		return false
	end

	if not copy_file_objects({ zip_name }, "The archive was created, but couldn't be copied to the clipboard.") then
		return false
	end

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

-- Keep existing bindings usable alongside "open_app" for arbitrary macOS apps.
local editors = {
	open_vscode = "Visual Studio Code",
	open_cursor = "Cursor",
	open_winc = "winc",
}

return {
	setup = function(self, opts)
		self.options = opts
	end,

	entry = function(self, job)
		for k, v in pairs(get_options() or {}) do config[k] = v end
		local action = job.args[1]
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
			local cands = { { on = "a", desc = AIRDROP_LABEL } }
			for k, v in pairs(config.share_apps) do
				if k ~= "a" then table.insert(cands, { on = k, desc = v }) end
			end
			table.sort(cands, function(a, b) return a.on < b.on end)
			local idx = ya.which { cands = cands }
			if not idx then return end
			local sel = cands[idx]

			if sel.on == "a" then
				share_via_airdrop(urls)
			else
				local share_urls = get_share_urls(urls, sel.desc)
				if not share_urls then return end
				if not copy_file_objects(share_urls, "Couldn't prepare the selected items for sharing.") then return end
				run_command_or_notify(
					"open -a " .. shell_escape(sel.desc),
					"Couldn't open " .. sel.desc .. "."
				)
			end
		elseif action == "copy_file" then
			copy_file_objects(urls, "Couldn't copy the selected items.")
		end
	end,
}
