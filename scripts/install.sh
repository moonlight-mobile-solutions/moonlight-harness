#!/usr/bin/env bash
# Links the harness skills into each agent's user-level skills directory.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SKILLS_DIR="$ROOT/skills"
AGENTS_DIR="$ROOT/agents"
CONF="$ROOT/scripts/agents.conf"
BACKUP_ROOT="${MOONLIGHT_HARNESS_BACKUP_DIR:-$HOME/.moonlight-harness/backups}"
STAMP="$(date +%Y%m%d-%H%M%S)"

agents="claude,agents"
stacks="all"
mode="install"
dry_run=false
with_agents=false

usage() {
  cat <<EOF
Usage: scripts/install.sh [options]

  --agent LIST    comma-separated agents from scripts/agents.conf (default: claude,agents)
  --stack LIST    comma-separated stacks under skills/, or "all" (default: all)
  --with-agents   also link every sub-agent file of agents/ into each agent's agents directory, whatever --stack says;
                  the common stack is always included, because every agent loads its skills
  --dry-run       print what would change, change nothing
  --uninstall     remove only the links that point into this repo, skills and sub-agents alike
  --list          list the skills of the selected stacks (and the agents with --with-agents) and exit
  -h, --help      show this help

An existing skill with the same name is moved to $BACKUP_ROOT/<timestamp>/<agent>/ before linking,
and --uninstall moves the latest backup back. Sub-agent files are backed up under <agent>/agents/.
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --agent) agents="${2:?--agent needs a value}"; shift 2 ;;
    --stack) stacks="${2:?--stack needs a value}"; shift 2 ;;
    --with-agents) with_agents=true; shift ;;
    --dry-run) dry_run=true; shift ;;
    --uninstall) mode="uninstall"; shift ;;
    --list) mode="list"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

if $with_agents && [ "$stacks" != "all" ]; then
  case ",$stacks," in *,common,*) ;; *) stacks="common,$stacks" ;; esac
fi

run() {
  if $dry_run; then
    echo "    [dry-run] $*"
  else
    "$@"
  fi
}

agent_dir() {
  local dir
  dir="$(awk -v name="$1" -v col="${2:-2}" '$1 == name { print $col }' "$CONF")"
  if [ "${2:-2}" = 2 ] && [ -z "$dir" ]; then
    echo "Unknown agent '$1'. Known: $(awk '!/^#/ && NF { printf "%s ", $1 }' "$CONF")" >&2
    exit 2
  fi
  echo "${dir/\$HOME/$HOME}"
}

