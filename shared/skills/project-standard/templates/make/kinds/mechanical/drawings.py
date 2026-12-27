# project-standard v1.25 (managed: refresh with the project-standard skill, put project changes in make/local.mk)
# /// script
# requires-python = ">=3.10"
# dependencies = ["reportlab==4.4.4", "pillow", "numpy<3"]
# ///
"""The drawing set, A3 landscape, from the pictures. Run by share.sh after images.py:  uv run --script drawings.py
Always: cover, outside dimensions, all sides, parts to make. The "sheets" of share.json go in between; without any, each
extra view gets a sheet of its own."""
import fnmatch, json, os
import numpy as np
from PIL import Image, ImageChops
from reportlab.lib.utils import ImageReader
from reportlab.pdfgen import canvas

D, OUT = os.environ["STD_MECH_DIR"], os.environ["STD_MECH_OUT"]; PW, PH, M = 1190.55, 841.89, 48
f = os.path.join(D, "share.json"); CFG = json.load(open(f)) if os.path.exists(f) else {}
BUILDS = list(json.loads(os.environ["STD_MECH_BUILDS"])); VIEWS = json.load(open(f"{OUT}/work/views.json")); NAME = CFG.get("name", os.environ["STD_MECH_NAME"])
TITLE, STATUS = CFG.get("title", NAME), CFG.get("status", "")
f = os.path.join(D, "VERSION"); REV = open(f).readline().strip() if os.path.exists(f) else ""
INK, GREY, LINE = (.11, .12, .16), (.42, .45, .52), (.16, .36, .72)
c = canvas.Canvas(f"{OUT}/share/{NAME}-drawings.pdf", pagesize=(PW, PH), invariant=1); c.setTitle(TITLE + ": drawings"); page = [0]


def text(x, y, s, size=10, col=INK, bold=False, align="l"):
    c.setFillColorRGB(*col); c.setFont("Helvetica-Bold" if bold else "Helvetica", size); {"l": c.drawString, "r": c.drawRightString, "c": c.drawCentredString}[align](x, y, str(s))


def para(x, y, s, w, size=10.5, col=INK):
    for block in ([s] if isinstance(s, str) else s):
        line = ""
        for word in block.split():
            if line and c.stringWidth(line + " " + word, "Helvetica", size) > w: text(x, y, line, size, col); y -= size * 1.45; line = word
            else: line = (line + " " + word).strip()
        text(x, y, line, size, col); y -= size * 2
    return y


def start(title, sub=""):
    page[0] += 1; text(M, PH - 56, title, 20, bold=True)
    if sub: text(M, PH - 76, sub, 11, GREY)
    c.setStrokeColorRGB(.8, .82, .86); c.setLineWidth(.5); c.line(M, 40, PW - M, 40); text(M, 26, TITLE, 8.5, GREY)
    text(PW / 2, 26, "   ".join(s for s in ("Revision " + REV if REV else "Not released", STATUS) if s), 8.5, GREY, align="c"); text(PW - M, 26, f"Dimensions in mm   Sheet {page[0]}", 8.5, GREY, align="r")


def info(build, view):
    p = f"{OUT}/work/mesh/{build}/view-{view}.json"
    return json.load(open(p if os.path.exists(p) else f"{OUT}/work/mesh/{BUILDS[0]}/view-{view}.json"))


def picture(build, view, x, y, w, h, scale=None):
    """The picture, cut to its content, into the box (scale: points per mm). Returns a function: model point to page point."""
    if view not in VIEWS: raise SystemExit(f'share.json: no view "{view}" (there are {", ".join(VIEWS)})')
    v = info(build, view); im = Image.open(v["file"]).convert("RGB"); b = ImageChops.difference(im, Image.new("RGB", im.size, "white")).getbbox() or (0, 0) + im.size; im = im.crop(b); k = v["px_per_mm"]
    s = min(w / im.width, h / im.height); s = min(s, scale / k) if scale else s; ox, oy = x + (w - im.width * s) / 2, y + (h - im.height * s) / 2
    c.drawImage(ImageReader(im), ox, oy, im.width * s, im.height * s); F, R, U = (np.array(v[n]) for n in ("centre", "right", "up"))
    def at(p):
        d = np.array(p, float) - F; return ox + (v["size"][0] / 2 + d @ R * k - b[0]) * s, oy + (b[3] - v["size"][1] / 2 + d @ U * k) * s
    at.parts = v["parts"]; at.box = (ox, oy, ox + im.width * s, oy + im.height * s); return at


def spot(at, t):
    """Page point of a part's middle, of a place in its box ["Lid", 0..1, 0..1, 0..1], or of a model point [x, y, z]."""
    n, q = (t, (.5, .5, .5)) if isinstance(t, str) else (t[0], t[1:]) if isinstance(t[0], str) else (None, t)
    if n is None: return at(q)
    if n not in at.parts: raise SystemExit(f'share.json: a note points at "{n}", which is not in that picture')
    return at([at.parts[n][2 * i] + q[i] * (at.parts[n][2 * i + 1] - at.parts[n][2 * i]) for i in range(3)])


