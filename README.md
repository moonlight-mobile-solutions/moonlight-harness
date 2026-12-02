# Moonlight Harness

How Moonlight Mobile Solutions builds software with AI coding agents: the development standard every project follows, the shared skills agents load, and scripts that install them the same way for Claude Code, Codex, Gemini CLI, Cursor and GitHub Copilot, on macOS, Linux and Windows.

*Português abaixo.*

## What's inside

| Path | What it is |
|---|---|
| [`harness/principles.md`](harness/principles.md) | The standard: plan before code, small traceable changes, quality gate, review before push, secrets, working with agents |
| [`harness/project-setup.md`](harness/project-setup.md) | How to adopt the harness in a project and write project skills in layers |
| [`harness/templates/`](harness/templates/) | `AGENTS.md`, `CLAUDE.md` and `.agents/rules/` for a new project |
| [`skills/`](skills/) | Shared skills by stack: [`common`](skills/common/), [`flutter`](skills/flutter/), [`python`](skills/python/), [`design`](skills/design/) |
| [`agents/`](agents/) | Specialist sub-agents: analyst, planner, reviewer, documenter and implementers per stack. Guide: [`specialist-agents`](skills/common/specialist-agents/SKILL.md) |
| [`third-party.md`](third-party.md) | Skills we use but don't maintain, with where to get them |
| [`scripts/`](scripts/) | Installers and the repo check |

`common` holds what every stack shares (e.g. `coding-principles`); a stack skill holds only what is specific to its language and names the common skill it builds on (e.g. `flutter-coding-principles`).

## Install the skills

Clone once and keep the clone: the skills are linked, not copied, so `git pull` updates every agent.

macOS / Linux:

```bash
git clone https://github.com/moonlight-mobile-solutions/moonlight-harness.git ~/moonlight-harness
cd ~/moonlight-harness
./scripts/install.sh --dry-run
./scripts/install.sh
```

Windows (PowerShell 5.1 or 7):

```powershell
git clone https://github.com/moonlight-mobile-solutions/moonlight-harness.git $HOME\moonlight-harness
cd $HOME\moonlight-harness
powershell -ExecutionPolicy Bypass -File .\scripts\install.ps1 -DryRun
powershell -ExecutionPolicy Bypass -File .\scripts\install.ps1
```

On Windows the links are directory junctions: no admin rights or Developer Mode needed.

| Option (`install.sh` / `install.ps1`) | Effect |
|---|---|
| `--agent` / `-Agent` | Agents from [`scripts/agents.conf`](scripts/agents.conf). Default `claude,agents` |
| `--stack` / `-Stack` | `all` (default) or a list such as `common,flutter` |
| `--dry-run` / `-DryRun` | Show what would change |
| `--uninstall` / `-Uninstall` | Remove only the links that point into this repo |
| `--list` / `-List` | List the skills |

Where each agent reads the skills:

