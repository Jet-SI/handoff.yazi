English | [简体中文](./README.zh-CN.md)

# handoff.yazi

Copy files from [Yazi](https://yazi-rs.github.io/) into Finder, share them through AirDrop, or upload them over SSH. Handoff works with local files on macOS.

Select files with Space, press `\c`, then paste in Finder with ⌘V. With no selection, Handoff uses the item under the cursor.

## Install

Start with macOS and a recent matching pair of `yazi` and `ya`. The shortcuts were tested with Yazi 26.9.1.

```sh
ya pkg add Jet-SI/handoff
cfg="${YAZI_CONFIG_HOME:-${XDG_CONFIG_HOME:-$HOME/.config}/yazi}"
bash "$cfg/plugins/handoff.yazi/assets/setup.sh"
```

The installer checks dependencies and asks before adding shortcuts. Restart Yazi and press `\` to see them. You can also copy individual entries from [the keymap](./assets/keymap.toml) into your Yazi `keymap.toml`.

- A new keymap needs no Python. For an existing keymap, Python 3.11+ lets setup check for duplicate actions and conflicting keys before appending missing entries. If Python is unavailable or your keymap uses an inline `prepend_keymap` array, setup leaves the file untouched and prints the template path for manual editing.
- **Copy, Archive and Share** use Swift and AppKit. Install Apple's Command Line Tools with `xcode-select --install` if needed. The first use of each Swift helper can take a few seconds.
- **Open With and Remote Sync** use `fzf` and Zsh. Install the picker with `brew install fzf`. Remote Sync also needs SSH and rsync on the Mac and rsync on the destination.

<details>
<summary>Install from Git instead</summary>

```sh
cfg="${YAZI_CONFIG_HOME:-${XDG_CONFIG_HOME:-$HOME/.config}/yazi}"
git clone https://github.com/Jet-SI/handoff.yazi.git "$cfg/plugins/handoff.yazi"
bash "$cfg/plugins/handoff.yazi/assets/setup.sh"
```

Choose one installation method per profile. Update package installations with `ya pkg upgrade`, or use `git pull --ff-only` in a Git checkout. If an old shortcut points to a missing root-level script, replace its `run` line with the one in [assets/keymap.toml](./assets/keymap.toml). Keep your preferred keys.

</details>

## Shortcuts

| Keys | Action |
| --- | --- |
| `\c` | Copy native file objects to the clipboard |
| `\z` | Create a fresh ZIP and copy it |
| `\x` | Extract one ZIP beside the archive, keeping existing files |
| `\s` | Choose AirDrop or an app to paste into |
| `\r` | Pick an SSH host and destination, then upload |
| `\of` | Open a folder in Finder |
| `\ov` | Open a folder in Visual Studio Code |
| `\oc` | Open a folder in Cursor |
| `\oo` | Search installed apps and open the selected files |

**Archive** stores paths relative to the closest shared parent. Selecting `reports/a.csv` and `reports/b.csv` puts `a.csv` and `b.csv` at the root of the ZIP. Separate subfolders keep their names. Each archive gets its own temporary directory. The next archive operation cleans up old ZIPs after 24 hours by default.

**Share** sends the original selection to AirDrop. For other apps, Handoff copies the files and opens the app. Choose a conversation or document and press ⌘V. A selection containing a folder is zipped first.

**Folder shortcuts** target the directory under the cursor, or the current directory when hovering a file or an empty view. Open With uses the selection and puts the last used app first.

## Customize

Keep personal settings in Yazi's `init.lua` so package upgrades preserve them. All settings are optional. Setting `share_apps` replaces the bundled app list. The key `a` is reserved for AirDrop.

```lua
require("handoff"):setup {
    share_apps = { m = "Mail", s = "Slack", w = "WeChat" },
    archive_cleanup_minutes = 1440,
    airdrop_timeout_seconds = 300,
}
```

You can set `archive_dir` and `cache_dir` to dedicated absolute paths. By default archives use the system temporary directory. Swift helpers and their Clang modules use `~/Library/Caches/handoff.yazi` with a temporary fallback when `HOME` is missing. Existing [config.lua](./config.lua) settings still work. Options in `init.lua` take priority.

To bind another installed editor, add an entry to `keymap.toml`. Replace `Zed` with the app name. Quote names containing spaces inside the command.

```toml
[[mgr.prepend_keymap]]
on   = [ "\\", "o", "z" ]
run  = "plugin handoff -- open_app 'Zed'"
desc = "Open in Zed"

# Optional shortcut for Winc
[[mgr.prepend_keymap]]
on   = [ "\\", "o", "w" ]
run  = "plugin handoff -- open_winc"
desc = "Open in Winc"
```

## Remote Sync

1. Add a concrete alias to `~/.ssh/config`. Check that `ssh -o BatchMode=yes my-host true` succeeds. The picker requires non-interactive SSH authentication.
2. Press `\r`, choose a host, and browse with Enter. Use `../` to go up. Escape cancels.
3. Check the displayed host and path before choosing **[Use this directory]**. This starts an rsync upload. Matching files at the destination may be updated.

The picker lists aliases from `Host` lines and follows nested `Include` files up to eight levels, including globs. It skips wildcard aliases, negations and comments. It does not evaluate conditional SSH rules. Destination names containing tabs or newlines are unsupported.

Handoff remembers the last successful destination. Otherwise it tries a remote folder named after the current local folder, then the remote home directory. After upload it copies the remote item path for a single source or the destination directory for multiple sources.

Set environment variables in your shell before starting Yazi. Older `SMART_ACTION_*` variables are still accepted.

| Variable | Purpose |
| --- | --- |
| `HANDOFF_SSH_CONFIG_PATH` | SSH config used by the picker, SSH and rsync |
| `HANDOFF_HOME` | Home directory for finding the SSH config and local state |
| `HANDOFF_STATE_ROOT` | Parent of `yazi/handoff/` for saved destinations and apps |
| `HANDOFF_REMOTE_SYNC_DEBUG` | Set to `1` to log host and path information |
| `HANDOFF_REMOTE_SYNC_DEBUG_LOG` | Log path, defaulting to `handoff-remote-sync-debug.log` in the system temporary directory |

## Contributing

Run `python3 -B -m unittest discover -s tests -v` on macOS with Python 3.11+, Lua, Git and Yazi. Tests use temporary profiles and a local SSH substitute. See the [release checklist](./RELEASE_CHECKLIST.md) for manual verification.

[MIT license](./LICENSE)
