English | [简体中文](./README.zh-CN.md)

# handoff.yazi

![macOS](https://img.shields.io/badge/macOS-151b23?logo=apple&logoColor=white)
[![Test on macOS](https://github.com/Jet-SI/handoff.yazi/actions/workflows/test.yml/badge.svg?branch=main)](https://github.com/Jet-SI/handoff.yazi/actions/workflows/test.yml)
[![Release](https://img.shields.io/github/v/release/Jet-SI/handoff.yazi)](https://github.com/Jet-SI/handoff.yazi/releases/latest)
[![License](https://img.shields.io/badge/license-MIT-298477)](./LICENSE)

Copy files from [Yazi](https://yazi-rs.github.io/) into Finder, share them through AirDrop, or upload them over SSH. Handoff works with local files on macOS.

Select files with Space, press `\c`, then paste in Finder with ⌘V. With no selection, Handoff uses the item under the cursor.

![Select two files in Yazi, copy with \c and paste in Finder with ⌘V](./docs/copy.gif)

<details>
<summary>Watch ZIP and SSH demos</summary>

**Paste a ZIP into a chat draft**

![ZIP and copy multiple files](./docs/zip.gif)

**Pick a host and folder, upload and copy the remote path**

![Choose a host, filter directories and upload over SSH](./docs/ssh.gif)

</details>

The demos replay Yazi terminal output. Finder and chat views illustrate the paste step. The SSH example uses a simulated host and local rsync.

## Install

Start with macOS and a recent matching pair of `yazi` and `ya`. The shortcuts were tested with Yazi 26.9.1.

```sh
ya pkg add Jet-SI/handoff
cfg="${YAZI_CONFIG_HOME:-${XDG_CONFIG_HOME:-$HOME/.config}/yazi}"
bash "$cfg/plugins/handoff.yazi/assets/setup.sh"
```

The installer checks dependencies and asks before adding shortcuts. Restart Yazi and press `\` to see them. You can also copy individual entries from [the keymap](./assets/keymap.toml) into your Yazi `keymap.toml`.

- A new keymap needs no Python. For an existing keymap, Python 3.11+ lets setup check for duplicate actions and conflicting keys before appending missing entries. If Python is unavailable or your keymap uses an inline `prepend_keymap` array, setup leaves the file untouched and prints the template path for manual editing.
- **Copy, Archive and Share** use Swift and AppKit. Install Apple's Command Line Tools with `xcode-select --install` if needed. Setup offers to precompile the clipboard and AirDrop helpers. If you skip this, Handoff shows a notice while each helper builds on first use. This can take a few seconds.
- **Open With and Remote Sync** use `fzf` and Zsh. Install the picker with `brew install fzf`. Remote Sync also needs SSH and rsync on the Mac and rsync on the destination.

<details>
<summary>Install from Git instead</summary>

```sh
cfg="${YAZI_CONFIG_HOME:-${XDG_CONFIG_HOME:-$HOME/.config}/yazi}"
git clone https://github.com/Jet-SI/handoff.yazi.git "$cfg/plugins/handoff.yazi"
bash "$cfg/plugins/handoff.yazi/assets/setup.sh"
```

Choose one installation method per profile. If an old shortcut points to a missing root-level script, replace its `run` line with the one in [assets/keymap.toml](./assets/keymap.toml). Keep your preferred keys.

</details>

### Upgrading

Run `ya pkg upgrade` or, inside a Git checkout, `git pull --ff-only`. Your existing shortcuts keep working. To use the new submenu, replace your old `\of`, `\ov`, `\oc`, `\oo` and other `\o…` entries with the single `\o` binding from [the template](./assets/keymap.toml). Keep the old entries if you prefer direct shortcuts.

To compile without changing any bindings, append `--precompile` to the `setup.sh` command above. If you set a custom `cache_dir`, pass its absolute path after the flag.

## Shortcuts

![Press backslash to see all six actions](./docs/menu.png)

| Keys | Action |
| --- | --- |
| `\c` | Copy native file objects to the clipboard |
| `\z` | Create a fresh ZIP and copy it |
| `\x` | Extract one ZIP beside the archive, keeping existing files |
| `\s` | Choose AirDrop or an app to paste into |
| `\r` | Pick an SSH host and destination, then upload |
| `\o` | Open the submenu, then press `f` for Finder or `o` to search apps for the selection |
| `\ov`, `\oc`, `\ow` | Open a folder in VS Code, Cursor or Winc when installed |

**ZIP & copy** shows the number of selected items and the ZIP size after copying. Handoff uses macOS `bsdtar` to write UTF-8 filenames and omits Mac-specific metadata such as resource forks. Selecting `reports/a.csv` and `reports/b.csv` puts `a.csv` and `b.csv` at the root of the ZIP. Separate subfolders keep their names. Each ZIP gets its own temporary directory. The next archive operation cleans up expired ZIPs after 24 hours by default.

**Share** looks for configured apps in `/Applications`, `/Applications/Setapp`, `/System/Applications` and `~/Applications`. Press `a` to send the original selection to AirDrop. Choose an app marked ⌘V or press `o` for more apps to copy the files and open the app. Pick a conversation or document and press **⌘V**. Handoff never sends a message automatically. Selections containing folders are zipped first for these apps.

![Share menu showing installed apps](./docs/share.png)

**Open with** uses two steps. Press `\o` and choose a key from the menu. Finder (`\of`) and editors open the hovered directory, or the current directory when hovering a file or an empty view. Use `\oo` to search apps with `fzf` and open the selected items. The most recent app appears first.

## Customize

Keep personal settings in Yazi's `init.lua` so package upgrades preserve them. All settings are optional. Setting `share_apps` replaces the bundled app list. The key `a` is reserved for AirDrop. Assigning `o` to an app replaces the “More apps…” entry. For apps outside the standard folders, use an absolute `.app` path.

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
on   = [ "\\", "Z" ]
run  = "plugin handoff -- open_app 'Zed'"
desc = "Open in Zed"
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
