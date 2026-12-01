---
name: workbench-execution
description: Apply the Workbench execution conventions when asked to coordinate project work, select a shared development role, hand off work between agent providers, or inspect execution capabilities.
---

# Workbench execution

Read the relevant role in `~/.workbench/shared/roles/` and workflow in `~/.workbench/shared/workflows/orchestration.md`. Run `python3 ~/.workbench/shared/scripts/execution.py check` to inspect configured capabilities. Do not assume a provider's missing tools are available.

Use the normal provider tools for small tasks. Only delegate within the user's request and current permissions; for requested Orca orchestration load the installed orchestration skill. Keep PLAN.md and test evidence current. For a requested handoff, use `~/.workbench/shared/workflows/HANDOFF.template.md` in a user-approved destination, without transcripts or secrets. Do not publish or send it unless explicitly authorised.
