#!/usr/bin/env bash
# Install this machine's Claude Code configuration from manifest.tsv + dotfiles.tsv.
# Idempotent: safe to re-run at any time.
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

DRY=0; COPY=0; FORCE=0; ONLY=""; SKIP_MCP=0

usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

Clones every repo in manifest.tsv and links its skills into the Claude config
directory, then installs the dotfiles listed in dotfiles.tsv.

Options:
  --src-root=DIR   Where repos are cloned      (default: \$CLAUDE_SRC_ROOT or ~/codes)
  --target=DIR     Claude config directory     (default: \$CLAUDE_CONFIG_DIR or ~/.claude)
  --only=NAME      Only this manifest entry; repeatable. Matches repo or dest.
  --dry-run        Print what would happen and change nothing.
  --copy           Copy skill directories instead of symlinking them.
  --force          Replace wrong links and in-the-way files, backing them up first.
  --no-mcp         Skip MCP server registration.
  -h, --help       This message.

Per-machine overrides live in local.tsv (gitignored). See local.tsv.example.
EOF
}

for arg in "$@"; do
  case "$arg" in
    --src-root=*) CC_SRC_ROOT="${arg#*=}" ;;
    --target=*)   CC_TARGET="${arg#*=}" ;;
    --only=*)     ONLY="$ONLY ${arg#*=}" ;;
    --dry-run)    DRY=1 ;;
    --copy)       COPY=1 ;;
    --force)      FORCE=1 ;;
    --no-mcp)     SKIP_MCP=1 ;;
    -h|--help)    usage; exit 0 ;;
    *) echo "Unknown argument: $arg" >&2; usage >&2; exit 2 ;;
  esac
done

CC_SRC_ROOT="${CC_SRC_ROOT/#\~/$HOME}"
CC_TARGET="${CC_TARGET/#\~/$HOME}"
BACKUP="$CC_TARGET/backups/claude-config-$(date +%Y%m%d-%H%M%S)"

N_NEW=0; N_OK=0; N_WARN=0; N_ERR=0

dry() { printf '  %sdry%s     %s\n' "$C_DIM" "$C_OFF" "$*"; }

selected() {   # selected <repo> <dest>
  [ -z "$ONLY" ] && return 0
  local want
  for want in $ONLY; do
    case "$want" in
      "$1"|"$2"|"${1##*/}") return 0 ;;
    esac
  done
  return 1
}

stash() {      # stash <path> — move something aside before replacing it
  if [ "$DRY" -eq 1 ]; then dry "would back up $1 -> $BACKUP/"; return 0; fi
  mkdir -p "$BACKUP"
  mv "$1" "$BACKUP/$(basename "$1").$$"
}

# --- preflight ----------------------------------------------------------

say "preflight"
if ! command -v git >/dev/null 2>&1; then
  err "git is required"; exit 1
fi
ok "git $(git --version | awk '{print $3}')"
if command -v uv >/dev/null 2>&1; then ok "uv (statusline)"
else warn "uv missing — statusline-command.sh will not render"; fi
if command -v python3 >/dev/null 2>&1; then ok "python3 (basic-english linter)"
else warn "python3 missing — the basic-english linter will not run"; fi
if [ "$DRY" -eq 1 ]; then say "  ${C_DIM}dry run: nothing will be written${C_OFF}"; fi

if [ "$DRY" -eq 0 ]; then mkdir -p "$CC_SRC_ROOT" "$CC_TARGET/skills"; fi

# --- repos --------------------------------------------------------------

