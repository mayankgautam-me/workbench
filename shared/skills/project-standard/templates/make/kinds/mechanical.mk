# project-standard v1.26 (managed: refresh with the project-standard skill, put project changes in make/local.mk)
#
# Kind mechanical: FreeCAD models (*.FCStd, in Git LFS), driven headless by freecadcmd.
#
# make/project.mk declares it as   <name>:mechanical[:<dir>]   (dir usually mechanical). check opens every *.FCStd
# of the part folder (subfolders too) and recomputes it; build exports each visible body or part (a PartDesign Body,
# an App::Part, or a top-level Part shape) to STEP and STL in <dir>/outputs/build/<file>-<label>.step|.stl. print writes the
# STL of the printed parts only, share everything to send to others (STL, STEP with the bought parts as plain blocks, pictures,
# a PDF drawing set) into <dir>/outputs/share/; <dir>/share.json says which parts and views (reference/standard.md 4.10).
# Logs and meshes go to <dir>/outputs/work/. Their scripts are make/kinds/mechanical/. The revision is <dir>/VERSION; a
# release's files go to <dir>/release/<rev>/.
# Part setting: <part>_DRAW, the command that draws the models from a script. It declares <part>-draw, which runs it from the
# project root with PART and OUT (<dir>/outputs/work/draw) in its environment.
# Global settings: FREECADCMD (found when unset: freecadcmd or FreeCADCmd on PATH, else FreeCAD.app's, as the Homebrew
# cask freecad installs it), FREECAD (its window program, which share needs for the colours: found beside freecadcmd).

FREECADCMD ?=
FREECAD ?=
FREECAD_APP_PATHS ?= /Applications/FreeCAD.app/Contents/Resources/bin/freecadcmd /Applications/FreeCAD.app/Contents/Resources/bin/FreeCADCmd /Applications/FreeCAD.app/Contents/MacOS/FreeCADCmd

# The FreeCAD side, run by freecadcmd as a script file: STD_FC_MODE check (open and recompute) or build (also export),
# STD_FC_FILES the .FCStd files (one per line), STD_FC_OUT the outputs folder, STD_FC_RESULT the file it writes its
# exit status to (freecadcmd does not always pass a script's status on).
define MECH_FC_PY
import os, re, sys
import FreeCAD
mode = os.environ["STD_FC_MODE"]
out = os.environ.get("STD_FC_OUT", "")
rc = 0
def say(s):
    sys.stdout.write(s + "\n")
    sys.stdout.flush()
def safe(s):
    return re.sub(r"[^A-Za-z0-9_.-]+", "_", s).strip("_") or "part"
def broken(o):
    st = list(getattr(o, "State", []))
    return "Invalid" in st or "Error" in st or (hasattr(o, "isValid") and not o.isValid())
CONTAINERS = ("PartDesign::Body", "App::Part")
def solid(o):
    if o.TypeId in CONTAINERS:
        return True
    return o.isDerivedFrom("Part::Feature") and not o.Shape.isNull()
def top(o):
    for p in o.InList:
        if p.TypeId in CONTAINERS or p.isDerivedFrom("Part::Feature"):
            return False
    return True
for path in [p for p in os.environ["STD_FC_FILES"].split("\n") if p]:
    base = os.path.splitext(os.path.basename(path))[0]
    try:
        doc = FreeCAD.openDocument(path)
    except Exception as e:
        say("  miss  %s: does not open in FreeCAD: %s" % (os.path.basename(path), e))
        rc = 1
        continue
    doc.recompute()
    bad = [o.Label for o in doc.Objects if broken(o)]
    if bad:
        say("  miss  %s: recompute errors in %s" % (os.path.basename(path), ", ".join(bad)))
        rc = 1
    else:
        say("  ok    %s: %d objects recompute cleanly" % (os.path.basename(path), len(doc.Objects)))
    if mode == "build" and not bad:
        import Import, Mesh
        parts = [o for o in doc.Objects if solid(o) and top(o) and getattr(o, "Visibility", True)]
        if not parts:
            say("  miss  %s: no visible body or part to export" % os.path.basename(path))
            rc = 1
        for o in parts:
            stem = os.path.join(out, "%s-%s" % (safe(base), safe(o.Label)))
            try:
                Import.export([o], stem + ".step")
                Mesh.export([o], stem + ".stl")
                say("  ok    %s.step and .stl" % os.path.basename(stem))
            except Exception as e:
                say("  miss  %s: export failed: %s" % (o.Label, e))
                rc = 1
    FreeCAD.closeDocument(doc.Name)
