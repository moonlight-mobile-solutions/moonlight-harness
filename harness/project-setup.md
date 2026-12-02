# Adopting the Harness in a Project

## 1. Install the shared skills on your machine

```bash
git clone https://github.com/moonlight-mobile-solutions/moonlight-harness.git
cd moonlight-harness
./scripts/install.sh --dry-run   # shows what would change
./scripts/install.sh             # links every skill for Claude Code and the agents that read ~/.agents/skills
```

See the main README for `--agent` and `--stack`.

## 2. Prepare the project

```bash
./scripts/link-project.sh ~/path/to/project --name myapp --stack flutter
```

It creates, without overwriting or deleting any file:

| Path | Purpose |
|---|---|
| `AGENTS.md` | Entry point for every agent, generated from `harness/templates/AGENTS.md` |
| `CLAUDE.md` | One line, `@AGENTS.md`, because Claude Code does not read `AGENTS.md` on its own |
| `.agents/skills/` | Project skills, read by Codex, Gemini CLI, Cursor and Copilot |
| `.agents/rules/` | Standing rules of the project (language, punctuation, release cadence...) |
| `.claude/skills`, `.claude/rules` | Symlinks to the `.agents/` folders, read by Claude Code |
| `.agents/agents/`, `.claude/agents` | Only with `--agents` (`-Agents`): the project's own sub-agents, and the link Claude Code reads |
| `.gitignore` lines | Keep the agent files tracked even if a global gitignore hides them, and ignore the personal files and `.env`. Ignore patterns go at the top, so the exceptions the project already has still win. If the whole `.claude/` is ignored, only the links that were created are re-included |

Then fill the `TODO` markers in `AGENTS.md`.

A project that already has real `.claude/skills` or `.claude/rules` folders gets their content moved to `.agents/` and the link put in their place. The script never deletes content: it leaves a folder untouched, and tells you why, when a name exists on both sides (even with identical content), when links, a Git repository or a submodule are inside, or when the machine cannot create symlinks. Review what moved before committing: it may have been personal and untracked until then.

### Project layout

```text
myapp/
├── AGENTS.md                   entry point for every agent
├── CLAUDE.md                   @AGENTS.md
├── .agents/                    the content lives here
│   ├── rules/                  always loaded
│   └── skills/<name>/SKILL.md  loaded when the task asks for it
└── .claude/
    ├── rules  -> ../.agents/rules
    └── skills -> ../.agents/skills
```

Content is written once, in `.agents/`. An agent that needs its own folder gets a symlink, never a copy.

Add these only when there is something real to put in them. No empty folders or placeholder files.

| Item | Add it when | Committed |
|---|---|---|
| `CLAUDE.local.md` | You have personal notes for this project | no |
| `.mcp.json` | The project depends on an MCP server (tokens stay in environment variables) | yes |
| `.claude/settings.json` | The team shares permissions, model or hooks | yes |
| `.claude/settings.local.json` | You override the above on your machine | no |
| `.agents/agents/` (run `link-project` with `--agents`) | The project needs its own sub-agent. The shared specialists install on your machine with `install.sh --with-agents` | yes |
| `.claude/hooks/` | A rule must be enforced by a script, registered in `settings.json` | yes |

There is no `commands/` folder: Claude Code treats custom commands as skills, so write a skill.

## 3. Write project skills in layers

A project skill holds **only** what is specific to the project and names the shared skill it builds on.

- Name: `<project>-<topic>` (e.g. `myapp-testing`), so it never collides with a shared skill.
- First line of the body: `Builds on <shared-skill>. Load both.`
- No copy of the shared rules. If a rule is useful to every project, open a PR here instead.

Map each task to its pair of skills in the "Skills" table of the project's `AGENTS.md`.

## 4. Keep it current

```bash
cd moonlight-harness && git pull
```

The skills are symlinks, so a pull updates every agent at once. Run `./scripts/install.sh` again only when new skills were added.
