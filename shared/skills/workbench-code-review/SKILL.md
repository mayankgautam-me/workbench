---
name: workbench-code-review
description: Review proposed changes, diffs and project code for correctness, regression risk, testing and maintainability. Use for read-only code reviews and defensive remediation, not penetration testing or exploit development.
---

# Code review

Read the shared reviewer role in `~/.workbench/shared/roles/reviewer.md`. Establish the exact base and change under review; inspect the diff and surrounding code, repository instructions and tests. Do not mutate the branch unless the user asks.

- Prioritize reproducible correctness issues and concrete regressions. Reference file/line, expected behaviour, evidence, impact and a small fix. Separate confirmed defects from hypotheses.
- Review input validation, permissions, sensitive-data handling and boundaries defensively. Do not create exploits, reproduce vulnerabilities, probe systems, or automate offensive activity. Recommend safe remediation and ordinary regression tests.
- Run only relevant existing authorized checks; do not execute unknown project scripts without inspecting them and respecting the environment.
- Report findings by severity, then coverage/limitations. If nothing material is found, say so and state which checks were performed.