with open(os.environ["STD_FC_RESULT"], "w") as f:
    f.write("%d\n" % rc)
sys.stdout.flush()
os._exit(rc)
endef
export MECH_FC_PY

# --- helpers (shell text expanded when a recipe runs; `$$` for the shell, no `#`) --------------

mech_sh = set -euo pipefail; \
  if [ -t 1 ] && [ -z "$${NO_COLOR:-}" ]; then c_ok=$$'\033[38;2;158;206;106m'; c_warn=$$'\033[38;2;224;175;104m'; c_err=$$'\033[38;2;247;118;142m'; c_info=$$'\033[38;2;122;162;247m'; c_0=$$'\033[0m'; else c_ok=; c_warn=; c_err=; c_info=; c_0=; fi; \
  problems=0; \
  say() { printf '%s>%s %s\n' "$$c_info" "$$c_0" "$$*"; }; \
  ok() { printf '  %sok%s    %s\n' "$$c_ok" "$$c_0" "$$*"; }; \
  hint() { case "$$*" in *"brew install"*) bash "$(CURDIR)/$(STD_BIN)/packages.sh" translate "$$*" 2>/dev/null || printf '%s' "$$*";; *) printf '%s' "$$*";; esac; }; \
  warn() { printf '  %swarn%s  %s\n' "$$c_warn" "$$c_0" "$$(hint "$$*")"; }; \
  bad() { printf '  %smiss%s  %s\n' "$$c_err" "$$c_0" "$$(hint "$$*")"; problems=$$((problems + 1)); }; \
  die() { printf '%serror%s %s\n' "$$c_err" "$$c_0" "$$(hint "$$*")" >&2; exit 1; }; \
  have() { command -v "$$1" >/dev/null 2>&1; };

# Sets fc to freecadcmd (empty when not found).
mech_fc = fc="$(FREECADCMD)"; \
  if [ -z "$$fc" ]; then for c in freecadcmd FreeCADCmd; do if have "$$c"; then fc=$$(command -v "$$c"); break; fi; done; fi; \
  if [ -z "$$fc" ]; then for c in $(FREECAD_APP_PATHS); do if [ -x "$$c" ]; then fc="$$c"; break; fi; done; fi;
mech_need_fc = $(mech_fc) [ -n "$$fc" ] || die "freecadcmd not found: brew install --cask freecad (or set FREECADCMD)";

# cd into the part; sets d, out and files (every .FCStd of the part, subfolders too, one per line).
mech_find = d="$(CURDIR)/$(2)"; out="$$d/outputs/build"; cd "$$d"; \
  files=$$(find "$$d" -type f -name '*.FCStd' -not -path "$$d/outputs/*" -not -path "$$d/release/*" | LC_ALL=C sort); \
  [ -n "$$files" ] || die "no .FCStd in $(2)";

# Git LFS: every tracked .FCStd is an LFS pointer in git and the real file in the work tree (pulled), every .FCStd
# is covered by an LFS line in .gitattributes. Outside a git repository nothing is checked.
mech_lfs = if git rev-parse --git-dir >/dev/null 2>&1; then pre=$$(git rev-parse --show-prefix); \
    while IFS= read -r f; do [ -n "$$f" ] || continue; \
      hdr=$$(git cat-file -p ":$$pre$$f" 2>/dev/null | head -c 64 | LC_ALL=C tr -d '\000' || true); \
      case "$$hdr" in "version https://git-lfs.github.com/spec/"*) ;; *) bad "$$f is committed as a plain blob, not through Git LFS: git rm --cached \"$$f\" && git add \"$$f\"";; esac; \
      case "$$(head -c 40 "$$f" 2>/dev/null | LC_ALL=C tr -d '\000' || true)" in "version https://git-lfs.github.com/spec/"*) bad "$$f is an LFS pointer, not the model: git lfs pull";; esac; \
    done < <(git ls-files -- '*.FCStd'); \
    while IFS= read -r f; do [ -n "$$f" ] || continue; \
      a=$$(git check-attr filter -- "$$f" | sed 's/.*: filter: //'); \
      [ "$$a" = lfs ] || bad "$$(basename "$$f") is not covered by a Git LFS line in .gitattributes (the line *.FCStd filter=lfs diff=lfs merge=lfs -text)"; \
    done < <(printf '%s\n' "$$files"); \
  else warn "$(2) is not in a git repository: Git LFS not checked"; fi;

