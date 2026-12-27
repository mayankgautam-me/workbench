# project-standard v1.26 (managed: refresh with the project-standard skill, put project changes in make/local.mk)
"""STEP to share and the coloured meshes for the pictures, one build per run. Run by share.sh in FreeCAD's window program
(only it has the colours), without a window.

share/step/<name>.step     the whole unit, the parts named in "plain" as plain blocks or cylinders of the same size
share/step/parts/<x>.step  each part to make, exact ("print" and "make" in share.json)
work/mesh/<build>/         every part as FreeCAD shows it, for images.py"""
import fnmatch, json, os, traceback
import numpy as np
import FreeCAD as App, FreeCADGui as Gui, Part
try: import ImportGui
except ImportError: ImportGui = None

D, OUT, build = os.environ["STD_MECH_DIR"], os.environ["STD_MECH_OUT"], os.environ["STD_MECH_BUILD"]
path = json.loads(os.environ["STD_MECH_BUILDS"])[build]
f = os.path.join(D, "share.json"); cfg = json.load(open(f)) if os.path.exists(f) else {}
make = dict(cfg.get("make", {})); make.update(cfg.get("print", {}))


def hit(o, groups, pats):
    return any(fnmatch.fnmatchcase(n, p) for p in pats for n in [o.Label] + groups)


def box(b):
    return Part.makeBox(max(b.XLength, .05), max(b.YLength, .05), max(b.ZLength, .05), App.Vector(b.XMin, b.YMin, b.ZMin))


def plain(sh, how):
    """box: one block. boxes: a block per solid that is big enough to matter (a board with its parts). cylinder-x/y/z."""
    if how == "boxes":
        keep = []
        for b in sorted((s.BoundBox for s in sh.Solids), key=lambda b: -b.DiagonalLength):
            if sorted((b.XLength, b.YLength, b.ZLength))[0] > .8 and b.DiagonalLength > 4.5 and not any(k.isInside(b) for k in keep): keep.append(b)
        return Part.makeCompound([box(b) for b in keep]) if keep else box(sh.BoundBox)
    if how.startswith("cylinder-"):
        a = "xyz".index(how[-1]); out = []; big = max(s.BoundBox.DiagonalLength for s in sh.Solids or [sh])
        for b in (s.BoundBox for s in sh.Solids or [sh]):
            if b.DiagonalLength < big / 2: continue             # pins
            L = [b.XLength, b.YLength, b.ZLength]; base = [b.Center.x, b.Center.y, b.Center.z]; base[a] = [b.XMin, b.YMin, b.ZMin][a]
            out.append(Part.makeCylinder(max(L[i] for i in range(3) if i != a) / 2, L[a], App.Vector(*base), App.Vector(*[float(i == a) for i in range(3)])))
        return Part.makeCompound(out)
    if how != "box": raise Exception('"plain": %s is not box, boxes or cylinder-x, -y, -z' % how)
    return box(sh.BoundBox)


def colours(o, n):
    v = o.ViewObject
    try: c = [tuple(m.DiffuseColor[:3]) for m in v.ShapeAppearance]
    except AttributeError: c = [tuple(k[:3]) for k in v.DiffuseColor]           # FreeCAD before 1.0
    return c if len(c) == n else [(c or [tuple(v.ShapeColor[:3])])[0]] * n


def mesh(sh, col):
    V, T, C, n = [], [], [], 0
    for face, c in zip(sh.Faces, col):
        try: v, t = face.tessellate(.12)
        except Exception: continue
        if not t: continue
        V.append(np.array([(p.x, p.y, p.z) for p in v])); T.append(np.array(t) + n); C.append(np.tile(np.array(c), (len(t), 1))); n += len(v)
    return (np.vstack(V), np.vstack(T), np.vstack(C)) if V else None


def main():
    many = len(json.loads(os.environ["STD_MECH_BUILDS"])) > 1; name = cfg.get("name", os.environ["STD_MECH_NAME"])
    for d in ("share/step", "work/mesh/" + build): os.makedirs(os.path.join(OUT, d), exist_ok=True)
    doc = App.openDocument(path); index, shown, made, swapped = [], [], set(), 0
    CONT = ("App::Part", "PartDesign::Body")

    def walk(o, groups, on, root):
        on = on and bool(getattr(o, "Visibility", True))
        if o.TypeId == "App::Part":
            for k in o.Group: walk(k, groups + [o.Label], on, root)
        elif (o.TypeId == "PartDesign::Body" or o.isDerivedFrom("Part::Feature")) and on and not o.Shape.isNull() and o.Shape.Faces: shown.append((o, groups, root))

    def top(o): return not any(p.TypeId in CONT or p.TypeId == "App::DocumentObjectGroup" or p.isDerivedFrom("Part::Feature") for p in o.InList)

    for o in doc.Objects:
        if o.TypeId == "App::DocumentObjectGroup" and not o.InList:
            for k in o.Group: walk(k, [o.Label], True, k)
        elif top(o) and o.TypeId != "App::DocumentObjectGroup": walk(o, [], True, o)
    if not shown: raise Exception("no visible part in " + os.path.basename(path))
    leave = cfg.get("leave_out", []); roots = []
    for o, groups, root in shown:
        sh = o.Shape.copy(); sh.Placement = o.getGlobalPlacement(); col = colours(o, len(sh.Faces)); m = mesh(sh, col)
        if m is None: continue
        np.savez(os.path.join(OUT, "work", "mesh", build, "%03d.npz" % len(index)), v=m[0], t=m[1], c=m[2])
        try: b = sh.optimalBoundingBox(True)
        except Exception: b = sh.BoundBox
        index.append({"name": o.Label, "groups": groups, "t": o.ViewObject.Transparency, "faces": len(sh.Faces), "box": [b.XMin, b.XMax, b.YMin, b.YMax, b.ZMin, b.ZMax]})
        if o.Label in make:
            os.makedirs(os.path.join(OUT, "share", "step", "parts"), exist_ok=True)
            made.add(o.Label); sh.exportStep(os.path.join(OUT, "share", "step", "parts", make[o.Label] + ".step"))
        how = next((h for p, h in cfg.get("plain", {}).items() if hit(o, [], [p])), None)
        if how and not hit(o, groups, leave):
            new = plain(o.Shape, how); keep = max(set(col), key=col.count)
            if o.TypeId == "PartDesign::Body": raise Exception('"plain": %s is a Body; put the bought part in as a plain shape (Part > Create simple copy)' % o.Label)
            o.Shape = new; o.ViewObject.ShapeColor = keep; swapped += 1
        if not hit(o, groups, leave) and root not in roots: roots.append(root)
    json.dump(index, open(os.path.join(OUT, "work", "mesh", build, "index.json"), "w"), indent=0)
    step = os.path.join(OUT, "share", "step", name + ("-" + build if many else "") + ".step"); (ImportGui or __import__("Import")).export(roots, step)
    json.dump(sorted(made), open(os.path.join(OUT, "work", "mesh", build, "made.json"), "w"))
    return "%s  %.1f MB, %d parts, %d shown plain" % (os.path.basename(step), os.path.getsize(step) / 1e6, len(index), swapped)


log = os.path.join(OUT, "work", "logs", "step-%s.txt" % build)
try: s = "done " + main()
except BaseException: s = traceback.format_exc()
open(log, "w").write(s + "\n"); os._exit(0)
