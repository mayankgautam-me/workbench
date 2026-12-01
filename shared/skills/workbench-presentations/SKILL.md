---
name: workbench-presentations
description: Create, edit and inspect local PPTX slide decks, including layout, native editable text, charts and speaker notes.
---

# Presentations

Use `python-pptx` from `~/.local/share/workbench/office-venv/bin/python`. To see slide count and text summary:
```sh
"$HOME/.local/share/workbench/office-venv/bin/python" "$HOME/.workbench/shared/office/office.py" inspect deck.pptx
```

- Begin with audience, story, aspect ratio and the requested number of slides. Use editable native text/shapes and simple consistent typography; avoid tiny labels and clipped text.
- Use existing templates/themes for edits; preserve the source and save to the requested path. Include speaker notes only as needed. Prefer user-provided or properly licensed assets.
- Reopen the deck and check slide order, titles, font sizes, shape bounds and required assets. If a native slide renderer or PDF export is available, inspect the slides at presentation size; otherwise state that visual fidelity has not been verified.
- Do not run embedded scripts or publish/share the deck without authorization.
