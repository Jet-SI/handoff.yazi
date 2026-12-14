#!/bin/bash
# Run from either a Git checkout or the assets/ directory installed by ya.
set -eu

assets="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -d "$assets/assets" ]]; then assets="$assets/assets"; fi
template="$assets/keymap.toml"
config="${YAZI_CONFIG_HOME:-${XDG_CONFIG_HOME:-$HOME/.config}/yazi}"
keymap="$config/keymap.toml"

echo "Handoff for Yazi • macOS"
precompile() {
    local cache="${1:-${HOME:+$HOME/Library/Caches/handoff.yazi}}" name
    cache="${cache:-${TMPDIR:-/tmp}/handoff-swift-cache}"
    for name in clipboard airdrop; do
        echo "Preparing ${name}..."
        /bin/bash "$assets/swift-helper.sh" "$cache" "$name" >/dev/null
    done
    echo "Swift helpers ready."
}
if [[ "${1:-}" == --precompile ]]; then
    precompile "${2:-}"
    exit 0
fi

check() {
    local feature=$1 tool
    shift
    for tool in "$@"; do
        if ! command -v "$tool" >/dev/null 2>&1; then
            printf 'Missing %s for %s\n' "$tool" "$feature"
        fi
    done
}
check "Yazi" yazi
check "Copy, Archive and Share (Xcode Command Line Tools)" swift swiftc
check "Archive and Extract" bsdtar unzip
check "Remote Sync and Open With" zsh fzf
check "Remote Sync" ssh rsync pbcopy
printf '\nKeymap: %s\nTemplate: %s\n' "$keymap" "$template"
printf 'Add missing Handoff shortcuts? [y/N] '
if ! read -r reply || [[ ! "$reply" =~ ^[Yy]([Ee][Ss])?$ ]]; then
    echo "Keymap unchanged."
elif [[ ! -s "$keymap" ]]; then
    mkdir -p "$config"
    cat "$template" >> "$keymap"
elif command -v python3 >/dev/null && python3 -c 'import tomllib' 2>/dev/null; then
    # Parse existing TOML instead of guessing which keys are free. Only append.
    python3 - "$template" "$keymap" <<'PY'
from pathlib import Path
import sys
import tomllib

template, keymap = map(Path, sys.argv[1:])
original = keymap.read_text()
try:
    mgr = tomllib.loads(original).get("mgr", {})
except tomllib.TOMLDecodeError as error:
    sys.exit(f"Existing keymap left untouched. Fix its TOML first: {error}")
existing = [item for group in ("keymap", "prepend_keymap", "append_keymap")
            for item in mgr.get(group, [])]

def keys(item):
    on = item["on"]
    return on if isinstance(on, list) else [on]

def actions(item):
    run = item["run"]
    for command in run if isinstance(run, list) else [run]:
        for script in ("open_with.zsh", "remote_sync.zsh"):
            if "handoff.yazi/" in command and script in command:
                yield script + (" --quick" if " --quick " in command else "")
                break
        else:
            yield command

bound = {action for item in existing for action in actions(item)}
header = "[[mgr.prepend_keymap]]"
add = []
for block in template.read_text().split(header)[1:]:
    entry = header + block.rstrip() + "\n"
    item = tomllib.loads(entry)["mgr"]["prepend_keymap"][0]
    if bound.intersection(actions(item)):
        continue
    chord = keys(item)
    if any(chord[:len(k)] == k or k[:len(chord)] == chord for k in map(keys, existing)):
        print("Skipped occupied shortcut:", "".join(chord), item["desc"])
        continue
    add.append(entry)
if add:
    # Inline TOML arrays cannot be extended with [[mgr.prepend_keymap]].
    extra = "\n\n" + "\n".join(add)
    try:
        tomllib.loads(original + extra)
    except tomllib.TOMLDecodeError:
        sys.exit(f"Cannot append to this keymap format. No changes made. Merge entries from {template} manually.")
    with keymap.open("a") as f:
        f.write(extra)
print(f"Added {len(add)} shortcuts.")
PY
else
    echo "Existing keymap left untouched. Copy the desired entries from the template"
    echo "or use Python 3.11+ to check an existing keymap for conflicts."
fi
printf 'Precompile Swift helpers now to speed up first use? [y/N] '
if read -r reply && [[ "$reply" =~ ^[Yy]([Ee][Ss])?$ ]]; then
    precompile
fi
echo 'Restart Yazi, then press \ to see the available shortcuts.'
