# claude-config

Everything a new machine needs to run my [Claude Code](https://claude.com/claude-code) setup, and
nothing that is specific to one machine.

Skills and output styles are **not vendored here** — each lives in its own repository, and
`manifest.tsv` records which ones and where they get linked. Adding a skill later means adding one
line to a table, not editing a script.

```bash
git clone https://github.com/carbonscott/claude-config.git ~/codes/claude-config
~/codes/claude-config/install.sh --dry-run   # see exactly what it will do
~/codes/claude-config/install.sh
```

## What travels

| Kind | Where it comes from |
|---|---|
| 35 skills | 24 repos, listed in `manifest.tsv` |
| 2 output styles | `carbonscott/claude-output-styles`, linked as the whole `output-styles/` directory |
| 4 config files | `settings.json` (a starting copy), `keybindings.json`, `statusline-command.sh`, `CLAUDE.md` — in this repo |
| 1 MCP server | `claude-design`, registered by `install.sh` |

## What does not travel

Session transcripts (`projects/`), `history.jsonl`, `file-history/`, `shell-snapshots/`,
`session-env/`, `sessions/`, `tasks/`, `plans/`, `paste-cache/`, `cache/`, `backups/`, and
`plugins/` are all either machine-local or reconstructible. `.claude.json` is mostly machine and
user identifiers; the only part worth keeping is its MCP block, which `install.sh` handles.
`.credentials.json` must never be committed anywhere.

Project-specific configuration is deliberately excluded: projects differ per machine, so per-project
`.claude/` directories are each project's problem.

## The files

| File | What it is |
|---|---|
| `manifest.tsv` | Repos to clone and what to link where. **The catalog.** |
| `dotfiles.tsv` | Files in this repo that belong in `~/.claude`, and how to install each |
| `local.tsv` | Per-machine path overrides. Gitignored — see `local.tsv.example` |
| `install.sh` | Reads both manifests. Idempotent |
| `bin/doctor.sh` | Reports drift, including skills that have become orphans |
| `bin/pull.sh` | Copies live config back into this repo, for files installed by copy |
| `lib.sh` | Shared parsing, sourced by the three scripts above |

### manifest.tsv

Four tab-separated columns — repo, clone destination, link specs, and optional flags:

```
carbonscott/gh-skills	gh-skills	.:skills/gh-skills
carbonscott/agent-brakes	agent-brakes	align approval breakdown clarify handoff no-op
carbonscott/marimo-skills	marimo-skills	marimo:skills/marimo	submodules
```

A link spec is either a bare `NAME`, meaning `<dest>/NAME` becomes `~/.claude/skills/NAME`, or
`SRC:DST`, meaning `<dest>/SRC` becomes `~/.claude/DST`. A `SRC` of `.` is the repo root. That
second form is what lets a repo whose root *is* the skill, a repo holding ten of them, and the
output-styles directory all live in one table.

### local.tsv — the machine you develop on

On a machine where a skill's repo is also a live project, point the manifest at that working tree so
the symlink lands where you actually edit, rather than on a second read-only clone:

```
carbonscott/prv	/home/you/projects/code-review/prv
```

`install.sh` skips cloning for anything listed there.

### dotfiles.tsv — install modes

- **`symlink`** for files Claude Code never rewrites (`keybindings.json`, `statusline-command.sh`).
  Edits are tracked with no ceremony.
- **`seed`** for `settings.json`, which Claude Code *does* rewrite — a symlink would be destroyed by
  an atomic write. It is copied only onto a machine that has none; after that it is that machine's
  own, because settings such as the model or effort level are meant to differ between machines.
  `bin/pull.sh` brings a deliberate change back, for machines set up later. (`copy` is the same
  but overwrites on every run, backing the old file up.)
- **`concat`** for `CLAUDE.md`: the repo's machine-independent base, followed by
  `~/.claude/CLAUDE.md.local` if that file exists. Machine-specific instructions never enter this
  repo. `install.sh` replaces the destination rather than writing through it, so a `CLAUDE.md` that
  is a symlink into some other tool's config directory is backed up, not overwritten.

## Adding a skill

1. Give it its own repo.
2. Add one line to `manifest.tsv`.
3. `./install.sh` on each machine.

`bin/doctor.sh` exists to catch step 1 being skipped: it flags any directory in `~/.claude/skills/`
that no manifest line explains, which is exactly what a skill that would not survive migration looks
like.

## Checking a machine

```bash
bin/doctor.sh
```

Three checks:

1. Manifest entries missing, or symlinked somewhere unexpected.
2. Skills installed that no manifest line explains — future orphans.
3. Backing repos that are **dirty inside a linked path, or unpushed**. This is the failure that
   looks like nothing is wrong: everything works here, and a fresh clone elsewhere silently
   installs an older version.

## Setting up or syncing another machine

The same block serves a new machine and an existing one. Each step is safe to rerun.

```bash
# An ssh command does not load ~/.bashrc; without this, claude reads and writes ~/.claude.json
export CLAUDE_CONFIG_DIR=$HOME/.claude PATH=$HOME/.local/bin:$PATH
[ -d ~/codes/claude-config/.git ] ||
  git clone https://github.com/carbonscott/claude-config.git ~/codes/claude-config
git -C ~/codes/claude-config pull --ff-only

# install.sh clones what is missing but leaves clones that are behind; bring those up first
awk -F'\t' '!/^#/ && NF >= 2 {print $2}' ~/codes/claude-config/manifest.tsv |
  while read -r d; do [ -d ~/codes/$d/.git ] && git -C ~/codes/$d pull -q --ff-only; done

# exe.dev VMs ship their own instructions; keep them, as CLAUDE.md.local
mkdir -p ~/.claude
[ -e ~/.config/shelley/AGENTS.md ] && [ ! -e ~/.claude/CLAUDE.md.local ] &&
  ln -s ~/.config/shelley/AGENTS.md ~/.claude/CLAUDE.md.local

~/codes/claude-config/install.sh --dry-run   # what it will do
~/codes/claude-config/install.sh
~/codes/claude-config/bin/doctor.sh          # "clean": this machine matches
```

The shell, vim and tmux side is in the rc repo's `SETUP.md`.

## Requirements

`git` and `bash` are required. `uv` is needed for the statusline, `python3` for the `basic-english`
linter; `install.sh` warns about both rather than failing. There is deliberately no `jq` or `yq`
dependency — the manifest has to be readable on a machine where nothing is installed yet, which is
the whole point.
