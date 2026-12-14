#!/bin/zsh
# Old Yazi keymaps passed both %h and %s. Only %s represents the intended selection.
if [[ -n "${YAZI_ID:-}" ]] && (( $# > 1 )); then shift; fi
source "${0:A:h}/assets/${0:t}"
