#!/usr/bin/env bash
# Copy live config files back into this repo, for the dotfiles installed in
# "copy" or "seed" mode. Claude Code rewrites settings.json itself, so it cannot be
# symlinked; this is how a deliberate change gets captured for commit.
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/lib.sh"

DIFF_ONLY=0
for arg in "${@:-}"; do
  case "$arg" in
    --target=*) CC_TARGET="${arg#*=}" ;;
    --diff)     DIFF_ONLY=1 ;;
    -h|--help)
      cat <<EOF
Usage: $(basename "$0") [--diff] [--target=DIR]

Copies every dotfile installed in "copy" or "seed" mode from the live config directory
back into this repo, then shows you what changed so you can commit it.

  --diff   Show the differences and copy nothing.
EOF
      exit 0 ;;
    '') ;;
    *) echo "Unknown argument: $arg" >&2; exit 2 ;;
  esac
done

CC_TARGET="${CC_TARGET/#\~/$HOME}"
CHANGED=0

while IFS=$'\t' read -r src dst mode; do
  case "$mode" in copy|seed) ;; *) continue ;; esac
  repo_file="$CC_REPO/$src"
  live_file="$CC_TARGET/$dst"

  if [ ! -f "$live_file" ]; then
    warn "$dst: not present in $CC_TARGET"
    continue
  fi
  if cmp -s "$live_file" "$repo_file"; then
    ok "$dst ${C_DIM}(unchanged)${C_OFF}"
    continue
  fi

  CHANGED=$((CHANGED+1))
  if [ "$DIFF_ONLY" -eq 1 ]; then
    warn "$dst differs:"
    diff -u "$repo_file" "$live_file" | sed 's/^/    /' || true
  else
    cp "$live_file" "$repo_file"
    act "$dst ${C_DIM}(live -> repo)${C_OFF}"
  fi
done < <(cc_dotfiles)

say ""
if [ "$CHANGED" -eq 0 ]; then
  say "nothing to pull."
  exit 0
fi
if [ "$DIFF_ONLY" -eq 1 ]; then
  say "$CHANGED file(s) differ. Re-run without --diff to copy them in."
  exit 0
fi
say "$CHANGED file(s) updated. Review before committing:"
say "  git -C $CC_REPO diff"
