#!/usr/bin/env bash
# Prepares a project for the harness: AGENTS.md, CLAUDE.md, .agents/, the .claude links and the .gitignore lines.
# Never overwrites or deletes a file of the project. Content found in a real .claude/skills, .claude/rules or .claude/agents folder moves to .agents/.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEMPLATES="$ROOT/harness/templates"

usage() {
  cat <<EOF
Usage: scripts/link-project.sh <project-dir> [--name NAME] [--stack LIST] [--agents] [--dry-run]

  --name NAME    project name used in AGENTS.md (default: the directory name)
  --stack LIST   comma-separated stacks the project uses, e.g. flutter,python (default: common)
  --agents       also create .agents/agents/ and the .claude/agents link, for the project's own sub-agents
  --dry-run      print what would change, change nothing
EOF
}

[ $# -ge 1 ] || { usage >&2; exit 2; }
case "$1" in -h|--help) usage; exit 0 ;; esac

project="$1"; shift
name=""
stacks="common"
with_agents=false
dry_run=false

while [ $# -gt 0 ]; do
  case "$1" in
    --name) name="${2:?--name needs a value}"; shift 2 ;;
    --stack) stacks="${2:?--stack needs a value}"; shift 2 ;;
    --agents) with_agents=true; shift ;;
    --dry-run) dry_run=true; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

[ -d "$project" ] || { echo "Not a directory: $project" >&2; exit 2; }
project="$(cd "$project" && pwd)"
[ -n "$name" ] || name="$(basename "$project")"

