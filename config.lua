-- Bundled defaults. Put personal overrides in Yazi's init.lua:
-- require("handoff"):setup { share_apps = { m = "Mail", s = "Slack" } }
-- The "a" key is reserved for AirDrop.

return {
	share_apps = {
		w = "WeChat",
		f = "Feishu",
		d = "DingTalk",
		t = "Telegram",
		i = "Messages",
		m = "Mail",
		s = "Slack",
		n = "Notes",
		e = "Evernote",
	},

	-- Optional settings for :setup(). Use dedicated absolute directories.
	-- cache_dir = "/path/to/swift-cache",
	-- archive_dir = "/path/to/temporary-archives",
	-- archive_cleanup_minutes = 1440,  -- 24 hours
	-- airdrop_timeout_seconds = 300,   -- 5 minutes
}
