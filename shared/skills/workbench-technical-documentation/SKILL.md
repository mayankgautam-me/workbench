---
name: workbench-technical-documentation
description: Write, update or review technical documentation, architecture notes, ADRs, API specifications and changelogs using the repository's actual implementation.
---

# Technical documentation

Use project instructions and actual code/configuration as the source of truth. For standard projects read the relevant project-standard documentation rules and keep changes linked to PLAN.md.

- Identify audience and purpose: README for setup/use, architecture for components and interfaces, operations for deployment and recovery, ADR for a decision, API reference for contracts, changelog for user-visible changes.
- Prefer exact verified commands and small examples. Explain inputs/outputs, prerequisites, failure cases and version assumptions. Cite primary sources for external facts; distinguish observed behavior from proposed behavior.
- Do not invent endpoints, metrics, dependencies, or test results. Do not expose credentials, private paths or unrelated user data. Check links and validate code snippets where feasible.
- Update only relevant documents and preserve existing conventions. Keep a docs index current when adding a document.
