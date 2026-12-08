#!/usr/bin/env bash
# Report drift between manifest.tsv and what is actually installed.
# Exit 0 when clean, 1 when anything needs attention.
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/lib.sh"

for arg in "${@:-}"; do
  case "$arg" in
    --src-root=*) CC_SRC_ROOT="${arg#*=}" ;;
    --target=*)   CC_TARGET="${arg#*=}" ;;
    -h|--help)
      cat <<EOF
Usage: $(basename "$0") [--src-root=DIR] [--target=DIR]

Checks three kinds of drift:
  1. manifest entries that are missing or point somewhere unexpected
  2. skills installed but not explained by the manifest  (i.e. new orphans)
  3. backing repos that are dirty or unpushed, so a fresh clone on another
     machine would install something older than what runs here
EOF
      exit 0 ;;
    '') ;;
    *) echo "Unknown argument: $arg" >&2; exit 2 ;;
  esac
done

CC_SRC_ROOT="${CC_SRC_ROOT/#\~/$HOME}"
CC_TARGET="${CC_TARGET/#\~/$HOME}"
ISSUES=0

# --- 1. is everything the manifest claims actually installed? ------------

say "installed vs manifest  ${C_DIM}(target: $CC_TARGET)${C_OFF}"
while IFS=$'\t' read -r repo dest links flags; do
  root="$(cc_root_for "$repo" "$dest")"
  for spec in $links; do
    IFS=$'\t' read -r lsrc ldst <<< "$(cc_split_link "$spec")"
    if [ "$lsrc" = "." ]; then want="$root"; else want="$root/$lsrc"; fi
    have="$CC_TARGET/$ldst"

    if [ ! -e "$have" ] && [ ! -L "$have" ]; then
      err "$ldst: not installed"; ISSUES=$((ISSUES+1))
    elif [ -L "$have" ]; then
      got="$(readlink "$have")"
      if [ "$got" = "$want" ] || \
         [ "$(readlink -f "$have" 2>/dev/null || true)" = "$(readlink -f "$want" 2>/dev/null || true)" ]; then
        if [ -e "$have" ]; then ok "$ldst"; else err "$ldst: broken symlink -> $got"; ISSUES=$((ISSUES+1)); fi
      else
        warn "$ldst: -> $got  ${C_DIM}(manifest says $want)${C_OFF}"; ISSUES=$((ISSUES+1))
      fi
    else
      ok "$ldst ${C_DIM}(copy, not a link)${C_OFF}"
    fi
  done
done < <(cc_manifest)

# --- 2. anything installed that no manifest line explains? ---------------

say ""
say "unexplained skills  ${C_DIM}(would be lost on migration)${C_OFF}"
mapfile -t CLAIMED < <(cc_claimed_paths)
UNEXPLAINED=0
if [ -d "$CC_TARGET/skills" ]; then
  for p in "$CC_TARGET"/skills/*; do
    [ -e "$p" ] || [ -L "$p" ] || continue
    # skills/synced is Claude Code's own copy of skills synced from the account, not ours
    [ "$(basename "$p")" = synced ] && continue
    rel="skills/$(basename "$p")"
    found=0
    for c in "${CLAIMED[@]}"; do
      if [ "$c" = "$rel" ]; then found=1; break; fi
    done
    if [ "$found" -eq 0 ]; then
      err "$rel: no manifest entry — add one, or it does not travel"
      UNEXPLAINED=$((UNEXPLAINED+1)); ISSUES=$((ISSUES+1))
    fi
  done
fi
if [ "$UNEXPLAINED" -eq 0 ]; then ok "none"; fi

# --- 3. would a fresh clone get what runs here? --------------------------

say ""
say "backing repos  ${C_DIM}(a fresh clone gets origin, not your working tree)${C_OFF}"
while IFS=$'\t' read -r repo dest links flags; do
  root="$(cc_root_for "$repo" "$dest")"
  label="$repo"
  if cc_is_local "$repo" "$dest"; then label="$repo ${C_DIM}(local.tsv)${C_OFF}"; fi

  if [ ! -d "$root/.git" ]; then
    warn "$label: not cloned at $root"; ISSUES=$((ISSUES+1)); continue
  fi

  dirty="$(git -C "$root" status --porcelain 2>/dev/null | wc -l | tr -d ' ')"
  ahead="$(git -C "$root" rev-list --count '@{u}..HEAD' 2>/dev/null || echo '?')"

  # Only dirt inside a path this manifest actually links is a migration problem.
  relevant=0
  for spec in $links; do
    IFS=$'\t' read -r lsrc ldst <<< "$(cc_split_link "$spec")"
    if [ "$lsrc" = "." ]; then relevant=$dirty; break; fi
    n="$(git -C "$root" status --porcelain -- "$lsrc" 2>/dev/null | wc -l | tr -d ' ')"
    relevant=$((relevant + n))
  done

  if [ "$ahead" = "?" ]; then
    warn "$label: no upstream branch — nothing to clone from"; ISSUES=$((ISSUES+1))
  elif [ "$ahead" -gt 0 ]; then
    err "$label: $ahead unpushed commit(s)"; ISSUES=$((ISSUES+1))
  elif [ "$relevant" -gt 0 ]; then
    err "$label: $relevant uncommitted change(s) inside the linked skill path"
    git -C "$root" status --porcelain 2>/dev/null | sed 's/^/            /' | head -5
    ISSUES=$((ISSUES+1))
  elif [ "$dirty" -gt 0 ]; then
    ok "$label ${C_DIM}($dirty dirty file(s), none in the linked path)${C_OFF}"
  else
    ok "$label"
  fi
done < <(cc_manifest)

say ""
if [ "$ISSUES" -eq 0 ]; then
  say "${C_OK}clean${C_OFF} — this machine matches the manifest, and the manifest matches origin."
  exit 0
fi
say "${C_WARN}$ISSUES issue(s)${C_OFF} — see above."
exit 1
