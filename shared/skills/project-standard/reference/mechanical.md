# Mechanical parts: layout, models and share.json

For a part of kind `mechanical` (FreeCAD): an enclosure, a bracket, a jig. The commands are in `standard.md` 4.10; this file is
how to lay the part out so that they work, and every key of `share.json`.

## Layout

```
mechanical/
  README.md CHANGELOG.md VERSION   VERSION is made by the first bump
  enclosure/                the models of this project (any name): enclosure/<project>-enclosure[-<build>].FCStd
  models/                   bought parts to put into the models (connectors, sensors, boards)
    downloaded/             ignored by git: models whose licence does not allow passing them on
  scripts/                  the project's own scripts, such as the one that draws the models
  checks/                   the results of checks worth keeping (interference, wall thickness), as text
  share.json                what make <part>-print and <part>-share make
  outputs/                  ignored by git
    share/                  send this folder: <name>-drawings.pdf, stl/, step/, step/parts/, images/
    build/                  make <part>-build: every top-level body and group, which the Release attaches
    work/                   logs, meshes, draw/
```

- File and folder names are lowercase with hyphens, say what the thing is and carry no version or date (git and `VERSION` do).
  A file for one build only starts with that build's name: `ti-pm-duct.stl`.
- In the FreeCAD tree, numbered groups (`01 Base`, `02 Lid`, ... as `App::Part`) hold the parts that are hidden together: a
  part to make, its screws and its gasket each have a label of their own (`Lid`, `LidScrews`, `LidGasket`). The front looks to
  -Y and up is +Z: the pictures and the drawings rely on it.
- A bought part goes into the model as a plain shape with the maker's part number in its label. `docs/<part>/parts.md` says for
  each where the model comes from and whether its size was measured, taken from a drawing or guessed.
- **Licences.** Most sites and makers let you use a model but not hand it on. Such a file stays in `models/downloaded/`, and
  `"plain"` below replaces its shape in every STEP file that leaves the project. The `.FCStd` itself holds the exact shape, and
  `make <part>-build` and the GitHub Release carry it: keep those inside when a licence says so.
- Two builds that differ in a few parts are two models with the same first part of the name. A part they share must be the same
  in both: `print` stops when it is not.

## Drawn by a script

A model drawn by a script is changed in the script, never by hand. In `make/project.mk`:

```make
mechanical_DRAW := bash mechanical/scripts/draw-enclosure.sh
```

This declares `make mechanical-draw`. It runs the command from the project root with `PART` and `OUT` (`<dir>/outputs/work/draw`)
set. The script draws into `$OUT` and checks there; look at the result before copying it over the model.

## share.json

Everything is optional. Without the file, `make <part>-share` still makes the whole unit as STEP, ten outside pictures and a
drawing set with a cover, the outside dimensions and all sides. A small one:

```json
{
  "title": "Weather station enclosure",
  "print": { "Base": "base", "Lid": "lid" },
  "body": ["Base", "Lid"],
  "plain": { "SHT40_*": "box", "MainBoard": "boxes" },
  "views": [
    { "name": "lid-off", "from": "front", "hide": ["Lid", "LidScrews"] },
    { "name": "exploded", "from": "side", "move": { "Lid": -120, "LidScrews": -150 } }
  ]
}
```

Names are labels of parts or of groups in the model, `*` stands for any text, and capitals count.

| Key | Meaning |
|---|---|
| `builds` | `{ "name": "enclosure/x.FCStd" }`. Without it: every `.FCStd` outside `models/`, named by what the file names do not share |
| `name` | start of the file names of the STEP and the PDF (default `<project>-<part>`) |
| `title`, `subtitle`, `summary`, `status` | cover and page foot; `summary` is a text or a list of paragraphs, `status` such as `Draft, not tested` |
| `facts` | `[["Seal target", "IP65"], ...]`: more lines in the cover's table |
| `cover` | the view on the cover (default `front-left`) |
| `print` | `{ "Label": "file-name" }`: printed parts, each as STL and exact STEP |
| `make` | the same for parts made another way (cut, bent, machined): STEP only |
| `body` | the parts that are the body: its size is given next to the overall one |
| `plain` | `{ "Label": how }`, for bought parts in the shared STEP: `box`, `boxes` (one per solid, for a board), `cylinder-x`, `-y`, `-z` |
| `leave_out` | scenery (a pole, a wall, a panel): not in the STEP, and in a picture only with `"scene": true` |
| `same_outside` | `true` when the builds look the same outside: those pictures are made once |
| `flat_hide` | hidden in the flat outside pictures, and so not in the outside dimensions (antennas) |
| `solid` | `{ "Lid": "#d9dce1" }`: a part that is see-through in the model but solid in the pictures |
| `views` | more pictures, below |
| `sheets` | more drawing sheets, below. Without it each extra view gets a sheet |
| `tables`, `parts_note` | under the list of parts to make: `[{ "widths": [180, 60, 420], "rows": [["Screw", "Count", "Where"], ...] }]` and a text |
| `dimensions_note`, `sides_note` | the line under the title of those sheets |

A view: `name` and `from` (`front`, `back`, `left`, `right`, `top`, `underside`, `front-left`, `front-right`, `back-left`, `below`,
`side`, `cut`, or a direction `[x, y, z]` to the camera), and as needed `hide`, `only` (lists), `move` (`{ "Lid": -120 }` along Y,
or `[x, y, z]`; the last line that fits counts), `cut` (`["x", 54]`: everything beyond x = 54 goes, so look from +x, as `cut` does),
`see_through`, `scene`, `outside` (puts the picture with the outside ones).

A sheet: `title`, `sub`, `pictures`, `columns`, `text`, and with one picture `notes`: `["l" or "r", target, "Title|detail"]`, a label
left or right of it. A picture: `view`, `build` (default the first), `caption`, `text`, `dims`:
`[target, target, "h" or "v", offset, "60"]`. A target is a label (the middle of the part), `["Lid", 1, 0.5, 0.5]` (a place in its
box, 0 to 1 along x, y and z) or a point `[x, y, z]` in the model.

A name that is in no model, a view that shows nothing and a note to a part that is not in the picture stop the command with a
message. A file renamed in `share.json` leaves its old copy in `outputs/share`: `make <part>-clean` first.

## Before sending

Look at every page of the PDF and at the pictures. The commands check that the models are complete and closed, not that the
design is right: a drawing set of a part that was never printed says so in `status`.
