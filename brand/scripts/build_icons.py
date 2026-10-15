"""Build the app's hand icons from their source geometry (docs/07 §0.1 and § App icon).

The hand is drawn on a 24-unit grid with a 1.8 stroke. This script flattens it into plain
filled paths (no strokes, no masks), because asset catalogs and Icon Composer render only a
subset of SVG. Outputs:

  App/Resources/Assets.xcassets/MenuBar{Idle,Fired,Paused}.imageset/*.svg   template images
  App/Resources/AppIcon.icon/Assets/hand.svg                                 app icon layer
  App/Resources/Assets.xcassets/mt.hand*.symbolset/*.svg                     custom symbols for the
                                                                             rest of the UI (they scale
                                                                             with text like SF Symbols)

Dev-only dependency: skia-python (`python3 -m venv .venv && .venv/bin/pip install skia-python`).
Run from the repo root: `.venv/bin/python brand/scripts/build_icons.py`.
"""
import os
import re, sys
import skia

HAND = ("M8.6 12.6V5.2A1.9 1.9 0 0 1 12.4 5.2V11"
        "A1.6 1.6 0 0 1 15.6 11.4A1.6 1.6 0 0 1 18.8 12.4V16.2"
        "C18.8 19.6 16.6 21.8 13.4 21.8H12C9.6 21.8 8 20.6 7 18.8L5.2 15.6"
        "A1.5 1.5 0 0 1 7.6 13.9L8.6 15")
KNUCKLE = "M12.4 11V13.2M15.6 11.4V13.4"
ARCS = "M7.2 3.6A5.6 5.6 0 0 0 5.4 7.2M15.8 3.6A5.6 5.6 0 0 1 17.6 7.2"
CUTS = "M12.9 8.3V12.1M7.6 12.5L8.8 15.5"
DY = 1.2  # the hand sits 1.2 lower than the arcs (build_hand item5)


def parse(d, dy=0.0):
    p = skia.Path(); x = y = 0.0
    for cmd, args in re.findall(r"([MLHVACZ])([^MLHVACZ]*)", d):
        a = [float(v) for v in re.findall(r"-?\d*\.?\d+", args)]
        if cmd == "M": x, y = a[0], a[1]; p.moveTo(x, y + dy)
        elif cmd == "L": x, y = a[0], a[1]; p.lineTo(x, y + dy)
        elif cmd == "H": x = a[0]; p.lineTo(x, y + dy)
        elif cmd == "V": y = a[0]; p.lineTo(x, y + dy)
        elif cmd == "C": p.cubicTo(a[0], a[1] + dy, a[2], a[3] + dy, a[4], a[5] + dy); x, y = a[4], a[5]
        elif cmd == "A":
            rx, ry, rot, large, sweep, x, y = a
            p.arcTo(rx, ry, rot, skia.Path.kLarge_ArcSize if large else skia.Path.kSmall_ArcSize,
                    skia.PathDirection.kCW if sweep else skia.PathDirection.kCCW, x, y + dy)
        elif cmd == "Z": p.close()
    return p


def stroked(p, w):
    paint = skia.Paint(Style=skia.Paint.kStroke_Style, StrokeWidth=w,
                       StrokeCap=skia.Paint.kRound_Cap, StrokeJoin=skia.Paint.kRound_Join)
    out = skia.Path(); paint.getFillPath(p, out, None, 4.0)  # resScale 4: fine curves at 1024
    return out


def union(*ps):
    r = ps[0]
    for q in ps[1:]: r = skia.Op(r, q, skia.kUnion_PathOp)
    return r


def to_d(p, scale=1.0, tx=0.0, ty=0.0):
    f = lambda v: ("%.3f" % v).rstrip("0").rstrip(".")
    pt = lambda q: "%s %s" % (f(q.x() * scale + tx), f(q.y() * scale + ty))
    p = skia.AsWinding(p)  # boolean ops return even-odd; nonzero is what every SVG consumer assumes
    out = []; it = skia.Path.Iter(p, False)
    while True:
        verb, pts = it.next()
        if verb == skia.Path.kDone_Verb: break
        if verb == skia.Path.kMove_Verb: out.append("M" + pt(pts[0]))
        elif verb == skia.Path.kLine_Verb: out.append("L" + pt(pts[1]))
        elif verb == skia.Path.kQuad_Verb: out.append("Q" + pt(pts[1]) + " " + pt(pts[2]))
        elif verb == skia.Path.kCubic_Verb: out.append("C" + " ".join(pt(q) for q in pts[1:4]))
        elif verb == skia.Path.kConic_Verb:
            quads = skia.Path.ConvertConicToQuads(pts[0], pts[1], pts[2], it.conicWeight(), 2)
            for i in range(1, len(quads), 2): out.append("Q" + pt(quads[i]) + " " + pt(quads[i + 1]))
        elif verb == skia.Path.kClose_Verb: out.append("Z")
    return "".join(out)


HOLD_ARC = "M4.4 7.6A6.1 6.1 0 0 1 16.6 7.6"  # long-press: the two tap arcs joined into one
PAD = "M3.4 2.6H16.6A2.4 2.4 0 0 1 19 5V13.4A2.4 2.4 0 0 1 16.6 15.8H3.4A2.4 2.4 0 0 1 1 13.4V5A2.4 2.4 0 0 1 3.4 2.6Z"


def moved(p, scale, tx, ty):
    q = skia.Path(p); q.transform(skia.Matrix.MakeAll(scale, 0, tx, 0, scale, ty, 0, 0, 1)); return q


