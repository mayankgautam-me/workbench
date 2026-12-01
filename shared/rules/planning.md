# Planning and project map format

## Projects with a PLAN.md

- A `PLAN.md` at the project root lists the project's components and their tasks; Agent Pod and the Claude Project Map use it to visualise progress.
- `PLAN.md` comes first, without my asking. Before writing any code or files for a piece of work, put the work into `PLAN.md`: its tasks as `- [ ]` under the right component, a new component with its `files:` globs where the work is a new part of the project, and globs for any new files. Only then start, so the project map shows the work while it happens.
- Then mark as the work goes: `- [~]` on the task being worked on right now, `- [x]` the moment it is finished and checked, one task at a time. Not all at the end.
- `- [~]` means being worked on now, by me or by you in this turn. Before ending a turn, look at every `- [~]` in the file: one whose work is finished becomes `- [x]`, one that is waiting on me or put aside goes back to `- [ ]` (say what it waits on in the task line), and only work that really continues in the next turn stays `- [~]`. The map shows these as in progress, so a stale one reads as work that is not happening.
- A change is not finished until `PLAN.md` matches it: work that grew beyond the tasks written first gets its tasks added as soon as that is clear.
- If a task cannot be done, mark it `- [!]` and say why in the task line.
- Change only the marks of the tasks being worked on. Add a task or a component only when the work is not covered by an existing one, and ask before removing any.
- Keep the file in the format the map reads. Anything else is ignored by the map, so a component written another way silently disappears from it:
  - A component is a heading `## Name {#id}`, the id made of letters, digits, `-` and `_` and unique in the file. A `##` heading without `{#id}`, such as `## decisions`, is not drawn.
  - Under it, one per line and not as list items: `tech: ...`, `files: [glob, glob]`, `needs: [id, id]` (drawn as arrows from what it depends on), `links: [id]` (a looser relation, kept in the file but not drawn), `kind: ...`.
  - Tasks are list items directly under the component: `- [ ] text {#task-id}`, with `[~]` in progress, `[x]` done, `[!]` blocked.
  - `files:` globs are relative to the project root, `**` for any depth. The first component that claims a file gets it; a file no component claims shows on an "Unplanned files" card.
- Keep it true to the project while working, in the same change as the work:
  - A new file or folder that no glob covers: add it to the right component's `files:`, or add a component for it.
  - A file or folder renamed, moved or deleted: fix the globs that named it.
  - A component added, renamed or removed: fix every `needs:` and `links:` that names its id, and never leave one pointing at an id that does not exist.
  - A new dependency between components: add it to `needs:`.
- When I ask for a `PLAN.md` in a project that has none, write it in this format from the project's real structure: one component per part I would name when describing the project, usually 4 to 12, each with globs that together cover the tracked files.
- Check the plan format and dependency IDs after changes; fix errors and review stale or unmatched globs. Claude’s Project Map can validate via its own commands.
- If a `PLAN.md` exists but is not in this format, say so and ask before rewriting it.
- Once I approve a plan, the first step of carrying it out is to put it in `PLAN.md`:
  - Where the project has one: add the plan's steps as `- [ ]` tasks under the components they touch, a new component only where none fits, and new files' globs as above.
  - Where it has none: create it in this format from the project's real structure, with the approved plan's steps as the tasks.
  - Then work through those tasks, marking them as above. The plan-mode write-up itself stays where plan mode keeps it; `PLAN.md` holds the components and tasks, not the prose.
