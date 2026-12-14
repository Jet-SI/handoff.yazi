#!/bin/zsh

set -u
setopt extendedglob
export PATH="/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:${PATH:-}"

resolve_home_dir() {
	if [[ -n "${HANDOFF_HOME:-}" ]]; then
		print -r -- "${HANDOFF_HOME}"
		return
	fi

	if [[ -n "${SMART_ACTION_HOME:-}" ]]; then
		print -r -- "${SMART_ACTION_HOME}"
		return
	fi

	if [[ -n "${HOME:-}" ]]; then
		print -r -- "${HOME}"
		return
	fi

	local resolved_home=""
	resolved_home="$(cd ~ >/dev/null 2>&1 && pwd)" || true
	if [[ -n "$resolved_home" ]]; then
		print -r -- "$resolved_home"
		return
	fi

	print -r -- "$PWD"
}

resolve_temp_root() {
	local temp_root="${TMPDIR:-/tmp}"
	temp_root="${temp_root%/}"
	if [[ -z "$temp_root" ]]; then
		temp_root="/tmp"
	fi
	print -r -- "$temp_root"
}

HOME_DIR="$(resolve_home_dir)"
TEMP_ROOT="$(resolve_temp_root)"

HANDOFF_REMOTE_SYNC_DEBUG="${HANDOFF_REMOTE_SYNC_DEBUG:-${SMART_ACTION_REMOTE_SYNC_DEBUG:-0}}"
DEBUG_ENABLED=0
if [[ "$HANDOFF_REMOTE_SYNC_DEBUG" == "1" || "$HANDOFF_REMOTE_SYNC_DEBUG" == "true" ]]; then
	DEBUG_ENABLED=1
fi

DEBUG_LOG=/dev/null
if (( DEBUG_ENABLED )); then
	DEBUG_LOG="${HANDOFF_REMOTE_SYNC_DEBUG_LOG:-${SMART_ACTION_REMOTE_SYNC_DEBUG_LOG:-${TEMP_ROOT}/handoff-remote-sync-debug.log}}"
fi
STATE_ROOT="${HANDOFF_STATE_ROOT:-${SMART_ACTION_STATE_ROOT:-${XDG_STATE_HOME:-${HOME_DIR}/.local/state}}}"
STATE_DIR="${STATE_ROOT}/yazi/handoff"
STATE_FILE="${STATE_DIR}/remote_sync_last.tsv"
LEGACY_STATE_FILE="${STATE_ROOT}/yazi/smart-action/remote_sync_last.tsv"

debug_log() {
	(( DEBUG_ENABLED )) || return 0
	print -r -- "$*" >> "$DEBUG_LOG"
}

if (( DEBUG_ENABLED )); then
	: > "$DEBUG_LOG"
	debug_log "=== $(date '+%Y-%m-%d %H:%M:%S') ==="
	debug_log "argv_count=$#"
	debug_log "pwd=$PWD"
	debug_log "home=${HOME:-<empty>}"
	debug_log "home_dir=$HOME_DIR"
	debug_log "temp_root=$TEMP_ROOT"
	debug_log "path=$PATH"
fi

require_command() {
	local command_name="$1"
	if command -v "$command_name" >/dev/null 2>&1; then
		debug_log "command:$command_name=$(command -v "$command_name")"
		return 0
	fi

	print -r -- "Required command not found: ${command_name}"
	print -r -- "Current PATH: ${PATH}"
	print -r -- "Press any key to go back..."
	read -sk 1
	exit 127
}

FZF_BIN="$(command -v fzf 2>/dev/null || true)"
if [[ -z "$FZF_BIN" && -x /opt/homebrew/bin/fzf ]]; then
	FZF_BIN="/opt/homebrew/bin/fzf"
fi

if [[ -z "$FZF_BIN" ]]; then
	print -r -- "fzf is required for Remote Sync."
	print -r -- "Press any key to go back..."
	read -sk 1
	exit 127
