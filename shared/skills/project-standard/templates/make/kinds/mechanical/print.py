# project-standard v1.26 (managed: refresh with the project-standard skill, put project changes in make/local.mk)
"""STL of the printed parts, one file each, into STD_SHARE/stl. Run by make <part>-print through freecadcmd.
The list is "print" in <part folder>/share.json: {"label in the model": "file-name"}. A part that several builds share is
written once, and it must be the same in each."""
import json, os, sys
import FreeCAD as App, MeshPart

D, OUT = os.environ["STD_MECH_DIR"], os.environ["STD_MECH_OUT"]
cfg = json.load(open(os.path.join(D, "share.json")))
want, seen, rows = cfg.get("print", {}), {}, []


def fail(s):
    raise Exception(s)


def main():
    os.makedirs(os.path.join(OUT, "share", "stl"), exist_ok=True)
    for build, path in json.loads(os.environ["STD_MECH_BUILDS"]).items():
        doc = App.openDocument(path)
        for label, name in want.items():
            obs = [o for o in doc.Objects if o.Label == label and hasattr(o, "Shape") and not o.Shape.isNull()]
            if len(obs) > 1: fail("%s: %d parts are named %s" % (build, len(obs), label))
            if not obs: continue
            sh = obs[0].Shape.copy(); sh.Placement = obs[0].getGlobalPlacement()
            if label in seen:
                if abs(seen[label][0] - sh.Volume) > 1: fail("%s is not the same in %s and %s: give the parts different names" % (label, seen[label][1], build))
                seen[label][2].append(build); continue
            m = MeshPart.meshFromShape(Shape=sh, LinearDeflection=.05, AngularDeflection=.35, Relative=False)
            if not m.isSolid(): fail("%s: its mesh is not closed, so it cannot be printed" % label)
            m.write(os.path.join(OUT, "share", "stl", name + ".stl")); b = m.BoundBox
            seen[label] = [sh.Volume, build, [build]]
            rows.append({"label": label, "file": name, "size": [round(b.XLength), round(b.ZLength), round(b.YLength)], "cm3": round(sh.Volume / 1000, 1), "builds": seen[label][2]})
        App.closeDocument(doc.Name)
    gone = [k for k in want if k not in seen]
    if gone: fail("in share.json but in no model: " + ", ".join(gone))
    json.dump(rows, open(os.path.join(OUT, "work", "print.json"), "w"), indent=1)
    for r in rows: sys.stdout.write("  ok    %-28s %s mm  %s cm3\n" % (r["file"] + ".stl", " x ".join(map(str, r["size"])), r["cm3"]))


rc = 0
try: main()
except Exception as e: rc = 1; sys.stdout.write("  miss  %s\n" % e)
open(os.environ["STD_FC_RESULT"], "w").write("%d\n" % rc); sys.stdout.flush(); os._exit(rc)
