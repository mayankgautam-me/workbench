#!/usr/bin/env bats
# Kind mechanical (FreeCAD through freecadcmd). freecadcmd is a stub that runs the kind's own FreeCAD script with
# python3 against a fake FreeCAD module (FreeCAD, Import, Mesh), so the script's logic runs without FreeCAD: a model
# file's text says what the fake document holds (BROKEN: a feature that fails to recompute, HIDDEN: a hidden body,
# CORRUPT: it does not open). Models are committed as Git LFS pointers where a test needs git.

load helpers

setup() {
  std_setup_env
  stub_gh
  R="$(cd "$BATS_TEST_TMPDIR" && pwd -P)"
  P="$R/proj"
  command -v python3 >/dev/null || skip "python3 is not installed"
  fake_freecad
  stub_cmd freecadcmd 'printf "%s\n" "$@" >>"$STUB_LOG/freecadcmd.argv"
[ "${1:-}" = --version ] && { echo "FreeCAD 1.0.2 Revision: 39319 (Git)"; exit 0; }
PYTHONPATH="'"$R"'/fakefc" exec python3 "$1"'
}

fake_freecad() {
  mkdir -p "$R/fakefc"
  cat >"$R/fakefc/FreeCAD.py" <<'EOF'
class Shape:
    def __init__(self, null=False):
        self.null = null
        self.Volume, self.Faces, self.Placement = 1000, [1], None
    def isNull(self):
        return self.null
    def copy(self):
        return self
class Obj:
    def __init__(self, label, type_id, derived=(), visible=True):
        self.Label, self.TypeId, self._d, self.Visibility = label, type_id, derived, visible
        self.State, self.Shape, self.InList = [], Shape(), []
    def isDerivedFrom(self, t):
        return t in self._d
    def isValid(self):
        return "Invalid" not in self.State
    def getGlobalPlacement(self):
        return None
class Doc:
    def __init__(self, name, objs):
        self.Name, self.Objects = name, objs
    def recompute(self):
        pass
def openDocument(path):
    text = open(path).read()
    if text.startswith("version https://git-lfs") or "CORRUPT" in text:
        raise Exception("not a FreeCAD document")
    body = Obj("Body", "PartDesign::Body")
    pad = Obj("Pad", "PartDesign::Pad", ("Part::Feature",))
    pad.InList = [body]
    objs = [body, pad]
    if "HIDDEN" in text:
        objs.append(Obj("Spare Body", "PartDesign::Body", visible=False))
        objs.append(Obj("Bracket", "Part::Box", ("Part::Feature",)))
    if "BIGGER" in text:
        body.Shape.Volume = 2000
    if "BROKEN" in text:
        pad.State = ["Touched", "Invalid"]
    return Doc(path, objs)
def closeDocument(name):
    pass
EOF
  printf 'def export(objs, path):\n    open(path, "w").write("STEP " + ",".join(o.Label for o in objs) + "\\n")\n' >"$R/fakefc/Import.py"
  printf 'def export(objs, path):\n    open(path, "w").write("STL " + ",".join(o.Label for o in objs) + "\\n")\n' >"$R/fakefc/Mesh.py"
  cat >"$R/fakefc/MeshPart.py" <<'EOF'
class Mesh:
    class BoundBox:
        XLength, YLength, ZLength = 10, 20, 30
    def isSolid(self):
        return True
    def write(self, path):
        open(path, "w").write("STL\n")
def meshFromShape(**k):
    return Mesh()
EOF
}

# meproject 'more project.mk lines'
meproject() {
  mkproject "$P" "PROJECT := demo
PARTS := mechanical:mechanical
$1"
  cp -R "$STD_TEMPLATES/kinds/mechanical.mk" "$STD_TEMPLATES/kinds/mechanical" "$P/make/kinds/"
  cd "$P"
  git init -q -b main .
  printf '*.FCStd filter=lfs diff=lfs merge=lfs -text\n' >.gitattributes
  mkdir -p mechanical/parts
}