def notes(at, items, xl, xr, top, bottom):
    for side in "lr":
        g = sorted(((spot(at, t), s) for d, t, s in items if d == side), key=lambda t: -t[0][1]); step = (top - bottom) / max(len(g) - 1, 1); x, al, o = (xl, "r", 5) if side == "l" else (xr, "l", -5)
        for i, ((px, py), s) in enumerate(g):
            y = top - i * step; c.setStrokeColorRGB(*GREY); c.setLineWidth(.6); c.line(x + o, y + 3, px, py); c.setFillColorRGB(1, 1, 1); c.setStrokeColorRGB(*INK); c.circle(px, py, 2.2, stroke=1, fill=1)
            a, _, b = s.partition("|"); text(x, y, a, 10.5, bold=True, align=al)
            if b: text(x, y - 13, b, 9, GREY, align=al)


def arrow(x, y, dx, dy):
    p = c.beginPath(); p.moveTo(x, y); p.lineTo(x - dx * 6 - dy * 1.8, y - dy * 6 + dx * 1.8); p.lineTo(x - dx * 6 + dy * 1.8, y - dy * 6 - dx * 1.8); p.close(); c.setFillColorRGB(*LINE); c.drawPath(p, stroke=0, fill=1)


def dim(p, q, off, label, vert):
    """Between page points p and q, its line at off (x for an upright one, else y)."""
    c.setStrokeColorRGB(*LINE); c.setLineWidth(.6); i = 0 if vert else 1
    for a in (p, q):
        g = 1 if off > a[i] else -1; e = [a[0], a[1], a[0], a[1]]; e[i] += 3 * g; e[2 + i] = off + 4 * g; c.line(*e)
    a, b = sorted((p[1 - i], q[1 - i]))
    if vert:
        c.line(off, a, off, b); arrow(off, a, 0, -1); arrow(off, b, 0, 1); c.saveState(); c.translate(off - 4, (a + b) / 2); c.rotate(90); text(0, 0, label, 10, LINE, align="c"); c.restoreState()
    else: c.line(a, off, b, off); arrow(a, off, -1, 0); arrow(b, off, 1, 0); text((a + b) / 2, off + 4, label, 10, LINE, align="c")


def table(x, y, widths, rows, size=10):
    for i, r in enumerate(rows):
        cx = x
        for w, s in zip(widths, r): text(cx, y, s, size, GREY if i == 0 else INK); cx += w
        c.setStrokeColorRGB(.86, .88, .91); c.setLineWidth(.4); c.line(x, y - 6, x + sum(widths), y - 6); y -= size * 2
    return y


def num(v): return ("%.1f" % v).removesuffix(".0")
def around(boxes): return [f(b[i] for b in boxes) for i, f in enumerate((min, max) * 3)]


index = json.load(open(f"{OUT}/work/mesh/{BUILDS[0]}/index.json")); flat = info(BUILDS[0], "flat-front")["parts"]
seen = [q for q in index if q["name"] in flat]; full = around([q["box"] for q in seen])
body = [q["box"] for q in seen if any(fnmatch.fnmatchcase(n, p) for p in CFG.get("body", []) for n in [q["name"]] + q["groups"])]; body = around(body) if body else full
size = lambda b: " x ".join(num(b[i + 1] - b[i]) for i in (0, 4, 2))
rows = json.load(open(f"{OUT}/work/print.json")) if CFG.get("print") else []; sheets = CFG.get("sheets")
if sheets is None: sheets = [{"title": v.replace("-", " ").capitalize(), "pictures": [{"view": v, "build": b, "caption": b if len(BUILDS) > 1 else ""} for b in BUILDS]} for v, k in VIEWS.items() if k == "inside"]
parts = bool(rows or CFG.get("make") or CFG.get("tables"))

start(TITLE, CFG.get("subtitle", "")); picture(BUILDS[0], CFG.get("cover", "front-left"), M, 70, 640, 670); y = para(740, 690, CFG.get("summary", []), 400, 12) if CFG.get("summary") else 690
facts = [("Body" if body != full else "Size", size(body))] + ([("Overall", size(full))] if body != full else []) + [tuple(r) for r in CFG.get("facts", [])]
y = table(740, y - 8, (150, 250), [("Width x height x depth", "")] + facts)
table(740, y - 14, (60, 340), [("Sheet", "Content")] + [(i + 2, t) for i, t in enumerate(["Outside dimensions", "All sides"] + [s["title"] for s in sheets] + (["Parts to make"] if parts else []))]); c.showPage()