def glyphs(w=1.8, cut=1.8):
    hand = parse(HAND, DY)
    outline = union(stroked(hand, w), stroked(parse(KNUCKLE, DY), w))
    arcs = stroked(parse(ARCS), w)
    closed = parse(HAND + "Z", DY)
    solid = union(closed, stroked(hand, w))
    solid = skia.Op(solid, stroked(parse(CUTS, DY), cut), skia.kDifference_PathOp)
    # tip-tap: the hand rests, a second finger taps beside it
    dot = skia.Path(); dot.addCircle(17.4, 5.6, 2.0)
    # trackpad: a pad with the outline hand reaching into its lower-right corner; the pad's line
    # stops a gap short of the hand so the two never touch
    k, tx, ty = 0.66, 9.0, 7.6
    small = union(moved(outline, k, tx, ty), moved(closed, k, tx, ty))
    halo = stroked(moved(hand, k, tx, ty), w + 2 * 1.4 / k * k)
    pad = skia.Op(stroked(parse(PAD), w), union(small, halo), skia.kDifference_PathOp)
    pad = skia.Op(pad, moved(closed, k, tx, ty), skia.kDifference_PathOp)
    return dict(idle=outline, fired=union(solid, arcs), icon=union(outline, arcs),
                hold=union(solid, stroked(parse(HOLD_ARC), w)), tiptap=union(outline, dot),
                trackpad=union(pad, moved(outline, k, tx, ty)))


SYMBOLS = {  # custom symbol name -> glyph (docs/07 §0.1)
    "mt.hand": "idle",
    "mt.hand.fired": "fired",
    "mt.hand.hold": "hold",
    "mt.hand.tiptap": "tiptap",
    "mt.hand.trackpad": "trackpad",
}


def symbol_svg(p):
    """A custom symbol (SF Symbols template v3, Regular-M only; the system reuses it for every
    weight and scale). 24 grid units = 106 symbol units at point size 100, placed so the hand
    centres on the cap height like an SF Symbol hand."""
    b = p.computeTightBounds()
    k, side = 4.4, 3.0
    left = 1400.0
    width = (b.right() - b.left()) * k + 2 * side
    d = to_d(p, k, side - b.left() * k, -93.7)
    g = lambda y: f'x1="263" x2="3036" y1="{y}" y2="{y}"'
    return f"""<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE svg PUBLIC "-//W3C//DTD SVG 1.1//EN" "http://www.w3.org/Graphics/SVG/1.1/DTD/svg11.dtd">
<!-- generated by brand/scripts/build_icons.py; edit the script, not this file -->
<svg version="1.1" xmlns="http://www.w3.org/2000/svg" width="3300" height="2200">
 <g id="Notes">
  <text id="template-version" x="2730" y="186" style="font-size:13px">Template v.3.0</text>
 </g>
 <g id="Guides" style="stroke:#27AAE1;stroke-width:0.5">
  <line id="Baseline-S" {g(696)}/>
  <line id="Capline-S" {g(625.541)}/>
  <line id="Baseline-M" {g(1126)}/>
  <line id="Capline-M" {g(1055.54)}/>
  <line id="Baseline-L" {g(1556)}/>
  <line id="Capline-L" {g(1485.54)}/>
  <line id="left-margin-Regular-M" x1="{left}" x2="{left}" y1="1030.79" y2="1150.12"/>
  <line id="right-margin-Regular-M" x1="{left + width:.3f}" x2="{left + width:.3f}" y1="1030.79" y2="1150.12"/>
 </g>
 <g id="Symbols">
  <g id="Regular-M" transform="matrix(1 0 0 1 {left} 1126)">
   <path d="{d}"/>
  </g>
 </g>
</svg>
"""


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(text)


if __name__ == "__main__":
    assets = "App/Resources/Assets.xcassets"
    g = glyphs()
    # 18 pt template images; the glyph is ~16 pt tall inside the 24-unit box, like an SF Symbol
    tpl = '<svg xmlns="http://www.w3.org/2000/svg" width="18" height="18" viewBox="0 0 24 24"><path fill="#000"%s d="%s"/></svg>\n'
    write(f"{assets}/MenuBarIdle.imageset/menubar-idle.svg", tpl % ("", to_d(g["idle"])))
    write(f"{assets}/MenuBarFired.imageset/menubar-fired.svg", tpl % ("", to_d(g["fired"])))
    write(f"{assets}/MenuBarPaused.imageset/menubar-paused.svg", tpl % (' fill-opacity=".45"', to_d(g["idle"])))
    # App icon layer: the outline hand plus the arcs, at a heavier 2.2 stroke so it holds at 32 px.
    # The .icon canvas is the full-bleed icon shape (1024), so the 24-unit glyph maps to
    # x * 31.07 + 139.2 (the drafts' 824 body scaled up to 1024).
    k = 1024 / 824
    write("App/Resources/AppIcon.icon/Assets/hand.svg",
          '<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024"><path fill="#16181d" d="%s"/></svg>\n'
          % to_d(glyphs(w=2.2)["icon"], 25 * k, 112 * k, 112 * k))
    for name, key in SYMBOLS.items():
        write(f"{assets}/{name}.symbolset/{name}.svg", symbol_svg(g[key]))
        write(f"{assets}/{name}.symbolset/Contents.json",
              '{\n  "info" : {\n    "author" : "xcode",\n    "version" : 1\n  },\n  "symbols" : [\n'
              f'    {{\n      "filename" : "{name}.svg",\n      "idiom" : "universal"\n    }}\n  ]\n}}\n')
    print("wrote menu-bar template images, custom symbols and the app icon layer")
