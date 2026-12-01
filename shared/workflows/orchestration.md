# Shared execution workflow

1. Inspect project instructions, capabilities, current branch and PLAN.md. Define acceptance criteria and bounded tasks.
2. Choose an applicable role from ../roles. Work locally by default. Delegate only when the user requests it or the active environment expressly supports it and it is appropriate.
3. For requested Orca orchestration, follow the installed orchestration skill and the version-matched Orca guide. Use separate worktrees for conflicting writes, identify dependencies, and have a human approve scope-changing, external, or destructive actions. Never dispatch offensive or exploit-development tasks.
4. Give each worker the goal, scope, files, constraints, acceptance criteria and required return format. Do not send secrets or unrelated conversation history.
5. Verify the results; review diffs and run checks. Preserve unmerged work. Keep PLAN.md accurate. Report blockers and do not invent tool events, agent IDs, costs or outcomes.

The execution role is portable; provider-specific agent names, model selections, hook support and approvals are not. Use the capability registry to select an available path. No workflow auto-launches workers.