fi

require_command ssh
require_command rsync
require_command find
require_command sort
require_command mkdir

cwd="$PWD"
default_path="~"
project_node="${cwd:t}"
if [[ -n "$project_node" && "$project_node" != "/" && "$project_node" != "." ]]; then
	default_path="~/$project_node"
fi

SSH_CONFIG_PATH="${HANDOFF_SSH_CONFIG_PATH:-${SMART_ACTION_SSH_CONFIG_PATH:-${HOME_DIR}/.ssh/config}}"
debug_log "ssh_config_path=$SSH_CONFIG_PATH"

assets_dir="${${(%):-%x}:A:h}"
source "$assets_dir/remote_state.zsh" || exit 1
read_destinations
recent_host=${history_rows[1]-}
recent_host=${recent_host%%$'\t'*}

quick=0
if [[ "${1:-}" == --quick ]]; then quick=1; shift; fi
# zsh's unique array keeps the first occurrence of each complete argument.
typeset -aU source_paths
for source_path in "$@"; do
	[[ -n "$source_path" ]] && source_paths+=("$source_path")
done
debug_log "source_paths=${(j: | :)source_paths}"

# Quick upload never guesses a target or falls back to a different folder.
cancel_transfer() {
	print -r -- "$1"
	print -r -- "Press any key to go back..."
	read -sk 1
	exit 0
}