models() {
  echo model >mechanical/Enclosure.FCStd
  echo HIDDEN >mechanical/parts/Lid.FCStd
  echo 3 >mechanical/VERSION
}

@test "mechanical check opens and recomputes every model, subfolders too, through freecadcmd" {
  meproject
  models
  run make mechanical-check
  [ "$status" -eq 0 ]
  [[ "$output" == *"ok    Enclosure.FCStd: 2 objects recompute cleanly"* ]]
  [[ "$output" == *"ok    Lid.FCStd: 4 objects recompute cleanly"* ]]
  [[ "$output" == *"mechanical: every model opens and recomputes"* ]]
  [[ "$(cat "$STUB_LOG/freecadcmd.argv")" == *"std_fc.py"* ]]
}

@test "mechanical check fails on a model that does not recompute or does not open" {
  meproject
  models
  echo BROKEN >mechanical/Enclosure.FCStd
  echo CORRUPT >mechanical/parts/Lid.FCStd
  run make mechanical-check
  [ "$status" -ne 0 ]
  [[ "$output" == *"miss  Enclosure.FCStd: recompute errors in Pad"* ]]
  [[ "$output" == *"miss  Lid.FCStd: does not open in FreeCAD"* ]]
  [[ "$output" == *"FreeCAD check failed"* ]]
}

@test "mechanical build exports each visible top-level body and part to STEP and STL, not its features or hidden bodies" {
  meproject
  models
  run make mechanical-build
  [ "$status" -eq 0 ]
  [ "$(cat mechanical/outputs/build/Enclosure-Body.step)" = "STEP Body" ]
  [ "$(cat mechanical/outputs/build/Enclosure-Body.stl)" = "STL Body" ]
  [ -f mechanical/outputs/build/Lid-Bracket.step ] && [ -f mechanical/outputs/build/Lid-Body.stl ]
  [ ! -e mechanical/outputs/build/Enclosure-Pad.step ]
  [ ! -e mechanical/outputs/build/Lid-Spare_Body.step ]
  [[ "$output" == *"mechanical: 6 files in mechanical/outputs/build"* ]]
}

@test "mechanical: a freecadcmd that does not run the script is an error, not a pass" {
  meproject
  models
  stub_cmd freecadcmd 'exit 0'
  run make mechanical-check
  [ "$status" -ne 0 ]
  [[ "$output" == *"freecadcmd did not finish the script"* ]]
}

@test "mechanical check: a model committed as a plain blob, an LFS pointer not pulled and a missing LFS line fail" {
  meproject
  models
  git add -A && git commit -q -m models
  printf 'version https://git-lfs.github.com/spec/v1\noid sha256:%064d\nsize 9\n' 0 >mechanical/parts/Lid.FCStd
  printf '' >.gitattributes
  echo model >mechanical/Base.FCStd
  run make mechanical-check
  [ "$status" -ne 0 ]
  [[ "$output" == *"Enclosure.FCStd is committed as a plain blob, not through Git LFS"* ]]
  [[ "$output" == *"parts/Lid.FCStd is an LFS pointer, not the model: git lfs pull"* ]]
  [[ "$output" == *"Base.FCStd is not covered by a Git LFS line in .gitattributes"* ]]
  [ ! -f "$STUB_LOG/freecadcmd.argv" ]
}

@test "mechanical: a part not started yet (no .FCStd): check and build skip, release refuses" {
  meproject
  for v in check build; do
    run make "mechanical-$v"
    [ "$status" -eq 0 ]
    [[ "$output" == *"> mechanical: not started yet (no *.FCStd or */*.FCStd in mechanical): $v skipped"* ]]
  done
  run make mechanical-release-assets
  [ "$status" -ne 0 ]
  [[ "$output" == *"nothing to release"* ]]
  [ ! -f "$STUB_LOG/freecadcmd.argv" ]
}