start("Outside dimensions", CFG.get("dimensions_note", "")); X, Y, Z = (full[1] - full[0], full[3] - full[2], full[5] - full[4])
S = min(960 / (2 * X + Y), 520 / Z, 430 / Y); wide = X * S; fr = picture(BUILDS[0], "flat-front", 110, 150, wide, Z * S, S); x2 = 110 + wide + 90; rt = picture(BUILDS[0], "flat-right", x2, 150, Y * S, Z * S, S); un = picture(BUILDS[0], "flat-underside", min(x2 + Y * S + 50, PW - M - wide), 440, wide, Y * S, S)
low = fr.box[1]
for i, b in enumerate([body] + ([full] if full != body else [])):
    if i == 0 or num(b[1] - b[0]) != num(body[1] - body[0]): dim(fr((b[0], 0, b[4])), fr((b[1], 0, b[4])), low - 24 - 24 * i, num(b[1] - b[0]), False)
    if i == 0 or num(b[5] - b[4]) != num(body[5] - body[4]): dim(fr((b[0], 0, b[4])), fr((b[0], 0, b[5])), fr.box[0] - 22 - 24 * i, num(b[5] - b[4]), True)
    if i == 0 or num(b[3] - b[2]) != num(body[3] - body[2]): dim(rt((0, b[2], b[4])), rt((0, b[3], b[4])), low - 24 - 24 * i, num(b[3] - b[2]), False)
for a, n in ((fr, "Front"), (rt, "Right side")): text((a.box[0] + a.box[2]) / 2, low - 76, n, 11, GREY, align="c")
text((un.box[0] + un.box[2]) / 2, un.box[1] - 22, "Underside", 11, GREY, align="c"); c.showPage()

start("All sides", CFG.get("sides_note", "")); s = min(264 / max(X, Y), 380 / Z, 200 / Y)
for i, (v, n) in enumerate((("flat-front", "Front"), ("flat-back", "Back"), ("flat-left", "Left"), ("flat-right", "Right"))): picture(BUILDS[0], v, M + i * 274, 345, 264, 390, s); text(M + i * 274 + 132, 320, n, 11, GREY, align="c")
for i, (v, n) in enumerate((("flat-top", "Top"), ("flat-underside", "Underside"), ("back", "From behind"))): picture(BUILDS[0], v, M + i * 365, 85, 355, 200, s if i < 2 else None); text(M + i * 365 + 177, 62, n, 11, GREY, align="c")
c.showPage()

for sh in sheets:
    start(sh["title"], sh.get("sub", "")); P = sh["pictures"]; cols = sh.get("columns", len(P) if len(P) < 5 else 4); nr = -(-len(P) // cols); foot = 70 if sh.get("text") else 0
    w, h = (PW - 2 * M) / cols, (690 - foot) / nr
    for i, q in enumerate(P):
        x, y0 = M + i % cols * w, 60 + foot + (nr - 1 - i // cols) * h; under = 75 if q.get("text") else 24 if q.get("caption") else 0; side = 230 if sh.get("notes") and len(P) == 1 else 5
        at = picture(q.get("build", BUILDS[0]), q["view"], x + side, y0 + under, w - 2 * side, h - under - 14)
        if q.get("caption"): text(x + 6, y0 + under - 16, q["caption"], 12, bold=True)
        if q.get("text"): para(x + 6, y0 + under - 33, q["text"], w - 24, 10, GREY)
        for p1, p2, way, off, label in q.get("dims", []): p1, p2 = spot(at, p1), spot(at, p2); dim(p1, p2, (at.box[2 if off > 0 else 0] if way == "v" else at.box[3 if off > 0 else 1]) + off, label, way == "v")
        if side == 230: notes(at, sh["notes"], x + 220, x + w - 220, y0 + h - 40, y0 + 50)
    if sh.get("text"): para(M, 100, sh["text"], PW - 2 * M, 10.5)
    c.showPage()

if parts:
    start("Parts to make", "Each part comes as STEP, the printed ones as STL too"); t = [("Part", "File", "Build", "Size", "Volume, cm³")]
    t += [(r["label"], r["file"], "all" if len(r["builds"]) == len(BUILDS) else ", ".join(r["builds"]), " x ".join(map(str, r["size"])), r["cm3"]) for r in rows]
    by = {q["name"]: q["box"] for b in reversed(BUILDS) for q in json.load(open(f"{OUT}/work/mesh/{b}/index.json"))}
    t += [(k, v + " (STEP only)", "", size(by[k]) if k in by else "", "") for k, v in CFG.get("make", {}).items()]; y = 720
    if len(t) > 1: y = table(M, y, (230, 230, 130, 150, 90), t, 10.5)
    for tb in CFG.get("tables", []): y = table(M, y - 26, tb["widths"], tb["rows"], 10.5)
    if CFG.get("parts_note"): para(M, y - 14, CFG["parts_note"], 830, 10.5, GREY)
    c.showPage()
c.save(); print(f"  ok    {NAME}-drawings.pdf, {page[0]} sheets")
