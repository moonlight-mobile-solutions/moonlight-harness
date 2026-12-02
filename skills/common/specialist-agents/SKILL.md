---
name: specialist-agents
description: "Team of specialist sub-agents (analyst, planner, reviewer, documenter and implementers for Flutter, backend, React, data, DevOps, infrastructure and security) and the workflow that routes a task to them: analysis, plan, explicit approval, implementation, review, documentation. Covers the routing table, the model per role, the rules every specialist follows, and how to link the agent files into Claude Code and the shared `~/.agents/agents` folder. Invoke when a medium or large task should go to a specialist, when choosing which specialist fits, and when installing or writing a specialist agent."
---

# Specialist Agents

A team of sub-agents, one per role. Each agent file in [`agents/`](../../../agents/) is thin: it names the role and the skills to load, and the rules stay in those skills. The workflow is adapted from [Matheus-Fideles/using-claude-workflow](https://github.com/Matheus-Fideles/using-claude-workflow) (MIT).

## Workflow

```text
route -> interview -> analyst -> planner -> USER APPROVES THE PLAN -> specialist -> reviewer -> documenter
```

1. **Route:** pick the specialist from the table below. When two fit, or none, ask the user; the fallback is `developer`.
2. **Interview (coordinator, medium and large work):** the coordinator runs `grilling` with the user, and `domain-modeling` when the task adds domain terms or decisions (third-party skills, skipped when not installed). They stay in the main session because a sub-agent cannot ask the user.
3. **Analyst:** reads the real code and reports facts and open questions.
4. **Planner:** writes the plan (or the spec and its tasks, for medium and large work) with the specialist named. It returns the text and the coordinator saves a spec to disk, so the plan does not live only in the chat.
5. **Approval:** the user approves the plan explicitly. Nothing is written before that.
6. **Specialist:** implements the approved plan and runs the quality gate.
7. **Reviewer:** checks the diff against the plan and the rules. Findings go back to the specialist; repeat until it approves. After two rounds on the same finding, the coordinator takes over.
8. **Documenter:** updates the stale docs and drafts the PR description.

The main session is the coordinator. It calls each agent in turn, passes the report of one to the next and takes the approval from the user. A sub-agent cannot call another sub-agent or ask the user, so each one returns its report and stops.

Small changes skip steps 2 to 4: a short plan in the chat is enough, then straight to the specialist. State lives in the chat, the spec and the issue; there is no plan file to keep in sync.

The reviewer does not replace the code review before a push (`/code-review` in Claude Code, `/review` in Codex): that one runs on the whole branch.

## Routing

| The task is about | Specialist |
|---|---|
| Flutter, Dart, Cubit, widgets, mobile app | `mobile-flutter` |
| API, service, database, Python backend | `backend` |
| React, Vite, components, web UI | `frontend-react` |
| ETL, PySpark, Glue, pipelines, schemas, partitions | `data-engineer` |
| CI/CD, build and release scripts, containers, deploy | `devops` |
| Terraform, cloud resources, networking, IAM | `infrastructure` |
| Auth, tokens, permissions, secrets, personal data (review) | `security` |
| Anything else, or a mix of small changes | `developer` |

`security` reviews and reports. When a fix is needed, the planner adds it to the plan and the specialist of the stack implements it.

## Roles and models

| Agent | Model | Writes | Why this model |
|---|---|---|---|
| `analyst`, `planner` | opus | no | Plans and analysis stay with the strong model |
| `reviewer`, `security` | opus | no | Review and security verdicts stay with the strong model |
| `documenter` | sonnet | docs only | Writing from a finished diff |
| `developer`, `backend`, `frontend-react`, `mobile-flutter`, `data-engineer`, `devops`, `infrastructure` | sonnet | yes | Scoped work from an approved plan |

The model in each file applies only while `CLAUDE_CODE_SUBAGENT_MODEL` is unset: that variable overrides every sub-agent, `reviewer` and `security` included. Leave it unset where the specialists are installed.

The executor (Haiku, see `subagent-delegation`) stays for mechanical work: reading many files, running suites, the same edit across files. The coordinator hands it over, since a specialist cannot spawn it. Write the brief for a specialist the way `subagent-delegation` describes (goal, context, scope, done when, report): it starts without the conversation too.

Skills marked `(third-party, if installed)` in an agent file, under "Load first" or "Load when the task needs it", are not in this repo: [`third-party.md`](../../../third-party.md) says where to get each one. The agent works without them when they are not installed.

## Rules every specialist follows

- Implement the approved plan, nothing more. When the plan is wrong or ambiguous, stop and report the question instead of improvising.
- Load the skills named in the agent file before acting; the project's own skills win over the shared ones where they differ.
- No inline comments, no commented-out or weakened tests, no swallowed exceptions (`coding-principles`).
- Run the quality gate (`quality-gate-workflow`) and report its real output. Never say "done" from inference.
- Never commit, push, open a PR, deploy, delete data or send anything outside the machine. Hand the result back.
- Never read or print secrets (`.env`, keys, tokens). Work on test data.
- Report briefly: files changed, gate output, deviations from the plan, open questions.

## Agent file format

Each file is `agents/<name>.md` with a frontmatter of `name` (equal to the file name), `description` and `model`, then the instructions. The frontmatter is Claude Code's. The `model` values (`opus`, `sonnet`) are Claude Code aliases: other agents ignore them or need the field adjusted, and Antigravity names its tools and model tiers differently (see `subagent-delegation`). Read-only roles say so in their text, but nothing enforces it: no `tools` list is set, so one file stays valid everywhere and every agent can still edit. The coordinator reviews what comes back.

To write a new specialist: copy the closest file, keep it under about 30 lines, name the skills it loads, and add the row to the routing table and to `skills/common/README.md`. Never copy a rule from a skill into an agent.

## Install

Agent files are linked, not copied, so `git pull` updates them. They are opt-in because each one adds its description to the sub-agents the agent can choose from.

| Where | Command | Result |
|---|---|---|
| Your machine | `./scripts/install.sh --with-agents` (`install.ps1 -WithAgents`) | The default agents are `claude,agents`, so it links `agents/*.md` into `~/.claude/agents` and `~/.agents/agents`. Only Claude Code is confirmed to read agents; check that your other tools read the shared folder |
| Claude Code only | `./scripts/install.sh --with-agents --agent claude` | Links only `~/.claude/agents` |
| One project | `./scripts/link-project.sh <dir> --agents` (`-Agents`) | Creates `.agents/agents/` and the `.claude/agents` link; copy or link the files you want into it |

The directories come from [`scripts/agents.conf`](../../../scripts/agents.conf), third column. An agent without one is skipped. `--with-agents` links every agent file whatever `--stack` says, so a stack specialist can be linked without its stack skills. The installer warns when that happens and names the stacks to add (for example `design`, which holds `ux-writing`): `--stack common,flutter,design`. The `common` stack is always installed with the agents. On Windows the files are symbolic links, which need Developer Mode; without it `install.ps1 -WithAgents` stops before creating any link and says how to turn it on. An empty `.agents/agents/` is not tracked by Git, so add an agent before committing the `.claude/agents` link.