@test "mechanical release-assets: STEP, STL and the models in release/<rev> with SHA256SUMS; version from VERSION" {
  meproject
  models
  run make mechanical-release-assets
  [ "$status" -eq 0 ]
  for f in Enclosure-Body.step Enclosure-Body.stl Lid-Body.step Lid-Bracket.stl Enclosure.FCStd Lid.FCStd SHA256SUMS; do
    [ -f "mechanical/release/3/$f" ] || { echo "missing $f"; false; }
  done
  run make mechanical-version
  [ "$output" = "mechanical 3" ]
}

@test "mechanical doctor: finds freecadcmd and its version, or says how to install it" {
  meproject
  models
  run make mechanical-doctor
  [[ "$output" == *"freecadcmd $STUBS/freecadcmd (FreeCAD 1.0.2)"* ]]
  rm "$STUBS/freecadcmd"
  run make mechanical-doctor FREECAD_APP_PATHS=/nonexistent
  [ "$status" -ne 0 ]
  [[ "$output" == *"freecadcmd not found: brew install --cask freecad"* ]]
  run make mechanical-check FREECAD_APP_PATHS=/nonexistent
  [ "$status" -ne 0 ]
  [[ "$output" == *"freecadcmd not found"* ]]
}

@test "1.21: mechanical has no release command any more (github-release is the one), and distclean does what clean does" {
  meproject
  models
  run make mechanical-release
  [ "$status" -ne 0 ]
  [[ "$output" == *"No rule to make target"* ]] || false
  mkdir -p mechanical/outputs
  run make mechanical-distclean
  [ "$status" -eq 0 ]
  [ ! -d mechanical/outputs ]
  [ -f mechanical/Enclosure.FCStd ]
}

# --- print, share and draw (1.23) -----------------------------------------------------------------

# share_tools: FreeCAD's window program beside freecadcmd and uv, as stubs. The first one does what step.py leaves behind.
share_tools() {
  stub_cmd freecad 'printf "%s %s %s\n" "$STD_MECH_BUILD" "$FREECAD_USER_HOME" "$(basename "$1")" >>"$STUB_LOG/freecad.runs"
printf "%s\n" "$STD_MECH_BUILDS" >"$STUB_LOG/builds.json"
[ -z "${STUB_GUI_FAILS:-}" ] || exit 0
mkdir -p "$STD_MECH_OUT/work/mesh/$STD_MECH_BUILD"
printf "[\"Body\"]" >"$STD_MECH_OUT/work/mesh/$STD_MECH_BUILD/made.json"
echo "done $STD_MECH_BUILD.step" >"$STD_MECH_OUT/work/logs/step-$STD_MECH_BUILD.txt"'
  stub_cmd uv '[ "${1:-}" = --version ] && [ -z "${STUB_UV_FAILS:-}" ] && exit 0
[ -z "${STUB_UV_FAILS:-}" ] || exit 1
for a; do last=$a; done; basename "$last" >>"$STUB_LOG/uv.runs"'
}

@test "1.23: print writes an STL per part of the print list, shared parts once, and only those" {
  meproject
  mkdir -p mechanical/enclosure mechanical/models
  echo model >mechanical/enclosure/box-in.FCStd
  echo model >mechanical/enclosure/box-out.FCStd
  echo CORRUPT >mechanical/models/Bought.FCStd
  echo '{"print": {"Body": "shell"}}' >mechanical/share.json
  run make mechanical-print
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"ok    shell.stl"*"10 x 30 x 20 mm"* ]] || false
  [ "$(cd mechanical/outputs/share && find . -type f)" = ./stl/shell.stl ]
  python3 -c 'import json; r = json.load(open("mechanical/outputs/work/print.json")); assert r[0]["builds"] == ["in", "out"], r'
}