# Sets the global CC_ROOT rather than echoing, so counter updates are not lost
# to a command-substitution subshell.
clone_or_update() {   # clone_or_update <repo> <dest> <flags>
  local repo="$1" dest="$2" flags="$3" behind rec
  CC_ROOT="$(cc_root_for "$repo" "$dest")"

  if cc_is_local "$repo" "$dest"; then
    if [ -d "$CC_ROOT" ]; then
      ok "$repo ${C_DIM}-> local.tsv: $CC_ROOT${C_OFF}"
    else
      err "$repo: local.tsv points at $CC_ROOT, which does not exist"; N_ERR=$((N_ERR+1))
    fi
    return 0
  fi

  if [ -d "$CC_ROOT/.git" ]; then
    if [ "$DRY" -eq 1 ]; then
      dry "would fetch $CC_ROOT"
      return 0
    fi
    git -C "$CC_ROOT" fetch -q origin </dev/null 2>/dev/null || warn "$repo: fetch failed (offline?)"
    behind="$(git -C "$CC_ROOT" rev-list --count HEAD..@{u} 2>/dev/null || echo 0)"
    if [ "${behind:-0}" -gt 0 ]; then
      warn "$repo: $behind commit(s) behind origin — not merged, run git pull yourself"
      N_WARN=$((N_WARN+1))
    else
      ok "$repo"
    fi
  elif [ -e "$CC_ROOT" ]; then
    err "$repo: $CC_ROOT exists but is not a git repo"; N_ERR=$((N_ERR+1))
  else
    rec=""
    case ",$flags," in *,submodules,*) rec="--recurse-submodules" ;; esac
    if [ "$DRY" -eq 1 ]; then
      dry "would clone $(cc_url "$repo") $rec -> $CC_ROOT"
    else
      # shellcheck disable=SC2086
      git clone -q $rec "$(cc_url "$repo")" "$CC_ROOT" </dev/null
      act "cloned $repo ${C_DIM}-> $CC_ROOT${C_OFF}"
      N_NEW=$((N_NEW+1))
    fi
  fi
}

place() {   # place <src-abs> <dst-abs> <label>
  local src="$1" dst="$2" label="$3"

  if [ ! -e "$src" ]; then
    if [ "$DRY" -eq 1 ]; then dry "would link $label"; return 0; fi
    err "$label: source missing ($src)"; N_ERR=$((N_ERR+1)); return 0
  fi

  if [ -L "$dst" ]; then
    if [ "$COPY" -eq 0 ] && \
       { [ "$(readlink "$dst")" = "$src" ] || \
         [ "$(readlink -f "$dst" 2>/dev/null || true)" = "$(readlink -f "$src" 2>/dev/null || true)" ]; }; then
      ok "$label"; N_OK=$((N_OK+1)); return 0
    fi
    if [ "$FORCE" -eq 1 ]; then
      stash "$dst"
    else
      warn "$label: links to $(readlink "$dst") — use --force to repoint"
      N_WARN=$((N_WARN+1)); return 0
    fi
  elif [ -e "$dst" ]; then
    if [ "$COPY" -eq 1 ] && [ "$FORCE" -eq 0 ]; then
      ok "$label ${C_DIM}(copy present)${C_OFF}"; N_OK=$((N_OK+1)); return 0
    fi
    if [ "$FORCE" -eq 1 ]; then
      stash "$dst"
    else
      err "$label: $dst is a real file — use --force to back it up and replace"
      N_ERR=$((N_ERR+1)); return 0
    fi
  fi

  if [ "$DRY" -eq 1 ]; then dry "would link $label -> $src"; return 0; fi
  mkdir -p "$(dirname "$dst")"
  if [ "$COPY" -eq 1 ]; then cp -a "$src" "$dst"; else ln -s "$src" "$dst"; fi
  act "$label"; N_NEW=$((N_NEW+1))
}

say ""
say "repos and skills  ${C_DIM}(src-root: $CC_SRC_ROOT)${C_OFF}"
while IFS=$'\t' read -r repo dest links flags; do
  if ! selected "$repo" "$dest"; then continue; fi
  clone_or_update "$repo" "$dest" "${flags:-}"
  for spec in $links; do
    IFS=$'\t' read -r lsrc ldst <<< "$(cc_split_link "$spec")"
    if [ "$lsrc" = "." ]; then src="$CC_ROOT"; else src="$CC_ROOT/$lsrc"; fi
    place "$src" "$CC_TARGET/$ldst" "$ldst"
  done
done < <(cc_manifest)

# --- dotfiles -----------------------------------------------------------

