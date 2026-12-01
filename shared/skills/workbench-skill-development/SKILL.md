---
name: workbench-skill-development
description: Author, update, validate and install portable Agent Skills in the Workbench shared setup. Use when creating or maintaining a reusable SKILL.md workflow, not for installing provider-specific plugins.
---

# Portable skill development

A skill lives in `~/.workbench/shared/skills/<name>/SKILL.md` when it is Workbench-owned, or in `~/.agents/skills/<name>/` when locally installed. Use lower-case hyphenated names and YAML frontmatter with concise `name` and `description` (when to trigger).

- Document the specific workflow and decision points. Keep the entrypoint focused; put substantial references, templates and deterministic scripts alongside it. Do not duplicate general instructions or force unrelated actions. Use provider-neutral language and explicit capability checks.
- Keep secrets, private files and provider-specific APIs out of portable instructions. A skill must not imply permissions or change the scope of user authorization.
- For existing skills inspect consumers before edits. Validate that supporting resources resolve, test scripts with fixtures, and verify the requested behavior. Never execute unreviewed third-party scripts simply to install a skill.
- Run `zsh ~/.workbench/bootstrap.sh agents` and `agents --check` to expose Workbench-owned skills. Update the shared documentation and version inventory when changing the catalog. Use the native provider-specific skill installer only when its package format requires it.