# $(call mech_run,part,dir,mode): MECH_FC_PY through freecadcmd on the files, its status from STD_FC_RESULT.
mech_run = tmpd=$$(mktemp -d); trap 'rm -rf "$$tmpd"' EXIT; printf '%s\n' "$$MECH_FC_PY" > "$$tmpd/std_fc.py"; \
  export STD_FC_MODE=$(3) STD_FC_FILES="$$files" STD_FC_OUT="$$out" STD_FC_RESULT="$$tmpd/rc"; \
  "$$fc" "$$tmpd/std_fc.py" < /dev/null || true; \
  rc=$$(cat "$$tmpd/rc" 2>/dev/null || echo none); \
  [ "$$rc" != none ] || die "freecadcmd did not finish the script (run make $(1)-doctor)"; \
  [ "$$rc" = 0 ] || die "$(1): FreeCAD $(3) failed, above";

mech_check = $(mech_sh) $(call mech_find,$(1),$(2)) $(mech_need_fc) $(mech_lfs) \
  [ "$$problems" -eq 0 ] || die "$(1): $$problems Git LFS problem(s), above"; \
  say "$(1): open and recompute $$(printf '%s\n' "$$files" | grep -c .) model(s) with $$fc"; \
  $(call mech_run,$(1),$(2),check) ok "$(1): every model opens and recomputes"

mech_build = $(mech_sh) $(call mech_find,$(1),$(2)) $(mech_need_fc) mkdir -p "$$out"; \
  say "$(1): STEP and STL of every visible body and part into $(2)/outputs/build"; \
  $(call mech_run,$(1),$(2),build) ok "$(1): $$(find "$$out" -maxdepth 1 -type f \( -name '*.step' -o -name '*.stl' \) | grep -c .) files in $(2)/outputs/build"

