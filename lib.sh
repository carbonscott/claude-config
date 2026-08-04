#!/usr/bin/env bash
# Shared manifest parsing for install.sh, bin/doctor.sh and bin/pull.sh.
# Sourced, never executed.

# Absolute path of the repo containing this file.
CC_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

CC_SRC_ROOT="${CLAUDE_SRC_ROOT:-$HOME/codes}"
CC_TARGET="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"

# --- output -------------------------------------------------------------

if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  C_OK=$'\033[32m'; C_WARN=$'\033[33m'; C_ERR=$'\033[31m'; C_DIM=$'\033[2m'; C_OFF=$'\033[0m'
else
  C_OK=''; C_WARN=''; C_ERR=''; C_DIM=''; C_OFF=''
fi

say()  { printf '%s\n' "$*"; }
ok()   { printf '  %sok%s      %s\n'   "$C_OK"   "$C_OFF" "$*"; }
act()  { printf '  %s+%s       %s\n'   "$C_OK"   "$C_OFF" "$*"; }
warn() { printf '  %swarn%s    %s\n'   "$C_WARN" "$C_OFF" "$*"; }
err()  { printf '  %sERROR%s   %s\n'   "$C_ERR"  "$C_OFF" "$*"; }
skip() { printf '  %sskip%s    %s\n'   "$C_DIM"  "$C_OFF" "$*"; }

# --- manifest -----------------------------------------------------------

# Emit manifest lines with comments and blanks removed.
cc_manifest() {
  local f="$CC_REPO/manifest.tsv" line
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in ''|'#'*) continue ;; esac
    printf '%s\n' "$line"
  done < "$f"
}

# Emit dotfiles.tsv lines with comments and blanks removed.
cc_dotfiles() {
  local f="$CC_REPO/dotfiles.tsv" line
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in ''|'#'*) continue ;; esac
    printf '%s\n' "$line"
  done < "$f"
}

# owner/name -> clone URL. A value that already looks like a URL passes through.
cc_url() {
  case "$1" in
    *://*|*@*:*) printf '%s\n' "$1" ;;
    *)           printf 'https://github.com/%s.git\n' "$1" ;;
  esac
}

# Where a repo's working tree lives. local.tsv (gitignored, two tab-separated
# columns: repo, absolute path) overrides the default of <src-root>/<dest>, so a
# machine that develops a skill links to its working tree instead of a second clone.
cc_root_for() {
  local repo="$1" dest="$2" line r p
  if [ -f "$CC_REPO/local.tsv" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      case "$line" in ''|'#'*) continue ;; esac
      IFS=$'\t' read -r r p <<< "$line"
      # Tolerate space-aligned columns in a hand-edited file.
      [ -z "${p:-}" ] && read -r r p <<< "$line"
      if [ "$r" = "$repo" ]; then
        printf '%s\n' "${p/#\~/$HOME}"
        return 0
      fi
    done < "$CC_REPO/local.tsv"
  fi
  printf '%s\n' "$CC_SRC_ROOT/$dest"
}

# True when local.tsv pins this repo to an existing working tree.
cc_is_local() {
  [ "$(cc_root_for "$1" "$2")" != "$CC_SRC_ROOT/$2" ]
}

# A link spec ("name" or "SRC:DST") -> "SRC<TAB>DST".
cc_split_link() {
  case "$1" in
    *:*) printf '%s\t%s\n' "${1%%:*}" "${1#*:}" ;;
    *)   printf '%s\tskills/%s\n' "$1" "$1" ;;
  esac
}

# Every destination path the manifest claims, relative to the target dir.
cc_claimed_paths() {
  local repo dest links flags spec src dst
  while IFS=$'\t' read -r repo dest links flags; do
    for spec in $links; do
      IFS=$'\t' read -r src dst <<< "$(cc_split_link "$spec")"
      printf '%s\n' "$dst"
    done
  done < <(cc_manifest)
}
