# project-standard v1.23 (managed: refresh with the project-standard skill, put project changes in make/local.mk)
# /// script
# requires-python = ">=3.10"
# dependencies = ["pyvista==0.49.3", "numpy<3", "pillow"]
# ///
"""Pictures of every build. Run by share.sh after step.py:  uv run --script images.py
Ten outside views always; the views of "views" in share.json besides. Files: share/images/outside*/ and inside*/."""
import fnmatch, json, os
from concurrent.futures import ProcessPoolExecutor
import numpy as np
import pyvista as pv

D, OUT = os.environ["STD_MECH_DIR"], os.environ["STD_MECH_OUT"]; W, H = 2000, 1500
f = os.path.join(D, "share.json"); CFG = json.load(open(f)) if os.path.exists(f) else {}
BUILDS = list(json.loads(os.environ["STD_MECH_BUILDS"])); MANY = len(BUILDS) > 1
FROM = {"front": (0, -1, 0), "back": (0, 1, 0), "left": (-1, 0, 0), "right": (1, 0, 0), "top": (0, 0, 1), "underside": (0, 0, -1),
        "front-left": (-.75, -1.5, .45), "front-right": (.95, -1.4, .4), "below": (.45, -.95, -.9), "back-left": (.75, 1.4, .4), "side": (-1.5, -.75, .5), "cut": (1, -.3, .12)}
OUTSIDE = [("front-left", "front-left"), ("front-right", "front-right"), ("from-below", "below"), ("back", "back-left"), ("flat-front", "front"), ("flat-back", "back"),
           ("flat-left", "left"), ("flat-right", "right"), ("flat-top", "top"), ("flat-underside", "underside")]
LEAVE, FLAT = CFG.get("leave_out", []), CFG.get("flat_hide", [])
VIEWS = {n: {"from": a, "hide": FLAT if n.startswith("flat-") else [], "kind": "outside"} for n, a in OUTSIDE}
for v in CFG.get("views", []):
    if v["name"] in VIEWS: raise SystemExit('share.json: the view name "%s" is taken' % v["name"])
    VIEWS[v["name"]] = dict(v, kind="outside" if v.get("outside") else "inside")
INDEX = {b: json.load(open(f"{OUT}/work/mesh/{b}/index.json")) for b in BUILDS if os.path.exists(f"{OUT}/work/mesh/{b}/index.json")}


def picture(build, view):
    kind = VIEWS[view]["kind"]; order = [n for n in VIEWS if VIEWS[n]["kind"] == kind]
    folder = kind if not MANY or kind == "outside" and CFG.get("same_outside") else f"{kind}-{build}"
    return f"{OUT}/share/images/{folder}/{order.index(view) + 1:02d}-{view}.png"


def hit(q, pats):
    return any(fnmatch.fnmatchcase(n, p) for p in pats for n in [q["name"]] + q["groups"])


def render(job):
    build, view = job; o = VIEWS[view]; to = FROM[o["from"]] if isinstance(o["from"], str) else tuple(o["from"]); cut = o.get("cut"); at = {}
    p = pv.Plotter(off_screen=True, window_size=(W, H)); p.set_background("white")
    for i, q in enumerate(INDEX[build]):
        if hit(q, o.get("hide", [])) or "only" in o and not hit(q, o["only"]) or not o.get("scene") and hit(q, LEAVE): continue
        z = np.load(f"{OUT}/work/mesh/{build}/{i:03d}.npz"); one = len(np.unique(z["c"], axis=0)) == 1; col = tuple(z["c"][0])
        me = pv.PolyData(z["v"], np.hstack([np.full((len(z["t"]), 1), 3), z["t"]]).ravel()); me.cell_data["rgb"] = (z["c"] * 255).round().astype("uint8")
        mv = [m for k, m in o.get("move", {}).items() if hit(q, [k])]                     # the last line that fits counts
        if mv: me = me.translate(mv[-1] if isinstance(mv[-1], list) else (0, mv[-1], 0), inplace=False)
        if cut:                                                         # the inside of a cut part shows darker, like a cut face
            if one:
                cl = me.clean()
                if cl.is_manifold: me = cl.compute_normals(cell_normals=True, point_normals=False, consistent_normals=True, auto_orient_normals=True, split_vertices=False)
            me = me.clip(cut[0], origin=tuple(cut[1] if c == cut[0] else 0 for c in "xyz"))
        if me.n_points == 0: continue
        clear = q["t"] if o.get("see_through") or not hit(q, CFG.get("solid", {})) else 0
        if not o.get("see_through"):
            for k, c in CFG.get("solid", {}).items():
                if hit(q, [k]): one, col = True, tuple(int(c.lstrip("#")[j:j + 2], 16) / 255 for j in (0, 2, 4))
        look = dict(opacity=1 - clear / 100, smooth_shading=False, specular=.15, ambient=.28, diffuse=.8)
        if one: p.add_mesh(me, color=col, **look, **({"backface_params": dict(color=tuple(c * .62 for c in col), ambient=.9, diffuse=.1, specular=0)} if cut else {}))
        else: p.add_mesh(me, scalars="rgb", rgb=True, **look)
        if q["faces"] < 5000:                                           # edges of a whole board would only be noise
            e = me.clean().extract_feature_edges(28, boundary_edges=False)
            if e.n_points: p.add_mesh(e, color="#2a2a2a", line_width=1.2)
        at[q["name"]] = [round(float(x), 2) for x in me.bounds]
    if not at: raise SystemExit(f'share.json: the view "{view}" shows nothing in {build}')
    b = p.bounds; F = np.array([(b[2 * i] + b[2 * i + 1]) / 2 for i in range(3)]); d = np.array(to, float); d /= np.linalg.norm(d)
    up = np.array((0, 1, 0) if abs(d[2]) > .99 else (0, 0, 1), float); rt = np.cross(up, d); rt /= np.linalg.norm(rt); u2 = np.cross(d, rt)
    c = np.array([(x, y, z) for x in b[:2] for y in b[2:4] for z in b[4:6]]) - F; half = max(abs(c @ u2).max(), abs(c @ rt).max() * H / W) * 1.05
    far = float(np.linalg.norm(c, axis=1).max()) * 3 + 10
    p.camera_position = [tuple(F + d * far), tuple(F), tuple(u2)]; p.enable_parallel_projection(); p.camera.parallel_scale = half; p.camera.clipping_range = (far * .01, far * 3)
    p.enable_anti_aliasing("ssaa"); f = picture(build, view); os.makedirs(os.path.dirname(f), exist_ok=True); p.screenshot(f); p.close()
    json.dump({"file": f, "px_per_mm": H / 2 / half, "centre": F.tolist(), "right": rt.tolist(), "up": u2.tolist(), "size": [W, H], "parts": at}, open(f"{OUT}/work/mesh/{build}/view-{view}.json", "w"))


if __name__ == "__main__":
    jobs = [(b, v) for v in VIEWS for b in BUILDS if b == BUILDS[0] or not (VIEWS[v]["kind"] == "outside" and CFG.get("same_outside"))]
    with ProcessPoolExecutor(max(1, min(5, (os.cpu_count() or 2) // 2))) as ex: list(ex.map(render, jobs))
    json.dump({n: v["kind"] for n, v in VIEWS.items()}, open(f"{OUT}/work/views.json", "w")); print("  ok    %d pictures in share/images" % len(jobs))
