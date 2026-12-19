# Claude Panels

An extension for RSCode (and VS Code) that gives the Claude Code [mods](../mods) of this repo
places of their own in the editor. A mod can draw only inside Claude's panel, which is narrow.

## What it adds

- **Git graph**, an editor tab: `Cmd+K G`, or `Graph` at the left of the status bar.
  Branch filter, remote branches, tags and worktrees on or off, find, fetch, pull and push.
  Press a commit for its message, its files (press one for a diff) and every action the mod
  offers. An action shows its exact git command and waits for a yes. Up and down move, Enter
  opens, Escape closes, `/` finds. It reads the repository again when it changes.
- **Project map**, an editor tab: `Cmd+K Shift+M`, or `Map` at the left of the status bar, where
  the folder has a `PLAN.md` with components. Press a card to unfold its tasks, twice to open it
  in `PLAN.md`. With a Claude session running it shows who is working where.
- **Status bar**, at the right: `CTX`, `5H`, `WEEK` and the session's cost, amber from 70% and red
  from 90%, and `A 2  T 1` while agents or background tasks run. Hover for the details; right-click
  the bar to hide any of them. Without a session only the two plan limits stay, as last read.

The commands are `Claude: Open Git Graph` and `Claude: Open Project Map`. In Claude, `/graph` and
`/map` open the same tabs. `Cmd+K M` is the editor's own (change language), so the map has Shift.

## Build and install

```bash
bash ~/.workbench/claude/rscode-panels/build.sh
rscode --install-extension ~/.workbench/claude/rscode-panels/dist/workbench-panels.vsix --force
```

Then run `Developer: Reload Window`. `bootstrap.sh rscode` does both commands. The build needs only
`bun`, from PATH or the one inside RSCode, and no network.

```bash
cd ~/.workbench/claude/rscode-panels && /Applications/RSCode.app/Contents/MacOS/bun test
shellcheck build.sh
```

## Where the data comes from

The drawing and the git logic are the mods' own files, taken in when the extension is built
([src/core/mods.ts](src/core/mods.ts) lists them): after changing a mod, build and install again.

The git graph and the static map are read straight from the folder. What a session is doing comes
from small files in `~/.cache/workbench/rscode/`, a folder only you can read:

| File | Written by | Says |
|---|---|---|
| `companion.json` | this extension, every half minute | the extension is here: the mods leave Claude's panel to the chat |
| `<session>.band.json` | status-band | usage, agents, background tasks, the session's colour |
| `<session>.map.json` | agent-map | what was touched, and where each agent is |
| `open.json` | git-graph, agent-map | open this tab, in the window that has this folder |

A session whose file is over a minute old has ended; files over a day old are deleted. With several
sessions in one folder, the one that started last is shown.

## Safety

- Git is run with a list of arguments, never through a shell. A page only names an action, a target
  and a typed name; the extension reads the repository again, works the command out itself, and
  runs nothing if the target has moved or the command would differ from the one confirmed.
- The pages load one script and one stylesheet from the extension and nothing else.
- It does not run in a folder you have not trusted.

## Limits

- Uninstalled or disabled, the extension stops writing `companion.json`, and the mods draw in Claude's panel again within two minutes.
- One graph and one map per window. With several folders open, the graph is of the folder of the
  file being edited.
- A merge lists its files against its first parent. A renamed file shows as one removed and one added.
- Git must be able to sign in by itself: a fetch or push that would ask for a password fails.
- A file that is not text shows as `(a binary file)` in a diff.

## Layout

```
src/extension.ts   starts everything
src/host/          the parts that use the editor's API: the two tabs, the status bar
src/core/          the rest of the host, free of it: git, session files, messages, status text
src/webview/       the two pages and their stylesheet
scripts/           writes the VSIX manifest
tests/             bun test; git.test.ts works on a throwaway repository
build.sh           dist/ and the .vsix
```
