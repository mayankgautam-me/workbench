---
name: project-profile
description: Detect the current project’s technologies and recommend relevant available expertise and skills. Use when asked to identify the project stack, choose a workflow or profile a different folder.
---

# Project profile

Run the shared read-only detector:

```bash
~/.workbench/shared/scripts/detect-project.sh "$PWD"
```

Pass a different folder to inspect another project. Summarise the detected stack and use the available relevant skills, tools and project conventions. Do not assume that a provider has a particular named agent. If no technology is detected, inspect the project normally. Claude's SessionStart hook uses the same detector with its own route table.