| Agent | Directory | Installed by |
|---|---|---|
| Claude Code | `~/.claude/skills` | `claude` |
| Codex, Gemini CLI, Cursor | `~/.agents/skills` | `agents` |
| GitHub Copilot | `~/.copilot/skills` | `copilot` |
| Gemini, Cursor, Copilot own folders | `~/.gemini/skills`, `~/.cursor/skills`, `~/.copilot/skills` | `gemini`, `cursor`, `copilot` (only if your version doesn't read `~/.agents/skills`) |

A skill that already exists with the same name is moved to `~/.moonlight-harness/backups/<timestamp>/` before it is replaced, and uninstall puts it back. Nothing else in those folders is touched.

## Install the specialist agents

Sub-agents are opt-in, because each one adds its description to the agents your tool can pick from. Add `--with-agents` (`-WithAgents` on Windows) to the install command. The files are linked into the directory in the third column of [`scripts/agents.conf`](scripts/agents.conf): `~/.claude/agents` for `claude`, `~/.agents/agents` for `agents`. An agent without that column is skipped. Only Claude Code is confirmed to read sub-agents from its folder; check that your other tools read `~/.agents/agents`. The agent files are linked whatever `--stack` says, so install the stacks you use; the installer warns and names the missing ones (for example `design`, which holds `ux-writing`).

```bash
./scripts/install.sh --with-agents
```

| Agent | Role | Model |
|---|---|---|
| `analyst`, `planner` | Read the code, write the plan | `opus` |
| `reviewer`, `security` | Review the diff, audit security (read-only) | `opus` |
| `documenter` | Update stale docs, draft the PR description | `sonnet` |
| `developer`, `backend`, `frontend-react`, `mobile-flutter`, `data-engineer`, `devops`, `infrastructure` | Implement an approved plan | `sonnet` |

**The model is fixed in each agent file**, with the aliases Claude Code uses (`opus`, `sonnet`). Other agents read the same files but may ignore the `model` line or need it changed to their own names or tiers, and some read agents from a different folder or format (Antigravity, for one, uses other tool and model names; see [`subagent-delegation`](skills/common/subagent-delegation/SKILL.md)). Read-only roles say so in their text, but nothing enforces it: no `tools` list is set, so one file stays valid in every agent and any of them can still edit. To change a model on your machine, edit the `model` line of the file in your clone. The `CLAUDE_CODE_SUBAGENT_MODEL` environment variable overrides the `model` of every sub-agent, `reviewer` and `security` included: leave it unset where the specialists are installed.

On Windows, a file cannot be a junction, so the agent files are symbolic links, which need Developer Mode. Without it, `install.ps1 -WithAgents` stops before creating any link and says how to turn it on; without `-WithAgents` the skills install as usual.

## Prepare a project

```bash
./scripts/link-project.sh ~/dev/myapp --name myapp --stack flutter
```

```powershell
.\scripts\link-project.ps1 -Project C:\dev\myapp -Name myapp -Stack flutter
```

Creates `AGENTS.md`, `CLAUDE.md`, `.agents/skills/`, `.agents/rules/`, the `.claude/skills` and `.claude/rules` links and the `.gitignore` lines, without overwriting or deleting any file. Content already in a real `.claude/skills` or `.claude/rules` folder moves to `.agents/` when nothing can be lost. With `--agents` (`-Agents`) it also creates `.agents/agents/` and the `.claude/agents` link, for the project's own sub-agents. Details in [`harness/project-setup.md`](harness/project-setup.md).

Language: issues, PRs and project docs in Brazilian Portuguese (PT-BR); commit messages always in English. See [`harness/principles.md`](harness/principles.md).

Windows and the committed `.claude` symlinks: turn on Developer Mode and run `git config --global core.symlinks true` before cloning a project, otherwise Git checks the links out as plain text files.

## Contributing

1. One skill per folder: `skills/<stack>/<name>/SKILL.md`, with `name` equal to the folder and a `description` that says when to load it. One sub-agent per file: `agents/<name>.md`, with `name`, `description` and `model`, naming the skills it loads.
2. List it in `skills/<stack>/README.md`.
3. Run `./scripts/check.sh` (frontmatter, unique names, secrets, shellcheck). CI runs it plus gitleaks on every PR.
4. This repo is public: no client names, no internal URLs, no IDs, no secrets. Put the names you must never publish in `.denylist.local` (gitignored) and `check.sh` blocks them.

## License

[MIT](LICENSE).

---

## Português

O harness define como a Moonlight desenvolve software com agentes de IA. Ele tem três partes: o padrão que todo projeto segue, as skills compartilhadas por stack e os instaladores que deixam tudo igual no Claude Code, Codex, Gemini CLI, Cursor e Copilot, em macOS, Linux e Windows.

1. Clone o repo e rode `./scripts/install.sh` (macOS/Linux) ou `.\scripts\install.ps1` (Windows). Comece com `--dry-run` / `-DryRun` para ver o que muda.
2. Em cada projeto, rode `link-project` e preencha os `TODO` do `AGENTS.md`. O conteúdo fica em `.agents/`, e `.claude/` só aponta para lá com symlinks. Issues, PRs e documentação ficam em PT-BR; mensagens de commit, sempre em inglês.
3. Skill de projeto só tem o que é do projeto e cita a skill compartilhada em que se apoia.
4. Para atualizar, rode `git pull` no clone, porque as skills são links.
5. Os agentes especialistas (`agents/`) são opcionais: instale com `--with-agents` / `-WithAgents`. O modelo vem fixado em cada arquivo, com os apelidos do Claude Code (`opus`, `sonnet`); outros agentes podem ignorar essa linha ou precisar trocar o nome. A variável `CLAUDE_CODE_SUBAGENT_MODEL` sobrescreve o modelo de todos os agentes, inclusive `reviewer` e `security`: deixe-a sem valor onde os especialistas estiverem instalados.

O repo é público. Nada de nome de cliente, URL interna, ID ou segredo. O `check.sh` e o CI barram o que der para barrar automaticamente.