# GitHub Release assets: every STEP and STL of outputs/build/ and the .FCStd sources.
mech_release_assets = $(mech_sh) $(call mech_find,$(1),$(2)) cd "$(CURDIR)"; \
  [ -n "$$(find "$$out" -maxdepth 1 -name '*.step' 2>/dev/null)" ] || die "no STEP files in $(2)/outputs/build: run make $(1)-build"; \
  od="$$out"; $(call std_rel_begin,$(1),mechanical,$(2)) \
  for f in "$$od"/*.step "$$od"/*.stl; do if [ -f "$$f" ]; then put "$$f"; fi; done; \
  printf '%s\n' "$$files" | while IFS= read -r f; do if [ -n "$$f" ]; then put "$$f"; fi; done; \
  $(std_rel_end)

# The builds to share, as JSON {name: file}: "builds" of share.json (paths from the part's folder), else every .FCStd outside
# models/, named by what their file names do not have in common (box-indoor.FCStd and box-outdoor.FCStd: indoor and outdoor).
define MECH_BUILDS_PY
import json, os, re, sys
d = os.environ["STD_MECH_DIR"]
f = os.path.join(d, "share.json")
try:
    cfg = json.load(open(f)) if os.path.exists(f) else {}
except ValueError as e:
    sys.exit("  miss  share.json is not valid JSON: %s" % e)
if sys.argv[1:] == ["has-print"]:
    sys.exit(0 if cfg.get("print") else 1)
if cfg.get("builds"):
    b = {n: os.path.join(d, p) for n, p in cfg["builds"].items()}
    gone = [p for p in b.values() if not os.path.isfile(p)]
    if gone:
        sys.exit("  miss  share.json names a model that is not there: " + ", ".join(gone))
else:
    p = [x for x in os.environ["files"].split("\n") if x and not x.startswith(os.path.join(d, "models", ""))]
    if not p:
        sys.exit("  miss  every model is in models/, which holds bought parts: nothing to share")
    n = [os.path.splitext(os.path.basename(x))[0] for x in p]
    if len(n) > 1:
        c = os.path.commonprefix(n)
        c = c[:max(c.rfind("-"), c.rfind("_")) + 1]
        n = [x[len(c):] for x in n]
    b = dict(zip(n, p))
    if len(b) < len(p):
        sys.exit("  miss  two models have the same file name: name them in share.json, builds")
bad = [n for n in b if not re.match(r"[A-Za-z0-9][A-Za-z0-9_.-]*\Z", n)]
if bad:
    sys.exit("  miss  not a name for a folder (letters, digits, - and _ only): " + ", ".join(bad))
print(json.dumps(b))
endef
export MECH_BUILDS_PY

# What print and share start with: the models, their names and where the scripts read and write.
mech_share_env = $(mech_sh) $(call mech_find,$(1),$(2)) $(mech_need_fc) have python3 || die "python3 not found: run make setup"; \
  cd "$(CURDIR)"; tool="$(CURDIR)/make/kinds/mechanical"; work="$$d/outputs/work"; mkdir -p "$$work/logs"; export files; \
  export STD_MECH_DIR="$$d" STD_MECH_OUT="$$d/outputs" STD_MECH_NAME="$(PROJECT)-$(1)"; \
  STD_MECH_BUILDS=$$(python3 -c "$$MECH_BUILDS_PY") || die "$(1): no models to share, above"; export STD_MECH_BUILDS; \
  has_print() { python3 -c "$$MECH_BUILDS_PY" has-print; };

mech_print_run = say "$(1): STL of the printed parts into $(2)/outputs/share/stl"; echo none > "$$work/logs/print.rc"; \
  { STD_FC_RESULT="$$work/logs/print.rc" "$$fc" "$$tool/print.py" < /dev/null 2>&1 || true; } | tee "$$work/logs/print.txt" | grep -a -E '^  (ok|miss) ' || true; \
  case "$$(cat "$$work/logs/print.rc")" in 0) ;; none) die "freecadcmd did not finish: $(2)/outputs/work/logs/print.txt";; *) die "$(1): print failed, above";; esac;

mech_print = $(mech_share_env) has_print || die "$(1): name the printed parts in $(2)/share.json: { \"print\": { \"label in the model\": \"file-name\" } }"; \
  $(call mech_print_run,$(1),$(2)) ok "$(1): the printed parts are in $(2)/outputs/share/stl"

mech_gui = gui="$(FREECAD)"; if [ -z "$$gui" ] && [ -n "$$fc" ]; then for c in freecad FreeCAD; do if [ -x "$$(dirname "$$fc")/$$c" ]; then gui="$$(dirname "$$fc")/$$c"; break; fi; done; fi;

mech_share = $(mech_share_env) uv --version >/dev/null 2>&1 || die "uv does not run here (it runs the picture and PDF scripts): add uv = \"0.9\" to mise.toml, then make setup"; \
  $(mech_gui) [ -n "$$gui" ] || die "FreeCAD's window program is not beside $$fc: set FREECAD"; export STD_FC_GUI="$$gui"; \
  if has_print; then $(call mech_print_run,$(1),$(2)) else warn "no printed parts in $(2)/share.json: no STL files"; fi; \
  say "$(1): STEP, pictures and drawings into $(2)/outputs/share"; \
  bash "$$tool/share.sh" || die "$(1): share failed, above (logs in $(2)/outputs/work/logs)"; ok "$(1): $(2)/outputs/share is ready to send"

mech_version = $(mech_sh) d="$(CURDIR)/$(2)"; rev=; if [ -f "$$d/VERSION" ]; then rev=$$(head -n 1 "$$d/VERSION" | tr -d '[:space:]'); fi; \
  [ -n "$$rev" ] || die "no revision: write it to $(2)/VERSION"; printf '%s %s\n' "$(1)" "$$rev"

mech_doctor = $(mech_sh) say "$(1): mechanical (FreeCAD)"; $(mech_fc) \
  if [ -n "$$fc" ]; then ok "freecadcmd $$fc ($$("$$fc" --version 2>/dev/null < /dev/null | grep -m 1 -o 'FreeCAD [0-9][0-9.]*' || echo 'version unknown'))"; \
  else bad "freecadcmd not found: brew install --cask freecad (or set FREECADCMD)"; fi; \
  $(mech_gui) if [ -n "$$gui" ] && uv --version >/dev/null 2>&1; then ok "uv and FreeCAD's window program (make $(1)-share)"; else warn "make $(1)-share needs uv (mise) and FreeCAD's window program (FREECAD)"; fi; \
  if git lfs version >/dev/null 2>&1; then ok "git-lfs"; else bad "git-lfs missing (the models are in LFS): brew install git-lfs"; fi; \
  $(call std_doctor_started,$(1),$(2)) \
  if $(call std_started,$(1),$(2)); then $(call mech_find,$(1),$(2)) $(mech_lfs) fi; \
  if have gh; then ok "gh (GitHub Release)"; else warn "gh missing, needed by make $(1)-github-release: brew install gh"; fi; \
  if [ "$$problems" -eq 0 ]; then ok "$(1) ready"; else die "$(1): $$problems problem(s), fixes above"; fi

define kind_mechanical
# the part is started once its folder has a FreeCAD model (std_started in common.mk)
$(1)_START ?= *.FCStd */*.FCStd