install_copy() {   # install_copy <src> <dst> <label>
  local s="$1" d="$2" label="$3"
  if [ -f "$d" ] && [ ! -L "$d" ] && cmp -s "$s" "$d"; then
    ok "$label"; N_OK=$((N_OK+1)); return 0
  fi
  if [ "$DRY" -eq 1 ]; then dry "would copy $label"; return 0; fi
  if [ -e "$d" ] || [ -L "$d" ]; then stash "$d"; fi   # never write through a symlink
  cp "$s" "$d"
  act "$label  ${C_DIM}(copy — bin/pull.sh brings local edits back)${C_OFF}"
  N_NEW=$((N_NEW+1))
}

install_seed() {   # install_seed <src> <dst> <label>: copy only when missing
  local s="$1" d="$2" label="$3"
  if [ -f "$d" ] && [ ! -L "$d" ]; then
    ok "$label  ${C_DIM}(kept: this machine's own copy)${C_OFF}"; N_OK=$((N_OK+1)); return 0
  fi
  install_copy "$s" "$d" "$label"
}

install_concat() {   # install_concat <src> <dst> <label>
  local s="$1" d="$2" label="$3" side="$2.local" tmp
  if [ "$DRY" -eq 1 ]; then
    if [ -e "$side" ]; then dry "would write $label = base + $(basename "$side")"
    else dry "would write $label = base only"; fi
    return 0
  fi
  tmp="$(mktemp)"
  cat "$s" > "$tmp"
  if [ -e "$side" ]; then printf '\n' >> "$tmp"; cat "$side" >> "$tmp"; fi
  if [ -f "$d" ] && [ ! -L "$d" ] && cmp -s "$tmp" "$d"; then
    rm -f "$tmp"; ok "$label"; N_OK=$((N_OK+1)); return 0
  fi
  # An existing symlink must be removed, not written through: ~/.claude/CLAUDE.md
  # is often a symlink into another tool's config directory.
  if [ -e "$d" ] || [ -L "$d" ]; then stash "$d"; fi
  mv "$tmp" "$d"
  if [ -e "$side" ]; then
    act "$label  ${C_DIM}(base + $(basename "$side"))${C_OFF}"
  else
    act "$label  ${C_DIM}(base only — machine-specific text goes in $(basename "$side"))${C_OFF}"
  fi
  N_NEW=$((N_NEW+1))
}

say ""
say "dotfiles  ${C_DIM}(target: $CC_TARGET)${C_OFF}"
while IFS=$'\t' read -r dsrc ddst dmode; do
  if [ -n "$ONLY" ]; then
    case " $ONLY " in *" $dsrc "*|*" dotfiles "*) ;; *) continue ;; esac
  fi
  s="$CC_REPO/$dsrc"; d="$CC_TARGET/$ddst"
  case "$dmode" in
    symlink) place        "$s" "$d" "$ddst" ;;
    copy)    install_copy "$s" "$d" "$ddst" ;;
    seed)    install_seed "$s" "$d" "$ddst" ;;
    concat)  install_concat "$s" "$d" "$ddst" ;;
    *)       err "$ddst: unknown mode '$dmode' in dotfiles.tsv"; N_ERR=$((N_ERR+1)) ;;
  esac
done < <(cc_dotfiles)

# --- post-install -------------------------------------------------------

if [ "$SKIP_MCP" -eq 0 ]; then
  say ""
  say "mcp servers"
  if ! command -v claude >/dev/null 2>&1; then
    warn "claude not on PATH — skipping MCP registration"
  elif claude mcp list 2>/dev/null | grep -q 'claude-design'; then
    ok "claude-design"
  elif [ "$DRY" -eq 1 ]; then
    dry "would register claude-design"
  elif claude mcp add --transport http claude-design \
         https://api.anthropic.com/v1/design/mcp --scope user >/dev/null 2>&1; then
    act "claude-design"; N_NEW=$((N_NEW+1))
  else
    warn "could not register claude-design — add it by hand with 'claude mcp add'"
  fi
fi

# --- summary ------------------------------------------------------------

say ""
printf 'done: %d created, %d already correct, %d warning(s), %d error(s)\n' \
  "$N_NEW" "$N_OK" "$N_WARN" "$N_ERR"
if [ -d "$BACKUP" ]; then say "displaced files backed up to $BACKUP"; fi
say "run bin/doctor.sh to check for drift."
if [ "$N_ERR" -gt 0 ]; then exit 1; fi
exit 0
