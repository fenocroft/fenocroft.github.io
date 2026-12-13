+++
title = "Create skills, playbooks and plugins"
description = "Ask an agent to draft a skill, routine or MCP plugin, or write your own Markdown files."
template = "page.html"
+++

## Ask an agent to create one

A **skill** teaches an agent how to do a task. A **playbook** tells it when
to run. A **plugin** adds a tool or connects a service. Choose the smallest
one that solves your problem.

On the daemon host, refresh the official catalog and install the authoring
skills you need:

```sh
feno skill sync
feno skill install fenocroft-skill-author
feno skill install fenocroft-playbook-author
feno skill install fenocroft-plugin-author
```

Or use **Skills → Catalog** and choose **Install to User**. In **Console**,
start a new session with the intended agent, select the authoring skill under
**Preload skills**, and describe the result you want. If the skill is missing,
check the agent's `skills` patterns, run mode and available tools.

### Example requests

- **Skill:** “Use `fenocroft-skill-author` to propose a `release-notes` skill.
  Summarize the changes between two Git tags, group them by user impact, and
  flag breaking changes. Don't publish anything.”
- **Playbook:** “Use `fenocroft-playbook-author` to propose a read-only
  routine for this agent. Every Monday at 09:00 Europe/London, summarize
  changes to the README over the past week. Show me the schedule and prompt.”
- **Plugin:** “Use `fenocroft-plugin-author` to draft a local stdio MCP
  plugin with one read-only tool that converts Unix timestamps to UTC.
  Include input validation, tests and a sample `fenod.toml` attachment.
  Don't install or enable it.”

Review skill and routine proposals in **Approvals**. Check the skill files
or the routine's target, triggers and permissions before approving. If the
agent can only return a draft, follow the manual steps below. For a plugin,
use a writable development worktree if you want the agent to create files.
Review and test the code before [connecting it to the daemon](@/docs/mcp-plugins.md):
plugins run on the host, outside the agent sandbox.

## Custom skills

A skill is a directory containing `SKILL.md`: YAML front matter describes the
skill, followed by instructions for the agent. For example:

```sh
mkdir -p build-check
cat > build-check/SKILL.md <<'EOF'
---
name: build-check
description: Verify the build and summarize test results.
allowed_modes: ["readonly", "mutating"]
required_tools: ["shell.exec"]
---
Inspect the repository's build instructions, run the appropriate check, and
summarize the results. Do not change files.
EOF
feno skill install ./build-check
feno skill ls
feno skill inspect build-check
```

Install into the user skill directory, or use `--repo` to install into
`.feno/skills/` for the current repository. Repository skills cannot shadow user
skills and are untrusted. Review instructions
and any bundled scripts before installation. Scripts run in the croft, not on
the host. The agent loads full instructions on demand with `skills.activate`.
See [Skills and memory](@/docs/skills-and-memory.md).

## Custom playbooks

A routine playbook is Markdown with `+++` TOML front matter. With a configured
agent and running daemon, save this example in the daemon's routines directory
(by default `~/.config/feno/routines/`). Replace `core-maintainer` with an
agent ID from your configuration:

```sh
mkdir -p "${XDG_CONFIG_HOME:-$HOME/.config}/feno/routines"
cat > "${XDG_CONFIG_HOME:-$HOME/.config}/feno/routines/weekday-audit.md" <<'EOF'
+++
id = "weekday-audit"
agent_id = "core-maintainer"
name = "Weekday audit"
mode = "readonly"
triggers = [{ kind = "cron", expr = "0 9 * * MON-FRI", tz = "America/New_York" }]
+++
Summarize failing tests and link the affected source files.
EOF
feno routine ls
feno routine inspect weekday-audit
feno routine fire weekday-audit --dry-run
```

If `daemon.routines_dir` is customized, save the file there instead. Static
playbooks reload when saved; edit or remove the file to change or remove one.
The dry run renders the prompt without starting a run. Scheduling can also
start a real run at the configured time. See [Routines](@/docs/routines.md)
for event triggers, concurrency and safety controls.
