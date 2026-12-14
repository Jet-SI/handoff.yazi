#!/bin/bash
# Print only the executable path on stdout. Both setup and Yazi use this cache.
set -euo pipefail
cache=$1
name=$2
case "$name" in clipboard|airdrop) ;; *) exit 2 ;; esac
src="$(cd "$(dirname "$0")" && pwd)/$name.swift"
hash=$(shasum -a 256 < "$src")
size=$(wc -c < "$src")
binary="$cache/${hash:0:16}-${size// /}"

if [[ ! -x "$binary" ]]; then
    [[ "${3:-}" != --cached ]] || exit 1
    mkdir -p "$cache"
    work=$(mktemp -d "$cache/.build.XXXXXXXX")
    trap 'rm -rf "$work"' EXIT
    export CLANG_MODULE_CACHE_PATH="$cache/clang-module-cache"
    swiftc -O "$src" -o "$work/$name" >&2
    mv -f "$work/$name" "$binary"
fi

# Sweep only Handoff helper files at most once a day, never the active binary.
stamp="$cache/.last-sweep"
if [[ ! -e "$stamp" || -n "$(find "$stamp" -mtime +0 -print)" ]]; then
    touch "$stamp" && find -E "$cache" -maxdepth 1 -type f ! -path "$binary" \
        -regex '.*/([0-9a-f]{8}|[0-9a-f]{16})-[0-9]+([.]swift)?' -atime +7 -delete || true
fi
printf '%s\n' "$binary"
