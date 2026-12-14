#!/bin/zsh
# Rows use the original host<TAB>path format. The first row is the most
# recent successful upload, and the first row for each alias is its default.
FAVORITES_FILE="$STATE_DIR/remote_favorites.tsv"
PIN_FILE="$STATE_DIR/remote_quick.tsv"
typeset -a history_rows favorite_rows history_paths favorite_paths
pin_host="" pin_path="" pin_config=""

read_destinations() {
	local source=$STATE_FILE
	[[ -f "$source" ]] || source=$LEGACY_STATE_FILE
	history_rows=()
	favorite_rows=()
	if [[ -r "$source" ]]; then history_rows=("${(@f)$(<"$source")}"); fi
	if [[ -r "$FAVORITES_FILE" ]]; then favorite_rows=("${(@f)$(<"$FAVORITES_FILE")}"); fi
	pin_host="" pin_path="" pin_config=""
	if [[ -r "$PIN_FILE" ]]; then
		IFS=$'\t' read -r pin_host pin_path pin_config < "$PIN_FILE"
	fi
	if [[ "$pin_config" != "$SSH_CONFIG_PATH" || "$pin_path" != /* ]]; then
		pin_host="" pin_path=""
	fi
}

host_destinations() {
	local row prefix="$selected_host"$'\t'
	history_paths=()
	favorite_paths=()
	for row in "${history_rows[@]}"; do
		[[ "$row" == "$prefix"/* ]] && history_paths+=("${row#"$prefix"}")
	done
	for row in "${favorite_rows[@]}"; do
		[[ "$row" == "$prefix"/* ]] && favorite_paths+=("${row#"$prefix"}")
	done
	return 0
}

# Refresh under a lock so concurrent Yazi tabs don't erase one another's
# updates. A subshell keeps the lock descriptor and umask local to the write.
write_destination() (
	local operation=$1 dest=$2 row file tmp lock
	local entry="$selected_host"$'\t'"$dest"
	local -i n=1
	local -a records
	[[ "$dest" == /* && "$dest$selected_host$SSH_CONFIG_PATH" != *[$'\t\n\r']* ]] || return 1
	umask 077
	mkdir -p -- "$STATE_DIR" || return 1
	zmodload zsh/system || return 1
	: >> "$STATE_DIR/remote.lock" || return 1
	zsystem flock -t 2 -f lock "$STATE_DIR/remote.lock" || return 1
	read_destinations
	case "$operation" in
		upload)
			file=$STATE_FILE
			records=("$entry")
			for row in "${history_rows[@]}"; do
				[[ -n "$row" && "$row" != "$entry" ]] || continue
				if [[ "$row" == "$selected_host"$'\t'* ]]; then
					(( ++n <= 10 )) || continue
				fi
				records+=("$row")
			done ;;
		save|remove)
			file=$FAVORITES_FILE
			records=()
			[[ "$operation" == save ]] && records+=("$entry")
			for row in "${favorite_rows[@]}"; do
				[[ -n "$row" && "$row" != "$entry" ]] && records+=("$row")
			done ;;
		pin) file=$PIN_FILE; records=("$entry"$'\t'"$SSH_CONFIG_PATH") ;;
		unpin) file=$PIN_FILE; records=() ;;
		*) return 1 ;;
	esac
	tmp=$(mktemp "$file.XXXXXXXX") || return 1
	{
		if (( $#records )); then print -rl -- "${records[@]}" > "$tmp" || return 1; fi
		mv -f -- "$tmp" "$file"
	} always {
		[[ ! -e "$tmp" ]] || rm -f -- "$tmp"
	}
)
