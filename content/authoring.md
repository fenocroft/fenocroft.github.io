+++
title = "Create skills and playbooks"
description = "Write custom skill instructions and scheduled routine playbooks."
template = "page.html"
+++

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