selected_stacks() {
  if [ "$stacks" = "all" ]; then
    find "$SKILLS_DIR" -mindepth 1 -maxdepth 1 -type d -exec basename {} \; | sort
    return
  fi
  local stack
  for stack in ${stacks//,/ }; do
    if [ ! -d "$SKILLS_DIR/$stack" ]; then
      echo "Unknown stack '$stack'. Known: $(find "$SKILLS_DIR" -mindepth 1 -maxdepth 1 -type d -exec basename {} \; | sort | tr '\n' ' ')" >&2
      exit 2
    fi
    echo "$stack"
  done
}

selected_skills() {
  local stack
  for stack in $(selected_stacks); do
    find "$SKILLS_DIR/$stack" -mindepth 2 -maxdepth 2 -name SKILL.md -exec dirname {} \; | sort
  done
}

selected_agent_files() {
  [ -d "$AGENTS_DIR" ] || return 0
  find "$AGENTS_DIR" -mindepth 1 -maxdepth 1 -name '*.md' | sort
}

agent_skill_refs() {
  awk '
    /^## / { on = ($0 == "## Load first" || $0 == "## Load when the task needs it"); next }
    on && /^- `/ && !/\(third-party/ {
      line = $0
      sub(/: .*/, "", line)
      while (match(line, /`[a-z0-9-]+`/)) {
        print substr(line, RSTART + 1, RLENGTH - 2)
        line = substr(line, RSTART + RLENGTH)
      }
    }
  ' "$1"
}

skill_stack() {
  local dir
  dir="$(ls -d "$SKILLS_DIR"/*/"$1" 2> /dev/null | head -n1)" || true
  [ -n "$dir" ] || return 0
  basename "$(dirname "$dir")"
}

warn_missing_skills() {
  local file installed ref missing_stacks
  installed="$(selected_skills | while IFS= read -r src; do basename "$src"; done)"
  while IFS= read -r file; do
    missing_stacks="$(
      for ref in $(agent_skill_refs "$file"); do
        if ! printf '%s\n' "$installed" | grep -qxF "$ref"; then skill_stack "$ref"; fi
      done | sort -u | tr '\n' ' '
    )"
    missing_stacks="${missing_stacks% }"
    [ -z "$missing_stacks" ] || echo "  ! $(basename "$file") loads skills from stacks that are not selected: $missing_stacks (add them with --stack)" >&2
  done < <(selected_agent_files)
}

points_into_repo() {
  [ -L "$1" ] && case "$(readlink "$1")" in "$SKILLS_DIR"/*|"$AGENTS_DIR"/*) true ;; *) false ;; esac
}

prune_stale_links() {
  local dest="$1" link
  for link in "$dest"/*; do
    if points_into_repo "$link" && [ ! -e "$link" ]; then
      echo "  - $(basename "$link") (no longer in the harness)"
      run rm "$link"
    fi
  done
}

install_into() {
  local agent="$1" dest="$2" source_fn="$3" sub="${4:-}" src name target backup_dir
  backup_dir="$BACKUP_ROOT/$STAMP/$agent${sub:+/$sub}"
  [ -d "$dest" ] || run mkdir -p "$dest"
  while IFS= read -r src; do
    name="$(basename "$src")"
    target="$dest/$name"
    if [ -L "$target" ] && [ "$(readlink "$target")" = "$src" ]; then
      echo "  = $name"
      continue
    fi
    if [ -e "$target" ] || [ -L "$target" ]; then
      echo "  ~ $name (backup of the existing one in $backup_dir)"
      run mkdir -p "$backup_dir"
      run mv "$target" "$backup_dir/"
    else
      echo "  + $name"
    fi
    run ln -s "$src" "$target"
  done < <("$source_fn")
  [ -d "$dest" ] && prune_stale_links "$dest"
  return 0
}

latest_backup() {
  [ -d "$BACKUP_ROOT" ] || return 0
  local sub="${3:-}" depth=3
  [ -z "$sub" ] || depth=4
  find "$BACKUP_ROOT" -mindepth "$depth" -maxdepth "$depth" -path "*/$1${sub:+/$sub}/$2" | sort | tail -n1
}

uninstall_from() {
  local agent="$1" dest="$2" sub="${3:-}" link name backup
  [ -d "$dest" ] || return 0
  for link in "$dest"/*; do
    if points_into_repo "$link"; then
      name="$(basename "$link")"
      echo "  - $name"
      run rm "$link"
      backup="$(latest_backup "$agent" "$name" "$sub")"
      if [ -n "$backup" ]; then
        echo "  < $name (restored from $backup)"
        run mv "$backup" "$dest/$name"
      fi
    fi
  done
}

selected_stacks > /dev/null

if [ "$mode" = "list" ]; then
  while IFS= read -r src; do
    echo "$(basename "$(dirname "$src")")/$(basename "$src")"
  done < <(selected_skills)
  if $with_agents; then
    while IFS= read -r src; do
      echo "agents/$(basename "$src")"
    done < <(selected_agent_files)
  fi
  exit 0
fi

duplicates="$(selected_skills | while IFS= read -r src; do basename "$src"; done | sort | uniq -d)"
if [ -n "$duplicates" ]; then
  echo "Skill names must be unique across stacks: $duplicates" >&2
  exit 1
fi

if $with_agents && [ "$mode" = "install" ]; then
  warn_missing_skills
fi

for agent in ${agents//,/ }; do
  dest="$(agent_dir "$agent")"
  echo "$agent -> $dest"
  if [ "$mode" = "uninstall" ]; then
    uninstall_from "$agent" "$dest"
  else
    install_into "$agent" "$dest" selected_skills
  fi
  if $with_agents || [ "$mode" = "uninstall" ]; then
    agents_dest="$(agent_dir "$agent" 3)"
    if [ -z "$agents_dest" ]; then
      if $with_agents; then echo "$agent agents: no agents directory in agents.conf, skipped"; fi
      continue
    fi
    echo "$agent agents -> $agents_dest"
    if [ "$mode" = "uninstall" ]; then
      uninstall_from "$agent" "$agents_dest" agents
    else
      install_into "$agent" "$agents_dest" selected_agent_files agents
    fi
  fi
done

$dry_run && echo "Dry run: nothing changed."
exit 0