@test "1.23: print fails without a list, for a name in no model, for a part that differs between builds, and when FreeCAD does not run it" {
  meproject
  mkdir -p mechanical/enclosure
  echo model >mechanical/enclosure/box-in.FCStd
  run make mechanical-print
  [ "$status" -ne 0 ]
  [[ "$output" == *'name the printed parts in mechanical/share.json: { "print":'* ]] || false
  echo '{"print": {"Body": "shell", "Lib": "lid"}}' >mechanical/share.json
  run make mechanical-print
  [ "$status" -ne 0 ]
  [[ "$output" == *"miss  in share.json but in no model: Lib"* ]] || false
  echo BIGGER >mechanical/enclosure/box-out.FCStd
  echo '{"print": {"Body": "shell"}}' >mechanical/share.json
  run make mechanical-print
  [ "$status" -ne 0 ]
  [[ "$output" == *"Body is not the same in in and out"* ]] || false
  stub_cmd freecadcmd 'exit 0'
  run make mechanical-print
  [ "$status" -ne 0 ]
  [[ "$output" == *"freecadcmd did not finish"* ]] || false
  echo '{"print": ' >mechanical/share.json
  run make mechanical-print
  [ "$status" -ne 0 ]
  [[ "$output" == *"share.json is not valid JSON"* ]] || false
}

@test "1.23: share works without a share.json: STEP, then the pictures, then the drawings, and says there are no STL files" {
  meproject
  models
  rm -r mechanical/parts
  share_tools
  run make mechanical-share
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"warn"*"no printed parts in mechanical/share.json: no STL files"* ]] || false
  [[ "$output" == *"mechanical/outputs/share is ready to send"* ]] || false
  [ "$(cat "$STUB_LOG/uv.runs" | tr '\n' ' ')" = "images.py drawings.py " ]
  [ "$(wc -l <"$STUB_LOG/freecad.runs" | tr -d ' ')" = 1 ]
}

@test "1.23: share runs each build with a FreeCAD settings folder of its own; share.json can name the builds" {
  meproject
  models
  share_tools
  echo '{"builds": {"a": "Enclosure.FCStd", "b": "parts/Lid.FCStd"}, "print": {"Body": "shell"}}' >mechanical/share.json
  run make mechanical-share
  echo "$output"
  [ "$status" -eq 0 ]
  [ -f mechanical/outputs/share/stl/shell.stl ]
  [ "$(sort "$STUB_LOG/freecad.runs" | sed 's/ .*work/ work/' | tr '\n' ';')" = "a work/freecad-a step.py;b work/freecad-b step.py;" ]
  echo '{"builds": {"a": "Gone.FCStd"}}' >mechanical/share.json
  run make mechanical-share
  [ "$status" -ne 0 ]
  [[ "$output" == *"share.json names a model that is not there"*"Gone.FCStd"* ]] || false
}

@test "1.23: share fails when FreeCAD did not finish, even after a good run, when a part is not there, and when uv does not run" {
  meproject
  models
  share_tools
  run make mechanical-share
  [ "$status" -eq 0 ]
  STUB_GUI_FAILS=1 run make mechanical-share
  [ "$status" -ne 0 ]
  [[ "$output" == *"miss  Enclosure: not finished"* ]] || false
  echo '{"make": {"Bracket": "bracket"}}' >mechanical/share.json
  run make mechanical-share
  [ "$status" -ne 0 ]
  [[ "$output" == *"not visible in any model: Bracket"* ]] || false
  STUB_UV_FAILS=1 run make mechanical-share
  [ "$status" -ne 0 ]
  [[ "$output" == *"uv does not run here"* ]] || false
}

@test "1.23: draw is there only with _DRAW, and gets PART and OUT; a part not started skips print and share" {
  meproject
  run make mechanical-draw
  [ "$status" -ne 0 ]
  for v in print share; do
    run make "mechanical-$v"
    [ "$status" -eq 0 ]
    [[ "$output" == *"not started yet"*"$v skipped"* ]] || false
  done
  meproject 'mechanical_DRAW = echo "$$PART $$OUT"'
  run make mechanical-draw
  [ "$status" -eq 0 ]
  [ "$output" = "mechanical $P/mechanical/outputs/work/draw" ]
  [ -d mechanical/outputs/work/draw ]
}
