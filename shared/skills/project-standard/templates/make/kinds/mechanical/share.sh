#!/usr/bin/env bash
# project-standard v1.24 (managed: refresh with the project-standard skill, put project changes in make/local.mk)
#
# make <part>-share: what to send to others, into <dir>/outputs/share. print.py has already written stl/ when share.json lists
# printed parts. Environment, set by mechanical.mk: STD_MECH_DIR, STD_MECH_OUT, STD_MECH_BUILDS (JSON, name: file),
# STD_MECH_NAME, STD_FC_GUI. Needs uv; its Python packages come from the scripts' own headers.
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
work="$STD_MECH_OUT/work"
mkdir -p "$work/logs"

pids=()
builds=()
while IFS= read -r b; do builds+=("$b"); done < <(python3 -c 'import json,os; print("\n".join(json.loads(os.environ["STD_MECH_BUILDS"])))')
for b in "${builds[@]}"; do
  echo "not finished: FreeCAD did not run the script" >"$work/logs/step-$b.txt" # an older result must not stand in for a failed run
  mkdir -p "$work/freecad-$b"                                                   # own settings folder: two starting together clash over one
  FREECAD_USER_HOME="$work/freecad-$b" STD_MECH_BUILD="$b" QT_QPA_PLATFORM=offscreen "$STD_FC_GUI" "$here/step.py" >/dev/null 2>&1 </dev/null &
  pids+=("$!")
done
for p in "${pids[@]}"; do wait "$p" || true; done
rc=0
for b in "${builds[@]}"; do
  if grep -q '^done ' "$work/logs/step-$b.txt"; then
    sed 's/^done /  ok    /' "$work/logs/step-$b.txt"
  else
    printf '  miss  %s: ' "$b"
    tail -n 1 "$work/logs/step-$b.txt"
    rc=1
  fi
done
[ "$rc" -eq 0 ] || exit 1
python3 - <<'P'
import json, os
d = os.environ["STD_MECH_DIR"] + "/share.json"
cfg = json.load(open(d)) if os.path.exists(d) else {}
made = set()
for b in json.loads(os.environ["STD_MECH_BUILDS"]):
    made |= set(json.load(open(os.environ["STD_MECH_OUT"] + "/work/mesh/" + b + "/made.json")))
gone = [k for k in list(cfg.get("make", {})) + list(cfg.get("print", {})) if k not in made]
if gone:
    raise SystemExit("  miss  in share.json but not visible in any model: " + ", ".join(gone))
P
uv run --quiet --script "$here/images.py"
uv run --quiet --script "$here/drawings.py"