for stack in ${stacks//,/ }; do
  [ -d "$ROOT/skills/$stack" ] || { echo "Unknown stack '$stack'. Known: $(find "$ROOT/skills" -mindepth 1 -maxdepth 1 -type d -exec basename {} \; | sort | tr '\n' ' ')" >&2; exit 2; }
done

link_dirs="skills rules"
if $with_agents; then link_dirs="$link_dirs agents"; fi

run() {
  if $dry_run; then
    echo "    [dry-run] $*"
  else
    "$@"
  fi
}

skip() { echo "  = $1 (already exists, left as is)"; }

sed_escape() { printf '%s' "$1" | sed -e 's/[&|\\]/\\&/g'; }

if [ -e "$project/AGENTS.md" ]; then
  skip AGENTS.md
else
  echo "  + AGENTS.md"
  if ! $dry_run; then
    tmp="$(mktemp "$project/.AGENTS.md.XXXXXX")"
    sed -e "s|{{PROJECT_NAME}}|$(sed_escape "$name")|g" -e "s|{{STACKS}}|$(sed_escape "${stacks//,/, }")|g" "$TEMPLATES/AGENTS.md" > "$tmp" \
      || { rm -f "$tmp"; echo "Could not render AGENTS.md" >&2; exit 1; }
    chmod 644 "$tmp"
    mv "$tmp" "$project/AGENTS.md"
  fi
fi

if [ -e "$project/CLAUDE.md" ]; then
  skip CLAUDE.md
else
  echo "  + CLAUDE.md"
  run cp "$TEMPLATES/CLAUDE.md" "$project/CLAUDE.md"
fi

for name_dir in $link_dirs; do
  dir=".agents/$name_dir"
  if [ -d "$project/$dir" ]; then
    skip "$dir/"
  else
    echo "  + $dir/"
    run mkdir -p "$project/$dir"
  fi
done

warn() { echo "  ! $1" >&2; }

# A dangling target makes shells that fake symlinks with copies fail too.
can_symlink() {
  local probe="$project/.claude/.link-probe.$$" result=1
  ln -s .link-probe-target "$probe" 2> /dev/null && [ -L "$probe" ] && result=0
  rm -f "$probe"
  return "$result"
}

# Moves a real .claude/<dir> into .agents/<dir> so the link can take its place. All or nothing per folder,
# and only when nothing can be lost: no links involved and no name on both sides.
migrated=""
migrate() {
  local dir="$1" src="$project/.claude/$1" dst="$project/.agents/$1" entry target links conflicts=""
  if [ -L "$src" ]; then
    [ "$(readlink "$src")" = "../.agents/$dir" ] || warn ".claude/$dir links somewhere else, so Claude Code does not read .agents/$dir"
    return 0
  fi
  [ -e "$src" ] || return 0
  if [ ! -d "$src" ]; then
    warn ".claude/$dir is a file, not a link (cloned without core.symlinks?), so Claude Code does not read .agents/$dir"
    return 0
  fi
  if [ -L "$project/.claude" ] || [ -L "$project/.agents" ] || [ -L "$dst" ]; then
    warn ".claude/$dir not moved: .claude, .agents or .agents/$dir is a link. Sort it out by hand."
    return 0
  fi
  local trees=("$src")
  [ -d "$dst" ] && trees+=("$dst")
  links="$(find "${trees[@]}" -type l)"
  if [ -n "$links" ]; then
    warn ".claude/$dir not moved, moving could break these links. Move the content by hand:"
    printf '%s\n' "$links" >&2
    return 0
  fi
  local repos
  repos="$(find "$src" -name .git)"
  if [ -n "$repos" ]; then
    warn ".claude/$dir not moved, it holds a Git repository or submodule. Move it with git mv:"
    printf '%s\n' "$repos" >&2
    return 0
  fi
  shopt -s dotglob nullglob
  local entries=("$src"/*)
  shopt -u dotglob nullglob
  for entry in ${entries[@]+"${entries[@]}"}; do
    target="$dst/$(basename "$entry")"
    if [ -e "$target" ]; then
      conflicts="$conflicts $(basename "$entry")"
    fi
  done
  if [ -n "$conflicts" ]; then
    warn ".claude/$dir not moved, these also exist in .agents/$dir:$conflicts. Merge them by hand and run again."
    return 0
  fi
  if ! $dry_run && ! can_symlink; then
    warn ".claude/$dir not moved: cannot create symlinks here."
    return 0
  fi
  for entry in ${entries[@]+"${entries[@]}"}; do
    echo "  > .claude/$dir/$(basename "$entry") -> .agents/$dir/ (review before committing)"
    run mv "$entry" "$dst/$(basename "$entry")"
  done
  run rmdir "$src"
  migrated="$migrated $dir"
}

for dir in $link_dirs; do
  migrate "$dir"
done

for rule in "$TEMPLATES"/rules/*.md; do
  target="$project/.agents/rules/$(basename "$rule")"
  if [ -e "$target" ]; then
    skip ".agents/rules/$(basename "$rule")"
  elif [ ! -L "$project/.claude/rules" ] && [ -e "$project/.claude/rules/$(basename "$rule")" ]; then
    skip ".claude/rules/$(basename "$rule")"
  else
    echo "  + .agents/rules/$(basename "$rule")"
    run cp "$rule" "$target"
  fi
done

for dir in $link_dirs; do
  link="$project/.claude/$dir"
  if { [ -e "$link" ] || [ -L "$link" ]; } && ! { $dry_run && [[ " $migrated " == *" $dir "* ]]; }; then
    skip ".claude/$dir"
  else
    echo "  + .claude/$dir -> ../.agents/$dir"
    if ! run mkdir -p "$project/.claude" || { ! $dry_run && ! can_symlink; } || ! run ln -s "../.agents/$dir" "$link"; then
      warn "Could not create .claude/$dir, so Claude Code does not read .agents/$dir."
    fi
  fi
done

gitignore="$project/.gitignore"
bom=$'\xef\xbb\xbf'
gitignore_lines() { LC_ALL=C sed -e "1s/^$bom//" "$gitignore" | tr -d '\r'; }
has_line() { [ -f "$gitignore" ] && grep -qxF -e "$1" <(gitignore_lines); }
add_line() {
  echo "  + .gitignore: $1"
  $dry_run && return 0
  if [ -s "$gitignore" ] && [ -n "$(tail -c1 "$gitignore")" ]; then
    echo >> "$gitignore"
  fi
  printf '%s\n' "$1" >> "$gitignore"
}
# Ignore patterns go first, so every exception the project already has still wins over them.
add_line_on_top() {
  echo "  + .gitignore: $1"
  $dry_run && return 0
  local rest
  rest="$(mktemp)"
  [ ! -f "$gitignore" ] || LC_ALL=C sed -e "1s/^$bom//" "$gitignore" > "$rest"
  { printf '%s\n' "$1"; cat "$rest"; } > "$gitignore"
  rm -f "$rest"
}

# A global gitignore may hide the agent files, so the project re-includes them.
for line in '!AGENTS.md' '!CLAUDE.md' '!.agents/'; do
  has_line "$line" || add_line "$line"
done

for line in 'CLAUDE.local.md' '.claude/settings.local.json' '.env'; do
  has_line "$line" || add_line_on_top "$line"
done

if ! has_line '.env.*'; then
  add_line_on_top '.env.*'
  has_line '!.env.example' || add_line '!.env.example'
fi

ignored() { git -C "$project" check-ignore -q --no-index "$1" 2> /dev/null; }
# A real folder may hold personal files, so only a link (or one a dry run would create) is ever re-included.
is_linked() {
  local link="$project/.claude/$1"
  if [ -L "$link" ]; then
    [ "$(readlink "$link")" = "../.agents/$1" ]
    return
  fi
  $dry_run && { [ ! -e "$link" ] || [[ " $migrated " == *" $1 "* ]]; }
}

# When the whole .claude/ is ignored, only the links are re-included; everything else in it stays ignored.
reinclude_links() {
  local dir hidden="" origin dirs="$link_dirs"
  if ! $with_agents && [ -L "$project/.claude/agents" ]; then dirs="$dirs agents"; fi
  for dir in $dirs; do
    if is_linked "$dir" && ignored ".claude/$dir"; then hidden="$hidden $dir"; fi
  done
  [ -n "$hidden" ] || return 0
  if ! ignored .claude/link-project-probe; then
    warn "ignored by name in .gitignore, so these links will not be committed:$hidden"
    return 0
  fi
  origin="$(git -C "$project" check-ignore -v --no-index .claude/link-project-probe)"
  case "$origin" in
    *.claude/.gitignore:*)
      warn ".claude/.gitignore hides the links:$hidden. Re-include them there by hand."
      return 0
      ;;
  esac
  has_line '.claude/*' || add_line_on_top '.claude/*'
  add_line '!.claude/'
  for dir in $hidden; do
    add_line "!.claude/$dir"
    $dry_run || ! ignored ".claude/$dir" || warn ".claude/$dir is still ignored."
  done
}

if git -C "$project" rev-parse --git-dir > /dev/null 2>&1; then
  reinclude_links
  $dry_run || ignored .env || warn ".env is not ignored: a rule in .gitignore re-includes it."
else
  warn "not a Git repository yet: after git init, run again so the ignore rules can be checked."
fi

if $with_agents && ! $dry_run && [ -z "$(ls -A "$project/.agents/agents" 2> /dev/null)" ]; then
  warn ".agents/agents is empty and Git does not track empty folders: add an agent and commit it together with the .claude/agents link."
fi

$dry_run && echo "Dry run: nothing changed." || echo "Done. Fill the TODO markers in AGENTS.md."
