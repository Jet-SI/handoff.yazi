# Release checklist

## Automated checks

- [ ] Run `python3 -B -m unittest discover -s tests -v` on macOS with Python 3.11+, Lua, Git and Yazi installed.
- [ ] Verify the package test ran without skipping. It installs a local Git fixture through `ya pkg add` with network transports disabled.
- [ ] Run `shellcheck assets/*.sh` and `bash assets/setup.sh --precompile "$(mktemp -d)"` on macOS.
- [ ] Check that the macOS workflow is green and both READMEs match `assets/keymap.toml`.

## Manual checks in a disposable Yazi profile

- [ ] Install from a clean checkout and from the package manager. Run setup twice and keep any custom bindings.
- [ ] Select two files, hover a third, and try Copy, Archive, Open With and Remote Sync. Only the selected files should be passed along.
- [ ] Make two archives within a minute and inspect both. Extract beside an existing file and confirm it is unchanged.
- [ ] Verify Chinese and emoji names with both Python's `zipfile` and macOS extraction tools. Confirm the ZIP size and selection count in the notification.
- [ ] Check the default actions in a narrow terminal. Try `\o`, `\s` and the app picker. Cancel each and check that the clipboard is unchanged.
- [ ] Configure a share target in `init.lua`. Confirm the first Swift compilation, a cache hit, pasting into a compatible app, and AirDrop cancellation.
- [ ] Try a test SSH host with a space in the destination. Confirm the upload, copied path, saved destination and cancellation behavior.
- [ ] Navigate with the arrows and `hjkl`, preview with Space, go back and check cursor restoration. Confirm that Enter only browses and `u` followed by `y` uploads to the current path.
- [ ] Use two test hosts and verify independent history and favorites. Pin one disposable destination, test `\R`, remove that directory and verify there is no fallback.
- [ ] Review the file count and size for a folder. Download multiple files into an empty directory, then repeat with a local collision and verify it was preserved.
- [ ] Verify Finder, an installed editor and an optional `open_app` binding with the cursor on a directory and a file.