if (( quick )); then
	(( $#source_paths )) || cancel_transfer "Nothing to upload."
	[[ -n "$pin_host" ]] || cancel_transfer "No pinned target. Use p in the remote browser first."
fi

# Expand `Include` directives so hosts defined in included files are offered
# too. Paths may be relative (resolved against ~/.ssh), may use ~, and may
# contain globs. Resolve nested relative includes from the same SSH root.
typeset -A seen_configs
collect_config_files() {
	# Only expand ordinary filename patterns. In particular, '#' is literal in a path.
	setopt localoptions noextendedglob nobareglobqual nullglob
	local config_path="$1"
	local depth="${2:-0}"

	(( depth > 8 )) && return 0
	[[ -f "$config_path" && -r "$config_path" ]] || return 0
	[[ -z "${seen_configs[${config_path:A}]-}" ]] || return 0
	seen_configs[${config_path:A}]=1

	print -r -- "$config_path"

	local line trimmed rest token expanded
	local ssh_dir="${SSH_CONFIG_PATH:h}"
	while IFS= read -r line || [[ -n "$line" ]]; do
		trimmed="${line#"${line%%[![:space:]]*}"}"
		[[ "$trimmed" == [Ii][Nn][Cc][Ll][Uu][Dd][Ee][[:space:]]* ]] || continue
		rest="${trimmed[8,-1]}"

		# Drop comments while retaining '#' and spaces inside quoted paths.
		for token in ${(Q)${(Z:C:)rest}}; do
			[[ -n "$token" ]] || continue
			# The `~/` pattern must stay quoted: unquoted, zsh tilde-expands the
			# pattern itself and the prefix is never stripped.
			case "$token" in
				"~/"*) expanded="${HOME_DIR}/${token#"~/"}" ;;
				/*)    expanded="$token" ;;
				*)     expanded="${ssh_dir}/${token}" ;;
			esac
			# Globs expand to nothing when unmatched rather than erroring.
			local matched
			for matched in ${~expanded}; do
				collect_config_files "$matched" $(( depth + 1 ))
			done
		done
	done < "$config_path"
}

parse_hosts() {
	[[ -r "$SSH_CONFIG_PATH" ]] || return 1
	typeset -A seen_hosts
	local line trimmed rest token config_file

	for config_file in ${(f)"$(collect_config_files "$SSH_CONFIG_PATH")"}; do
		[[ -r "$config_file" ]] || continue
		while IFS= read -r line || [[ -n "$line" ]]; do
			trimmed="${line##[[:space:]]#}"
			if [[ ! "$trimmed" == [Hh][Oo][Ss][Tt][[:space:]]* ]]; then
				continue
			fi

			rest="${trimmed#[Hh][Oo][Ss][Tt][[:space:]]#}"
			# A Host line may declare several aliases: `Host beta gamma delta`.
			# Emit every concrete one, skipping patterns and negations.
			for token in ${(Q)${(Z:C:)rest}}; do
				[[ -z "$token" || "$token" == -* || "$token" == *[\*\?\!]* ]] && continue
				if [[ -z "${seen_hosts[$token]-}" ]]; then
					seen_hosts[$token]=1
					print -r -- "$token"
				fi
			done
		done < "$config_file"
	done
}

typeset -a hosts
host_output="$(parse_hosts)"
debug_log "parse_hosts_exit=$?"
debug_log "parse_hosts_raw=${host_output//$'\n'/|}"
for host in "${(@f)host_output}"; do
	[[ -n "$host" ]] || continue
	hosts+=("$host")
done
debug_log "host_count=${#hosts[@]}"
debug_log "hosts=${(j: | :)hosts}"
if (( ${#hosts[@]} == 0 )); then
	print -r -- "No valid SSH hosts were found in ${SSH_CONFIG_PATH}."
	print -r -- "Press any key to go back..."
	read -sk 1
	exit 1
fi

if [[ -n "$recent_host" ]]; then
	typeset -a remaining_hosts
	recent_found=0
	for host in "${hosts[@]}"; do
		if [[ "$host" == "$recent_host" ]]; then
			recent_found=1
		else
			remaining_hosts+=("$host")
		fi
	done
	if (( recent_found )); then
		hosts=("$recent_host" "${remaining_hosts[@]}")
	else
		recent_host=""
	fi
fi

summary="$#source_paths items"
if (( $#source_paths == 1 )); then summary="${source_paths[1]:t}"; fi
if (( quick )); then
	selected_host=$pin_host
	(( ${hosts[(Ie)$selected_host]} )) || cancel_transfer "Pinned host unavailable. No upload started."
else
	host_header="Upload ${(V)summary}"
	(( $#source_paths )) || host_header="Downloads only · No local selection"
	host_header+=$'\nType to filter hosts, Enter to connect, Esc to cancel'
	if [[ -n "$recent_host" ]]; then host_header+=$'\nRecent: '"${recent_host}"; fi
	selected_host="$(printf '%s\n' "${hosts[@]}" | "$FZF_BIN" \
		--layout=reverse --height=80% --prompt='host> ' --header="$host_header")" || exit $?
fi
host_destinations

remote_shell_escape() {
	local value="$1"
	print -r -- "'"${value//\'/\'\"\'\"\'}"'"
}

ssh_opts=(
	-o BatchMode=yes
	-o ConnectTimeout=5
	-o ConnectionAttempts=1
	-o NumberOfPasswordPrompts=0
)

rsync_ssh="ssh ${(j: :)ssh_opts}"
if [[ -n "${HANDOFF_SSH_CONFIG_PATH:-${SMART_ACTION_SSH_CONFIG_PATH:-}}" ]]; then
	ssh_opts+=(-F "$SSH_CONFIG_PATH")
	rsync_ssh+=" -F $(remote_shell_escape "$SSH_CONFIG_PATH")"
fi

listing=""
listing_err=""

fetch_listing() {
	local requested_path="$1" kind=d
	[[ "${2:-}" == files ]] && kind=f
	(( quick )) && kind=check
	# Keep ssh stderr (warnings, banners, the remote NOT_A_DIRECTORY note) out
	# of `listing`, otherwise a stray warning becomes line 1 and corrupts the
	# path parse below. Capture it separately so failures still show the cause.
	local err_file
	err_file="$(mktemp "${TEMP_ROOT}/handoff-ssh-fetch.XXXXXX")" || {
		listing_err="Could not create a temporary file in $TEMP_ROOT"
		return 1
	}

	local listing_out fetch_exit
	# ssh joins its command arguments before the remote login shell parses them.
	listing_out="$(ssh "${ssh_opts[@]}" "$selected_host" "sh -s -- $(remote_shell_escape "$requested_path") $kind" 2>"$err_file" <<'EOSH'
input_path=$1
case "$input_path" in
	"~") input_path=$HOME ;;
	"~/"*) input_path=$HOME/${input_path#\~/} ;;
esac
if [ ! -d "$input_path" ]; then
	printf 'NOT_A_DIRECTORY: %s\n' "$input_path" >&2
	exit 3
fi
cd -- "$input_path" || exit 3
if [ "$2" = check ]; then
	printf '\nHANDOFF_DIRECTORY\t'
	pwd
	exit
fi
entries=$(find . -mindepth 1 -maxdepth 1 -type "$2" -exec sh -c '
	for entry do
		name=${entry#./}
		case "$name" in *[[:cntrl:]]*) continue ;; esac
		printf "%s\n" "$name"
	done
' sh {} +) || exit 4
printf '\nHANDOFF_DIRECTORY\t'
pwd
printf '%s\n' "$entries" | LC_ALL=C sort
EOSH
	)"
	fetch_exit=$?

	listing_err="$(cat -- "$err_file" 2>/dev/null)"
	rm -f -- "$err_file"

	# A login shell may print a greeting on stdout even for non-interactive SSH.
	listing="${listing_out#*$'\nHANDOFF_DIRECTORY\t'}"
	if (( fetch_exit == 0 )) && [[ "$listing" == "$listing_out" || "$listing" != /* ]]; then
		listing_err="The remote shell did not return a valid directory path."
		return 1
	fi

	debug_log "fetch_path=${requested_path} exit=${fetch_exit} stderr=${listing_err//$'\n'/|}"
	return $fetch_exit
}

upload_stats() {
	# Count file payload bytes, including hidden files, without dereferencing links.
	setopt localoptions pipefail
	/usr/bin/find "${source_paths[@]}" -type f -exec /usr/bin/stat -f '%z' {} + 2>/dev/null |
		LC_ALL=C awk '
			{ total += $1 }
			END {
				split("B KB MB GB TB", unit)
				for (i=1; total >= 1024 && i<5; i++) total /= 1024
				printf "%d file%s · ", NR, (NR==1 ? "" : "s")
				if (i==1) printf "%.0f %s", total, unit[i]
				else printf "%.1f %s", total, unit[i]
			}'
}

download_files() {
	local name
	local -a sources
	local -i skipped=0
	for name in "${download_names[@]}"; do
		[[ -n "$name" && "$name" != */* && "$name" != . && "$name" != .. ]] || return 1
		if [[ -e "$cwd/$name" || -L "$cwd/$name" ]]; then
			(( skipped++ ))
			continue
		fi
		sources+=("$selected_host:$(remote_shell_escape "${target_path%/}/$name")")
	done
	(( skipped == 0 )) || print -r -- "Kept $skipped existing local item(s)."
	(( $#sources )) || return 0
	# macOS openrsync can discard leading # and ; names with --files-from.
	# Pass individually quoted sources in one call and never follow links.
	RSYNC_OLD_ARGS=1 rsync -tzP8 -e "$rsync_ssh" --stats --ignore-existing \
		-- "${sources[@]}" "$cwd/" || return $?
	for name in "${download_names[@]}"; do
		[[ -e "$cwd/$name" || -L "$cwd/$name" ]] || return 1
	done
}

remote_join_path() {
	local base="$1"
	local name="$2"
	if [[ "$base" == "/" ]]; then
		print -r -- "/$name"
	else
		print -r -- "${base%/}/$name"
	fi
}

build_copied_remote_path() {
	if (( ${#source_paths[@]} == 1 )); then
		local source_name="${source_paths[1]:t}"
		remote_join_path "$target_path" "$source_name"
		return
	fi

	print -r -- "$target_path"
}

copy_text_to_clipboard() {
	local text="$1"
	printf '%s' "$text" | pbcopy
}

show_error_and_exit() {
	local detail="$1"
	if [[ -n "$listing_err" ]]; then
		detail="$listing_err"
	fi
	print -r -- "$detail"
	print -r -- "--------------------------------"
	print -r -- "$2"
	print -r -- "Press any key to go back..."
	read -sk 1
	exit "${3:-1}"
}

typeset -aU start_paths
if (( quick )); then
	start_paths=("$pin_path")
else
	(( $#history_paths )) && start_paths+=("$history_paths[1]")
	start_paths+=("$default_path" "~")
fi
print -r -- "Connecting to ${(V)selected_host}…"
exit_code=1
for candidate_path in "${start_paths[@]}"; do
	current_path="$candidate_path"
	fetch_listing "$current_path"
	exit_code=$?
	debug_log "fetch_start_path=${candidate_path} exit=${exit_code}"
	if (( exit_code == 0 )); then
		break
	fi
done

if (( quick )) && { (( exit_code != 0 )) || [[ "${listing%%$'\n'*}" != "$pin_path" ]]; }; then
	cancel_transfer "Pinned directory unavailable. No upload started."
fi
if (( exit_code != 0 )); then
	show_error_and_exit "$listing" "Unable to read the remote directory" "$exit_code"
fi

typeset -a download_names
if (( quick )); then
	target_path=$pin_path
	quick_stats=$(upload_stats) || cancel_transfer "Cannot read the selection. No upload started."
	print -r -- "$quick_stats"
else
	source "$assets_dir/remote_browser.zsh" || exit 1
	browse_remote
	case $? in
		0) ;;
		1) exit 0 ;;
		*) exit 1 ;;
	esac
fi

if (( $#download_names )); then
	print -r -- "Download from ${(V)selected_host}:${(V)target_path} to ${(V)cwd}"
	download_files
	exit_code=$?
	if (( exit_code == 0 )); then
		print -r -- "Download complete. Press any key to go back..."
	else
		print -r -- "Download failed ($exit_code). Press any key to go back..."
	fi
	read -sk 1
	exit "$exit_code"
fi

print -r -- "Host: ${(V)selected_host}"
print -r -- "Destination: ${(V)target_path}"
print -r -- "--------------------------------"

rsync_target="${selected_host}:$(remote_shell_escape "$target_path")"

# We quote for the remote shell explicitly, including on macOS openrsync.
# Prevent newer rsync versions from adding a second layer of escaping.
RSYNC_OLD_ARGS=1 rsync -azP8 \
	-e "$rsync_ssh" \
	--stats -- "${source_paths[@]}" "$rsync_target"
exit_code=$?

if (( exit_code == 0 )); then
	if ! write_destination upload "$target_path" 2>>"$DEBUG_LOG"; then
		print -r -- "Uploaded, but couldn't save the destination."
	fi

	copied_remote_path="$(build_copied_remote_path)"
	copied_path_label="target directory"
	if (( ${#source_paths[@]} == 1 )); then
		copied_path_label="remote path"
	fi

	copied_path_ok=0
	if copy_text_to_clipboard "$copied_remote_path"; then
		copied_path_ok=1
	else
		debug_log "clipboard_copy_failed=1"
	fi

	print -r -- "--------------------------------"
	if (( copied_path_ok )); then
		print -r -- "Copied ${copied_path_label}: ${copied_remote_path}"
	else
		print -r -- "Sync finished, but the ${copied_path_label} couldn't be copied."
	fi
	print -r -- "Sync complete. Press any key to go back..."
	read -sk 1
	exit 0
fi

print -r -- "--------------------------------"
print -r -- "Sync failed (exit code: ${exit_code})"
print -r -- "Press any key to go back..."
read -sk 1
exit "$exit_code"
