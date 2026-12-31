# Claude Panels

An extension for RSCode (and VS Code) that gives the Claude Code [mods](../mods) of this repo
places of their own in the editor. A mod can draw only inside Claude's panel, which is narrow.

## What it adds

- **Project map**, an editor tab: `Cmd+K Shift+M`, or `Map` at the left of the status bar, where
  the folder has a `PLAN.md` with components. Press a card to unfold its tasks, twice to open it
  in `PLAN.md`. With a Claude session running it shows who is working where.
- **Status bar**, at the right: `CTX`, `5H`, `WEEK` and the session's cost, amber from 70% and red
  from 90%, and `A 2  T 1` while agents or background tasks run. Hovering any of them shows one
  card: a bar and the numbers for context, each plan limit with when it resets, the cost, the last
  turn, and the agents and tasks running. Right-click the bar to hide any of them. Without a session only the two plan limits stay, as last read.
- **Status bar layout**: at the left the branch │ problems │ `+ Claude` and `Map` │ other extensions;
  at the right the session colour │ the figures and cost │ everything else. The dim bars are items of
  their own, hidden like any other; the positions are `PLACE` in `src/core/status.ts`.
- **New Claude session**, a tab: `+ Claude` at the left of the status bar opens Claude Code's `Open in New Tab`. Each press is
  one more session, among the file tabs. Claude Code's own ✳ button at the right of the tab bar is taken out
  of its manifest when RSCode starts (RSCode cannot hide toolbar buttons); after a Claude update that
  takes one reload, which a prompt offers.
- **Projects**, in every empty window: the folders RSCode windows have had open, newest first, then
  the repositories in the clone folder (`bootstrap.sh github-clone`, else `~/Projects`) by group. Type to
  filter, arrows to move, Enter opens (Cmd+Enter in a new window), Cmd+Backspace forgets a recent one,
  Cmd+O picks another folder. `Workbench: Open Projects` (Cmd+Alt+P) opens it anywhere. RSCode keeps its
  own recent list from extensions, so each window with a folder adds it to
  `~/.cache/workbench/rscode/projects.json`.

- **A colour for each window**: the title and status bar take a tint of the project's own colour, given out
  when the folder is first opened and the same from then on; the first nine projects all differ. RSCode
  can only do this through the folder's `.vscode/settings.json`, so that file is written, and hidden from
  git in `.git/info/exclude`. Left alone: a folder whose settings file git tracks, one with a title bar
  colour of its own, and a window of several folders. The colours are in
  `~/.cache/workbench/rscode/colours.json`: change a name there and reload the window for another.

- **Images as pictures**: Claude Code opens a file outside the window's folder, such as a screenshot in a
  temporary folder, as text, and counts on the editor to refuse a binary one. RSCode does not refuse, so an
  image that opens as text is swapped for the Media Preview extension's picture (`bootstrap.sh apps`
  installs it). SVG stays text.

The command is `Claude: Open Project Map`; in Claude, `/map` opens the same tab. `Cmd+K M` is the
editor's own (change language), so the map has Shift.

There is no git graph here: the [Git Graph](https://open-vsx.org/extension/mhutchie/git-graph)
extension does that, and the git-graph mod is off in an editor.

## Build and install

```bash
bash ~/.workbench/claude/rscode-panels/build.sh
rscode --install-extension ~/.workbench/claude/rscode-panels/dist/workbench-panels.vsix --force
```

Then run `Developer: Reload Window`. `bootstrap.sh rscode` does both commands. The build needs only
`bun`, from PATH or the one inside RSCode, and no network.

```bash
cd ~/.workbench/claude/rscode-panels && /Applications/RSCode.app/Contents/Resources/bun test
shellcheck build.sh
```

## Where the data comes from

The drawing and the plan's reading are the mods' own files, taken in when the extension is built
([src/core/mods.ts](src/core/mods.ts) lists them): after changing a mod, build and install again.

The map of a project at rest is read straight from the folder. What a session is doing comes
from small files in `~/.cache/workbench/rscode/`, a folder only you can read:

| File | Written by | Says |
|---|---|---|
| `companion.json` | this extension, every half minute | the extension is here: the mods leave Claude's panel to the chat |
| `<session>.band.json` | status-band | usage, agents, background tasks, the session's colour |
| `<session>.map.json` | agent-map | what was touched, and where each agent is |
| `colours.json` | this extension, or you | each project's window colour |
| `open.json` | agent-map | open the map, in the window that has this folder |

A session whose file is over a minute old has ended; files over a day old are deleted. With several
sessions in one folder, the one that started last is shown.

## Safety

- Git is run only to read: the project's files, and whether it tracks or ignores `.vscode/settings.json`; with a list of arguments and never through a shell.
- The page can ask for one thing, to open `PLAN.md` at a component, and every message is checked.
- The page loads one script and one stylesheet from the extension and nothing else.
- It does not run in a folder you have not trusted.

## Limits

- Uninstalled or disabled, the extension stops writing `companion.json`, and the mods draw in Claude's panel again within two minutes.
- One map per window. With several folders open, it is of the folder of the file being edited.

## Layout

```
src/extension.ts   starts everything
src/host/          the parts that use the editor's API: the map's tab, the status bar, image tabs
src/core/          the rest of the host, free of it: session files, messages, status text
src/webview/       the map's page and its stylesheet
scripts/           writes the VSIX manifest
tests/             bun test
build.sh           dist/ and the .vsix
```
