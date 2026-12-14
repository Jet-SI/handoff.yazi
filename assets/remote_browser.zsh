#!/bin/zsh
# Sourced by remote_sync.zsh. The browser owns the terminal until it returns.
# No directory or preview action can start a transfer.

browser_text() {
	local y=$1 x=$2 width=$3 text=$4 style=$5
	(( width > 0 && y >= 0 && y < rows )) || return 0
	# Prompt truncation accounts for wide characters. Escape '%' and control
	# characters before displaying filenames from either machine.
	text=${(V)text}
	if [[ "${6:-}" == tail ]]; then
		text="%${width}<…<${text//\%/%%}%<<"
	else
		text="%${width}>…>${text//\%/%%}%>>"
	fi
	zcurses move stdscr "$y" "$x"
	zcurses attr stdscr "$style"
	zcurses string stdscr "${(%)text}"
	zcurses attr stdscr default/default -bold -reverse
}

browser_column() {
	local x=$1 width=$2 title=$3 focus=$4 highlight=bold
	[[ "$title" == FOLDERS* ]] && highlight=reverse
	shift 4
	local -i i start=$(( focus - height / 2 ))
	(( start > $# - height + 1 )) && start=$(( $# - height + 1 ))
	(( start < 1 )) && start=1
	browser_text 3 "$x" "$width" "$title" cyan/default
	for ((i=start; i<= $# && i < start + height; i++)); do
		if (( i == focus )); then
			browser_text $((4+i-start)) "$x" "$width" " › ${argv[i]}/ " "$highlight"
		else
			browser_text $((4+i-start)) "$x" "$width" "   ${argv[i]}/" default/default
		fi
	done
}

browser_draw() {
	local -a bounds siblings preview
	zcurses position stdscr bounds
	local -i rows=$bounds[5] cols=$bounds[6] left=0 right=0
	height=$((rows-7))
	zcurses clear stdscr
	if (( rows < 9 || cols < 36 )); then
		browser_text 0 0 $((cols-1)) "Enlarge terminal or press q" default/default
		zcurses refresh stdscr
		return 1
	fi
	local parent=${folder:h} child="" active=${visible[cursor]-} tip item
	local -i i
	[[ -z "$active" ]] || child="${folder%/}/$active"
	local title="$summary" badges=""
	[[ "$view" == Files ]] && title="Download · $#download_names marked"
	[[ -n "$review" ]] && title="$review"
	[[ "$review" == Download ]] && title="Download · $#download_names selected"
	(( ${favorite_paths[(Ie)$folder]} )) && badges+=" ★"
	[[ "$pin_host" == "$selected_host" && "$pin_path" == "$folder" ]] && badges+=" PIN"
	browser_text 0 1 $((cols-2)) "HANDOFF   $selected_host$badges    ·    $title" cyan/default
	browser_text 1 1 $((cols-2)) "$folder" bold tail
	if [[ -n "$review" ]]; then
		if (( offset + height > $#review_items )); then
			offset=$(( $#review_items > height ? $#review_items-height : 0 ))
		fi
		browser_text 3 1 $((cols-2)) "$review_message" yellow/default
		for ((i=offset+1; i <= $#review_items && i <= offset+height; i++)); do
			item=${review_items[i]#"$cwd"/}
			if [[ "$review" == Download && ( -e "$cwd/$item" || -L "$cwd/$item" ) ]]; then
				item="[skip] $item"
			fi
			browser_text $((3+i-offset)) 2 $((cols-3)) "$item" default/default tail
		done
		(( $#review_items <= height )) || browser_text $((rows-3)) 1 $((cols-2)) \
			"j/k Scroll   $((offset+1))–$((i-1)) of $#review_items" cyan/default
		if [[ "$review" == Upload ]]; then
			browser_text 2 1 $((cols-2)) "$stats" cyan/default
		elif [[ "$review" == Download ]]; then
			browser_text 2 1 $((cols-2)) "To $local_label" cyan/default tail
		fi
		browser_text $((rows-2)) 1 $((cols-2)) "y $review   Esc Back" reverse
	elif [[ "$view" != Folders ]]; then
		browser_text 3 1 $((cols-2)) "$view  $#visible" cyan/default
		local start=$((cursor > height ? cursor-height+1 : 1)) mark style
		for ((i=start; i<= $#visible && i<start+height; i++)); do
			item=$visible[i]
			mark="  " style=default/default
			(( i == cursor )) && style=reverse
			[[ "$view" == Files ]] && (( ${download_names[(Ie)$item]} )) && mark="✓ "
			browser_text $((4+i-start)) 1 $((cols-2)) "$mark$item" "$style" tail
		done
		tip="Enter Open   / Filter   Esc Back"
		[[ "$view" == Favorites ]] && tip="Enter Open   x Remove   Esc Back"
		[[ "$view" == Files ]] && tip="Space Mark   Enter Review   Esc Back"
		(( filtering )) && tip="/$filter▏   Enter Apply   Esc Clear"
		browser_text $((rows-2)) 1 $((cols-2)) "$tip" cyan/default
	else
		if (( cols >= 80 )); then
			left=$((cols/4))
			if [[ "$folder" != / && -n "${cache[$parent]-}" ]]; then
				siblings=("${(@f)cache[$parent]}")
				shift siblings
				browser_column 1 $((left-2)) "PARENT" "${siblings[(Ie)${folder:t}]}" "${siblings[@]}"
			elif [[ "$folder" != / ]]; then
				browser_text 3 1 $((left-2)) "PARENT" cyan/default
				browser_text 4 1 $((left-2)) "h  $parent" default/default tail
			fi
		fi
		if (( cols >= 64 )); then
			right=$((cols/3))
			local -i x=$((cols-right+1))
			if [[ -n "$child" && -n "${cache[$child]-}" ]]; then
				preview=("${(@f)cache[$child]}")
				shift preview
				browser_column "$x" $((right-2)) "PREVIEW" 0 "${preview[@]}"
				(( $#preview )) || browser_text 4 "$x" $((right-2)) "No subfolders" default/default
			else
				browser_text 3 "$x" $((right-2)) "PREVIEW" cyan/default
				[[ -z "$child" ]] || browser_text 4 "$x" $((right-2)) "Space to load" default/default
			fi
		fi
		local -i width=$((cols-left-right-2))
		browser_column $((left+1)) "$width" "FOLDERS  $#visible" "$cursor" "${visible[@]}"
		if (( ! $#visible )); then
			tip="No subfolders"
			[[ -z "$filter" ]] || tip="No matches"
			browser_text 4 $((left+1)) "$width" "$tip" default/default
		fi
		tip="h Parent   j/k Move   l Enter   / Filter   Space Preview   r Reload   - Last"
		(( cols < 78 )) && tip="h Parent  j/k Move  l Enter  / Filter  Space Preview  r Reload"
		(( cols < 64 )) && tip="hjkl Browse   / Filter   r Reload"
		if (( filtering )); then
			tip="/$filter▏   Enter Apply   Esc Clear"
		elif [[ -n "$filter" ]]; then
			tip="Filter /$filter   Esc Clear"
		fi
		browser_text $((rows-3)) 1 $((cols-2)) "$tip" cyan/default
		if (( ! filtering )); then
			tip="u Upload here   d Download   f Star   F Favorites   H History   p Pin   q Quit"
			(( cols < 80 )) && tip="u Upload  d Get  f/F Stars  H History  p Pin  q Quit"
			(( cols < 56 )) && tip="u Up  d Get  f/F ★  H  p Pin  q"
			browser_text $((rows-2)) 1 $((cols-2)) "$tip" reverse
		fi
	fi
	[[ -z "$notice" ]] || browser_text $((rows-1)) 1 $((cols-2)) "$notice" yellow/default
	zcurses refresh stdscr
}

browser_load() {
	local dest=$1
	if [[ -z "${cache[$dest]-}" || "$2" == refresh ]]; then
		notice="Loading $dest …"
		browser_draw
		if ! fetch_listing "$dest"; then
			notice="Can't open folder. ${listing_err:-Press r to reload.}"
			return 1
		fi
		notice=""
		cache[$dest]=$listing
	fi
}

browser_filter() {
	local name prior=${visible[cursor]-}
	visible=()
	for name in "${dirs[@]}"; do
		[[ "${name:l}" == *"${filter:l}"* ]] && visible+=("$name")
	done
	cursor=${visible[(Ie)$prior]}
	(( cursor )) || cursor=1
}

# A picker and its parent folder share the same movement and filtering keys.
# Headers and action keys change with the view, never with the highlighted name.
browser_show_folder() {
	view=Folders
	filter=""
	download_names=()
	dirs=("${(@f)cache[$folder]}")
	shift dirs
	visible=("${dirs[@]}")
	local prior=${positions[$folder]-}
	cursor=${visible[(Ie)$prior]}
	(( cursor )) || cursor=1
}

browser_pick() {
	local kind=$1
	local -a choices
	case "$kind" in
		Favorites) choices=("${favorite_paths[@]}") ;;
		History) choices=("${history_paths[@]}") ;;
		Files)
			notice="Loading files …"
			browser_draw
			if ! fetch_listing "$folder" files || [[ "${listing%%$'\n'*}" != "$folder" ]]; then
				notice="Cannot list files. $listing_err"
				return
			fi
			choices=("${(@f)listing}")
			shift choices
			notice="" ;;
	esac
	if (( ! $#choices )); then
		notice="No ${kind:l} here."
		return
	fi
	positions[$folder]=${visible[cursor]-}
	view=$kind
	filter=""
	dirs=("${choices[@]}")
	visible=("${dirs[@]}")
	cursor=1
}

browser_save() {
	if ! write_destination "$1" "$2" 2>>"$DEBUG_LOG"; then
		notice="Could not save this destination."
		return 1
	fi
	read_destinations
	host_destinations
	case "$1" in
		save) notice="Favorite saved. Press F to open favorites." ;;
		remove) notice="Favorite removed." ;;
		pin) notice="Pinned. Use \\R in Yazi to upload here directly." ;;
		unpin) notice="Quick upload disabled." ;;
	esac
}

browser_loop() {
	local folder=${listing%%$'\n'*} notice="" filter="" typed code pressed next focus previous=""
	local view=Folders review="" review_message="" stats
	local local_label=$cwd
	if [[ "$cwd" == "$HOME_DIR" || "$cwd" == "$HOME_DIR"/* ]]; then local_label="~${cwd#"$HOME_DIR"}"; fi
	local -a dirs visible review_items
	local -A cache positions
	local -i cursor=1 filtering=0 offset=0 height=0 index
	cache[$folder]=$listing
	browser_show_folder
	while true; do
		if ! browser_draw; then
			zcurses input stdscr typed code || return 1
			[[ "$typed" == q || "$typed" == $'\e' ]] && return 1
			continue
		fi
		zcurses input stdscr typed code || return 1
		pressed=${code:-$typed}
		notice=""
		if [[ -n "$review" ]]; then
			case "$pressed" in
				y)
					case "$review" in
						Pin|Unpin) browser_save "${review:l}" "$folder"; review="" ;;
						Upload) download_names=(); target_path=$folder; return 0 ;;
						Download) target_path=$folder; return 0 ;;
					esac ;;
				q) return 1 ;;
				j|DOWN) (( offset + height < $#review_items )) && (( offset++ )) ;;
				k|UP) (( offset > 0 )) && (( offset-- )) ;;
				$'\e'|n)
					[[ "$review" == Download ]] && browser_show_folder
					review="" ;;
			esac
			continue
		fi
		if (( filtering )); then
			case "$pressed" in
				$'\e') filtering=0; filter="" ;;
				ENTER|$'\n'|$'\r') filtering=0; continue ;;
				BACKSPACE|$'\x7f'|$'\b') filter=${filter[1,-2]} ;;
				*) [[ "$typed" == [[:print:]] ]] || continue
				   filter+=$typed ;;
			esac
			browser_filter
			continue
		fi

		focus=${visible[cursor]-}
		case "$pressed" in
			q) return 1 ;;
			$'\e')
				if [[ -n "$filter" ]]; then filter=""; browser_filter
				elif [[ "$view" != Folders ]]; then browser_show_folder
				else return 1
				fi
				continue ;;
			/) filtering=1; continue ;;
			j|DOWN) (( cursor < $#visible )) && (( cursor++ )); continue ;;
			k|UP) (( cursor > 1 )) && (( cursor-- )); continue ;;
			g|HOME) cursor=1; continue ;;
			G|END) (( $#visible )) && cursor=$#visible; continue ;;
		esac

		offset=0
		if [[ "$view" != Folders ]]; then
			case "$pressed" in
				h|LEFT) browser_show_folder; continue ;;
				x)
					if [[ "$view" == Favorites && -n "$focus" ]]; then
						browser_save remove "$focus"
						browser_show_folder
					fi
					continue ;;
				' ')
					[[ "$view" == Files && -n "$focus" ]] || continue
					index=${download_names[(Ie)$focus]}
					if (( index )); then download_names[index]=()
					else download_names+=("$focus")
					fi
					continue ;;
				l|RIGHT|ENTER|$'\n'|$'\r')
					if [[ "$view" == Files ]]; then
						(( $#download_names )) || [[ -n "$focus" ]] || continue
						(( $#download_names )) || download_names=("$focus")
						review=Download
						review_message="Existing files will be skipped."
						review_items=("${download_names[@]}")
						continue
					fi
					[[ -n "$focus" ]] || continue
					browser_load "$focus" cached || continue
					previous=$folder
					folder=$focus
					browser_show_folder ;;
			esac
			continue
		fi

		case "$pressed" in
			f)
				if (( ${favorite_paths[(Ie)$folder]} )); then browser_save remove "$folder"
				else browser_save save "$folder"
				fi
				continue ;;
			F) browser_pick Favorites; continue ;;
			H) browser_pick History; continue ;;
			d) browser_pick Files; continue ;;
			p)
				review=Pin
				review_message="Enable direct uploads here?"
				review_items=('Use \R to upload without another prompt.' 'Matching files may be updated.')
				if [[ "$pin_host" == "$selected_host" && "$pin_path" == "$folder" ]]; then
					review=Unpin
					review_message="Disable direct uploads here?"
					review_items=()
				fi
				continue ;;
			u)
				(( $#source_paths )) || { notice="No local selection."; continue; }
				notice="Counting local files …"
				browser_draw
				stats=$(upload_stats) || stats="$#source_paths items · size unavailable"
				notice=""
				review=Upload
				review_items=("${source_paths[@]}")
				review_message="Existing files may be updated."
				continue ;;
			-) [[ -n "$previous" ]] || continue
			   next=$previous ;;
			h|LEFT|BACKSPACE|$'\x7f')
				[[ "$folder" != / ]] || continue
				next=${folder:h}
				positions[$next]=${folder:t} ;;
			l|RIGHT|ENTER|$'\n'|$'\r'|' ')
				[[ -n "$focus" ]] || continue
				next="${folder%/}/$focus" ;;
			r) next=$folder ;;
			*) continue ;;
		esac

		if [[ "$pressed" == r ]]; then
			browser_load "$next" refresh || continue
		else
			browser_load "$next" cached || continue
		fi
		[[ "$pressed" == ' ' ]] && continue
		positions[$folder]=$focus
		[[ "$folder" == "$next" ]] || previous=$folder
		folder=$next
		browser_show_folder
	done
}

browse_remote() {
	setopt localoptions typesetsilent
	local -x ESCDELAY=35
	if ! zmodload zsh/curses || ! zcurses init; then
		print -u2 -r -- "Remote browsing requires a terminal and Zsh with zsh/curses."
		return 2
	fi
	{
		browser_loop
	} always {
		zcurses end
	}
}