.PHONY: $(1)-doctor $(1)-check $(1)-build $(1)-version $(1)-clean $(1)-distclean

$(call std_verb,$(1),doctor,hardware,Check freecadcmd and git-lfs and that the models are in Git LFS read only)
$(1)-doctor:
	@$$(call mech_doctor,$(1),$(2))

$(call std_verb,$(1),check,hardware,Open and recompute every FCStd headless and check Git LFS and fail on errors)
$(1)-check:
	@$$(call std_skip_unstarted,$(1),$(2),check) $$(call mech_check,$(1),$(2))

$(call std_verb,$(1),build,hardware,STEP and STL of every visible body and part into $(2)/outputs/build)
$(1)-build:
	@$$(call std_skip_unstarted,$(1),$(2),build) $$(call mech_build,$(1),$(2))

$(call std_extra,$(1),print,hardware,STL of the printed parts only into $(2)/outputs/share/stl (the print list of $(2)/share.json))
$(call std_extra,$(1),share,hardware,What to send to others into $(2)/outputs/share: STL and STEP and pictures and a PDF drawing set)
.PHONY: $(1)-print $(1)-share
$(1)-print:
	@$$(call std_skip_unstarted,$(1),$(2),print) $$(call mech_print,$(1),$(2))
$(1)-share:
	@$$(call std_skip_unstarted,$(1),$(2),share) $$(call mech_share,$(1),$(2))
ifneq ($$(strip $$($(1)_DRAW)),)
$(call std_extra,$(1),draw,hardware,Draw the models from the part's script into $(2)/outputs/work/draw to look at before copying them over)
.PHONY: $(1)-draw
$(1)-draw: export PART := $(1)
$(1)-draw: export OUT := $$(CURDIR)/$(2)/outputs/work/draw
$(1)-draw:
	@mkdir -p "$$$$OUT"
	@$$($(1)_DRAW)
endif

# release.sh reads a hardware kind's revision from <dir>/VERSION; mechanical passes hardware until release.sh lists it.
$(call std_release,$(1),mechanical,$(2),mech_release_assets,check build)

$(call std_verb,$(1),version,release,Revision from $(2)/VERSION)
$(1)-version:
	@$$(call mech_version,$(1),$(2))

$(call std_verb,$(1),clean,hardware,Remove $(2)/outputs)
$(1)-clean:
	@rm -rf "$$(CURDIR)/$(2)/outputs"

$(call std_verb,$(1),distclean,hardware,The same as clean as this part downloads nothing)
$(1)-distclean: $(1)-clean
endef
