"""Record Player — launch film (18 s, 1920x1080, 60 fps).

A Cinetic Studio film: one visual rule — the colour of the record is pulled
from the cover, and that colour becomes the light of the whole frame.

The interface shown here is a measured reconstruction drawn from code, built
from the Record Player app's real layouts (Mac library window, iPhone library,
iPhone landscape player, Mac lock screen player). Demo content comes from the
app's DemoCatalog. All artwork is original. Cinetic Studio's stage toolkit is
vendored in tools/cinetic-studio (MIT).

Usage:
    python film.py still 3.6 8.3 12.5          # PNG stills at given seconds -> out/
    python film.py sheet 0.8 3.0 6.1 8.6 10.4 13.8 16.8   # contact sheet -> out/sheet.png
    python film.py preview 100 220             # frames [start, stop) -> out/preview.mp4
    python film.py render                      # full picture -> out/picture.mp4
"""

from functools import lru_cache
from math import cos, pi, radians, sin, sqrt
from pathlib import Path
import sys

import cv2
import numpy as np
import skia as sk
import uharfbuzz as hb

HERE = Path(__file__).resolve().parent
ASSETS = HERE / "assets"
COVERS = ASSETS / "covers"
OUT = HERE / "out"
STAGE_DIR = str(HERE / "tools" / "cinetic-studio" / "scripts")
if STAGE_DIR not in sys.path:
    sys.path.insert(0, STAGE_DIR)

W, H, FPS, DURATION = 1920, 1080, 60, 18.0
FONT = "/System/Library/Fonts/SFNS.ttf"
FONT_ROUND = "/System/Library/Fonts/SFNSRounded.ttf"
PINK = (250, 45, 106)
WHITE = (245, 239, 230)
INK = (21, 21, 26)
SAMP = sk.SamplingOptions(sk.FilterMode.kLinear, sk.MipmapMode.kLinear)

# shot boundaries in frames
F_LIB, F_LAND, F_LOCK, F_END, F_TOTAL = 144, 468, 684, 936, 1080
# musical hit points (seconds), 100 BPM
T_CLICK, T_NEXT, T_TAP = 3.30, 9.82, 6.02
T_SWEEP_A, T_SWEEP_B = 3.30, 9.86
T_LOCK_NEXT = 12.86

# photo mode: stills for docs get no headline copy and no cursor
SILENT_COPY = False
HIDE_CURSOR = False
PHOTOS = HERE / "photos"


# ------------------------------------------------------------------ helpers


def c01(x):
    return max(0.0, min(1.0, x))


def ease(x):
    x = c01(x)
    return x * x * x * (x * (x * 6 - 15) + 10)


def ease_out(x):
    x = c01(x)
    return 1 - (1 - x) ** 3


def ease_in(x):
    x = c01(x)
    return x**3


def span(t, a, b, fn=ease):
    if b <= a:
        return 1.0 if t >= b else 0.0
    return fn(c01((t - a) / (b - a)))


def mix(a, b, p):
    return a + (b - a) * p


def hex_rgb(h):
    h = h.lstrip("#")
    return (int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16))


def skcol(rgb, a=1.0):
    a = c01(a)
    return (int(a * 255) << 24) | (rgb[0] << 16) | (rgb[1] << 8) | rgb[2]


def mix_rgb(a, b, p):
    return tuple(int(round(mix(x, y, p))) for x, y in zip(a, b))


AC = {
    "coral": dict(primary=(255, 122, 77), secondary=(255, 61, 110), light=(255, 201, 168),
                  glow1=(255, 106, 61), glow2=(214, 40, 90),
                  label=((255, 211, 110), (255, 122, 77), (255, 46, 99))),
    "ocean": dict(primary=(53, 198, 204), secondary=(47, 123, 232), light=(189, 244, 238),
                  glow1=(23, 166, 181), glow2=(37, 99, 217),
                  label=((156, 242, 230), (34, 184, 196), (47, 111, 224))),
    "violet": dict(primary=(165, 107, 255), secondary=(226, 75, 196), light=(232, 212, 255),
                   glow1=(124, 77, 255), glow2=(214, 59, 192),
                   label=((255, 196, 107), (184, 92, 255), (226, 75, 192))),
    "brand": dict(primary=(255, 60, 130), secondary=(70, 120, 255), light=(255, 205, 224),
                  glow1=(255, 45, 106), glow2=(47, 98, 255),
                  label=((255, 160, 200), (200, 90, 255), (70, 130, 255))),
}


def mix_acc(a, b, p):
    out = {}
    for k in a:
        if isinstance(a[k][0], tuple):
            out[k] = tuple(mix_rgb(x, y, p) for x, y in zip(a[k], b[k]))
        else:
            out[k] = mix_rgb(a[k], b[k], p)
    return out


def accent(t):
    """One accent per moment; sweeps on the beat of each track change."""
    if t < T_SWEEP_A:
        return AC["coral"]
    if t < T_SWEEP_A + 0.95:
        return mix_acc(AC["coral"], AC["ocean"], ease((t - T_SWEEP_A) / 0.95))
    if t < T_SWEEP_B:
        return AC["ocean"]
    if t < T_SWEEP_B + 0.86:
        return mix_acc(AC["ocean"], AC["violet"], ease((t - T_SWEEP_B) / 0.86))
    if t < T_LOCK_NEXT:
        return AC["violet"]
    if t < T_LOCK_NEXT + 0.86:
        return mix_acc(AC["violet"], AC["coral"], ease((t - T_LOCK_NEXT) / 0.86))
    return AC["coral"]


TRACKS = {
    "last_light": dict(cover="last_light", title="Afterglow", artist="The Night Lines", album="Last Light",
                       duration="4:31", label="LAST LIGHT"),
    "low_tide": dict(cover="low_tide", title="Blue Hours", artist="Mara Vale", album="Low Tide",
                     duration="4:05", label="LOW TIDE"),
    "mirage": dict(cover="mirage", title="Half Awake", artist="Common Places", album="Mirage",
                   duration="3:52", label="MIRAGE"),
}

SIDEBAR_ROWS = [
    ("Night Drive", "Playlist · 32 songs", "night_drive"),
    ("Slow Sunday", "Playlist · 18 songs", "slow_sunday"),
    ("Friends on Aux", "Playlist · 47 songs", "friends_aux"),
    ("New Discoveries", "Playlist · 25 songs", "new_discoveries"),
    ("Last Light", "The Night Lines", "last_light"),
    ("Low Tide", "Mara Vale", "low_tide"),
    ("Mirage", "Common Places", "mirage"),
]


def spin(t):
    """Record rotation in degrees; one turn every 5.3 s."""
    return 68.0 * t


@lru_cache(maxsize=None)
def img(name):
    p = ASSETS / name
    if not p.exists():
        p = COVERS / name
    return sk.Image.open(str(p)).withDefaultMipmaps()


# ------------------------------------------------------------------ text


@lru_cache(maxsize=32)
def font_instance(file, axes_tuple):
    """HarfBuzz font + matching Skia typeface at the requested variable-font axes."""
    data = Path(file).read_bytes()
    face = hb.Face(data)
    tf = sk.Typeface.MakeFromData(sk.Data.MakeWithCopy(data))
    hb_font = hb.Font(face)
    if axes_tuple:
        hb_font.set_variations(dict(axes_tuple))
        position = sk.FontArguments.VariationPosition
        coords = position.Coordinates(
            [position.Coordinate(int.from_bytes(k.encode("ascii"), "big"), v) for k, v in axes_tuple]
        )
        args = sk.FontArguments().setVariationDesignPosition(position(coords))
        tf = tf.makeClone(args)
    return hb_font, sk.Font(tf, face.upem), face.upem


@lru_cache(maxsize=1024)
def text_shape(text, size, weight, rounded, tracking):
    """Outline a single line with HarfBuzz advances and Skia glyph paths.

    Returns (path, ink_width, ink_height). The ink's left edge sits at x = 0 and
    its vertical centre at y = 0, so callers only translate.
    """
    file = FONT_ROUND if rounded else FONT
    axes = [("wght", weight)]
    if not rounded:
        axes.append(("opsz", 96 if size >= 56 else 24))
    hb_font, sk_font, upem = font_instance(file, tuple(axes))
    buf = hb.Buffer()
    buf.add_str(text)
    buf.guess_segment_properties()
    hb.shape(hb_font, buf, {})
    run = sk.Path()
    pos = 0.0
    prev = None
    for info, p in zip(buf.glyph_infos, buf.glyph_positions):
        if prev is not None and info.cluster != prev:
            pos += upem * tracking
        path = sk_font.getPath(info.codepoint)
        if path is not None and not path.isEmpty():
            run.addPath(path, pos + p.x_offset, -p.y_offset)
        pos += p.x_advance
        prev = info.cluster
    b = run.computeTightBounds()
    centred = sk.Path()
    centred.addPath(run, -b.left(), -(b.top() + b.bottom()) * 0.5)
    scale = size / upem
    out = sk.Path()
    centred.transform(sk.Matrix.MakeAll(scale, 0, 0, 0, scale, 0, 0, 0, 1), out)
    l, t, r, bt = out.computeTightBounds()
    return out, r - l, bt - t


def text(c, s, x, y, size, weight=500, col=WHITE, alpha=1.0, rounded=False, tracking=0.0,
         align="c", rgb=None):
    if alpha <= 0.004 or not s:
        return 0.0
    path, w, h = text_shape(s, size, weight, rounded, tracking)
    if rgb is not None:
        colour = skcol(rgb, alpha)
    elif isinstance(col, str):
        colour = skcol(hex_rgb(col), alpha)
    else:
        colour = skcol(col, alpha)
    dx = -w / 2 if align == "c" else (0.0 if align == "l" else -w)
    c.save()
    c.translate(x + dx, y)
    c.drawPath(path, sk.Paint(Color=colour, AntiAlias=True))
    c.restore()
    return w


# ------------------------------------------------------------------ paints / primitives


def rrect(c, x, y, w, h, r, fill=None, stroke=None, sw=1.0, alpha=1.0, blend=None, shader=None):
    path = sk.Path()
    path.addRRect(sk.RRect.MakeRectXY(sk.Rect.MakeXYWH(x, y, w, h), r, r))
    if fill is not None or shader is not None:
        p = sk.Paint(AntiAlias=True, Color=skcol(fill, alpha) if fill is not None else 0, Shader=shader)
        if blend is not None:
            p.setBlendMode(blend)
        c.drawPath(path, p)
    if stroke is not None:
        p = sk.Paint(AntiAlias=True, Color=skcol(stroke, alpha), Style=sk.Paint.kStroke_Style, StrokeWidth=sw)
        c.drawPath(path, p)
    return path


def circle(c, x, y, r, fill=None, alpha=1.0, stroke=None, sw=2.0, blend=None, shader=None):
    if fill is not None or shader is not None:
        p = sk.Paint(AntiAlias=True, Color=skcol(fill, alpha) if fill is not None else 0, Shader=shader)
        if blend is not None:
            p.setBlendMode(blend)
        c.drawCircle(x, y, r, p)
    if stroke is not None:
        p = sk.Paint(AntiAlias=True, Color=skcol(stroke, alpha), Style=sk.Paint.kStroke_Style,
                     StrokeWidth=sw, StrokeCap=sk.Paint.kRound_Cap)
        c.drawCircle(x, y, r, p)


def linear(p0, p1, stops):
    return sk.GradientShader.MakeLinear(points=[sk.Point(*p0), sk.Point(*p1)],
                                        colors=[skcol(rgb, a) for rgb, a in stops],
                                        positions=[p for _, p in stops])


def radial(center, radius, stops):
    return sk.GradientShader.MakeRadial(center=sk.Point(*center), radius=radius,
                                        colors=[skcol(rgb, a) for rgb, a in stops],
                                        positions=[p for _, p in stops])


def glow(c, x, y, r, rgb_col, alpha, plus=True):
    if alpha <= 0.003:
        return
    shader = sk.GradientShader.MakeRadial(center=sk.Point(x, y), radius=r,
                                          colors=[skcol(rgb_col, alpha), skcol(rgb_col, alpha * 0.52),
                                                  skcol(rgb_col, alpha * 0.14), skcol(rgb_col, 0.0)],
                                          positions=[0, 0.36, 0.72, 1])
    p = sk.Paint(AntiAlias=True, Shader=shader)
    if plus:
        p.setBlendMode(sk.BlendMode.kPlus)
    c.drawPaint(p)


def vignette(c, strength=0.55, cx=W / 2, cy=H / 2, inner=380, outer=1180):
    shader = sk.GradientShader.MakeRadial(center=sk.Point(cx, cy), radius=outer,
                                          colors=[skcol((0, 0, 0), 0), skcol((0, 0, 0), strength * 0.45),
                                                  skcol((0, 0, 0), strength)],
                                          positions=[inner / outer, 0.66, 1])
    c.drawPaint(sk.Paint(AntiAlias=True, Shader=shader))


def draw_bg(c, acc, t, base=(11, 10, 16), strength=1.0, bg_image=None, bg_alpha=0.5, drift=1.0):
    c.clear(skcol(base))
    if bg_image is not None and bg_alpha > 0:
        im = img(bg_image)
        p = sk.Paint()
        p.setAlphaf(bg_alpha)
        p.setBlendMode(sk.BlendMode.kPlus)
        c.drawImageRect(im, sk.Rect.MakeWH(im.width(), im.height()), sk.Rect.MakeXYWH(-60, -34, W + 120, H + 68), SAMP, p)
    d = drift
    glow(c, 0.24 * W + 70 * sin(t * 0.42 + 0.8) * d, 0.36 * H + 46 * cos(t * 0.36) * d, 900, acc["glow1"], 0.46 * strength)
    glow(c, 0.80 * W + 80 * cos(t * 0.38 + 1.9) * d, 0.74 * H + 54 * sin(t * 0.31 + 0.4) * d, 980, acc["glow2"], 0.46 * strength)
    glow(c, 0.50 * W, 0.52 * H, 620, acc["primary"], 0.16 * strength)
    vignette(c, 0.62)


def draw_image(c, im, x, y, w, h, alpha=1.0, blend=None):
    if alpha <= 0.004:
        return
    p = sk.Paint()
    p.setAlphaf(c01(alpha))
    if blend is not None:
        p.setBlendMode(blend)
    c.drawImageRect(im, sk.Rect.MakeWH(im.width(), im.height()), sk.Rect.MakeXYWH(x, y, w, h), SAMP, p)


def soft_shadow(c, cx, cy, rx, ry, alpha=0.5):
    c.save()
    c.translate(cx, cy)
    c.scale(1.0, ry / rx)
    shader = sk.GradientShader.MakeRadial(center=sk.Point(0, 0), radius=rx,
                                          colors=[skcol((0, 0, 0), alpha), skcol((0, 0, 0), alpha * 0.55),
                                                  skcol((0, 0, 0), 0.0)], positions=[0, 0.55, 1])
    c.drawPaint(sk.Paint(Shader=shader))
    c.restore()


# ------------------------------------------------------------------ icons


def icon(c, name, x, y, s, rgb_col=WHITE, alpha=1.0, sw=0.16):
    if alpha <= 0.004:
        return
    colour = skcol(rgb_col, alpha)
    stroke = sk.Paint(AntiAlias=True, Color=colour, Style=sk.Paint.kStroke_Style, StrokeWidth=sw * s,
                      StrokeCap=sk.Paint.kRound_Cap, StrokeJoin=sk.Paint.kRound_Join)
    fillp = sk.Paint(AntiAlias=True, Color=colour)
    c.save()
    c.translate(x, y)
    if name == "play":
        p = sk.Path()
        p.moveTo(-0.40 * s, -0.62 * s)
        p.lineTo(0.64 * s, 0)
        p.lineTo(-0.40 * s, 0.62 * s)
        p.close()
        c.drawPath(p, fillp)
    elif name == "pause":
        for dx in (-0.44, 0.10):
            path = sk.Path()
            path.addRRect(sk.RRect.MakeRectXY(sk.Rect.MakeXYWH(dx * s, -0.58 * s, 0.34 * s, 1.16 * s), 0.09 * s, 0.09 * s))
            c.drawPath(path, fillp)
    elif name == "prev":
        path = sk.Path()
        path.addRRect(sk.RRect.MakeRectXY(sk.Rect.MakeXYWH(-0.66 * s, -0.56 * s, 0.22 * s, 1.12 * s), 0.07 * s, 0.07 * s))
        c.drawPath(path, fillp)
        p = sk.Path()
        p.moveTo(0.64 * s, -0.58 * s)
        p.lineTo(-0.36 * s, 0)
        p.lineTo(0.64 * s, 0.58 * s)
        p.close()
        c.drawPath(p, fillp)
    elif name == "next":
        path = sk.Path()
        path.addRRect(sk.RRect.MakeRectXY(sk.Rect.MakeXYWH(0.44 * s, -0.56 * s, 0.22 * s, 1.12 * s), 0.07 * s, 0.07 * s))
        c.drawPath(path, fillp)
        p = sk.Path()
        p.moveTo(-0.64 * s, -0.58 * s)
        p.lineTo(0.36 * s, 0)
        p.lineTo(-0.64 * s, 0.58 * s)
        p.close()
        c.drawPath(p, fillp)
    elif name == "shuffle":
        for sign in (-1, 1):
            p = sk.Path()
            p.moveTo(-s, sign * 0.52 * s)
            p.lineTo(-0.35 * s, sign * 0.52 * s)
            p.cubicTo(0.1 * s, sign * 0.52 * s, 0.25 * s, -sign * 0.52 * s, 0.62 * s, -sign * 0.52 * s)
            p.lineTo(s, -sign * 0.52 * s)
            c.drawPath(p, stroke)
            a = sk.Path()
            a.moveTo(0.98 * s, -sign * 0.52 * s)
            a.lineTo(0.58 * s, -sign * 0.52 * s - 0.34 * s)
            a.lineTo(0.58 * s, -sign * 0.52 * s + 0.34 * s)
            a.close()
            c.drawPath(a, fillp)
    elif name == "repeat":
        for sign in (-1, 1):
            p = sk.Path()
            p.moveTo(-0.7 * s, sign * 0.5 * s)
            p.lineTo(0.5 * s, sign * 0.5 * s)
            p.quadTo(0.86 * s, sign * 0.5 * s, 0.86 * s, 0)
            p.quadTo(0.86 * s, -sign * 0.5 * s, 0.5 * s, -sign * 0.5 * s)
            p.lineTo(-0.3 * s, -sign * 0.5 * s)
            c.drawPath(p, stroke)
            a = sk.Path()
            a.moveTo(-0.86 * s, -sign * 0.5 * s)
            a.lineTo(-0.42 * s, -sign * 0.5 * s - 0.32 * s)
            a.lineTo(-0.42 * s, -sign * 0.5 * s + 0.32 * s)
            a.close()
            c.drawPath(a, fillp)
    elif name == "queue":
        for i, yy in enumerate((-0.5, 0.0, 0.5)):
            p = sk.Path()
            p.moveTo(-0.72 * s, yy * s)
            p.lineTo(0.18 * s if i == 0 else 0.52 * s, yy * s)
            c.drawPath(p, stroke)
        a = sk.Path()
        a.moveTo(0.34 * s, -0.16 * s)
        a.lineTo(0.86 * s, 0.16 * s)
        a.lineTo(0.34 * s, 0.48 * s)
        a.close()
        c.drawPath(a, fillp)
    elif name == "gear":
        c.drawCircle(0, 0, 0.34 * s, stroke)
        for i in range(8):
            a = i * pi / 4
            c.drawLine(cos(a) * 0.42 * s, sin(a) * 0.42 * s, cos(a) * 0.72 * s, sin(a) * 0.72 * s, stroke)
        c.drawCircle(0, 0, 0.1 * s, fillp)
    elif name == "grid":
        for dx in (-1, 1):
            for dy in (-1, 1):
                path = sk.Path()
                path.addRRect(sk.RRect.MakeRectXY(sk.Rect.MakeXYWH(dx * 0.42 * s - 0.34 * s, dy * 0.42 * s - 0.34 * s, 0.68 * s, 0.68 * s), 0.16 * s, 0.16 * s))
                c.drawPath(path, fillp)
    elif name == "record":
        c.drawCircle(0, 0, 0.62 * s, stroke)
        c.drawCircle(0, 0, 0.2 * s, fillp)
    elif name == "lock":
        path = sk.Path()
        path.addRRect(sk.RRect.MakeRectXY(sk.Rect.MakeXYWH(-0.44 * s, -0.06 * s, 0.88 * s, 0.68 * s), 0.16 * s, 0.16 * s))
        c.drawPath(path, fillp)
        arc = sk.Rect.MakeLTRB(-0.28 * s, -0.56 * s, 0.28 * s, 0.22 * s)
        c.drawArc(arc, 180, 180, False, stroke)
        c.drawCircle(0, 0.24 * s, 0.08 * s, sk.Paint(Color=skcol((0, 0, 0), alpha * 0.6), AntiAlias=True))
    elif name == "search":
        c.drawCircle(-0.14 * s, -0.14 * s, 0.44 * s, stroke)
        c.drawLine(0.22 * s, 0.22 * s, 0.68 * s, 0.68 * s, stroke)
    elif name == "sparkle":
        star = sk.Path()
        pts = []
        for i in range(8):
            a = -pi / 2 + i * pi / 4
            r = 0.9 * s if i % 2 == 0 else 0.26 * s
            pts.append((cos(a) * r, sin(a) * r))
        star.moveTo(*pts[0])
        for i in range(8):
            p1, p2 = pts[i], pts[(i + 1) % 8]
            star.quadTo((p1[0] + p2[0]) * 0.34, (p1[1] + p2[1]) * 0.34, p2[0], p2[1])
        star.close()
        c.drawPath(star, fillp)
    elif name == "xmark":
        c.drawLine(-0.5 * s, -0.5 * s, 0.5 * s, 0.5 * s, stroke)
        c.drawLine(0.5 * s, -0.5 * s, -0.5 * s, 0.5 * s, stroke)
    elif name == "lyrics":
        path = sk.Path()
        path.addRRect(sk.RRect.MakeRectXY(sk.Rect.MakeXYWH(-0.78 * s, -0.6 * s, 1.56 * s, 1.06 * s), 0.3 * s, 0.3 * s))
        c.drawPath(path, stroke)
        tail = sk.Path()
        tail.moveTo(-0.34 * s, 0.44 * s)
        tail.lineTo(-0.5 * s, 0.78 * s)
        tail.lineTo(0.0 * s, 0.46 * s)
        c.drawPath(tail, stroke)
        for yy, ww in ((-0.2, 0.36), (0.16, 0.24)):
            p = sk.Path()
            p.moveTo(-ww * s, yy * s)
            p.lineTo(ww * s, yy * s)
            c.drawPath(p, stroke)
    elif name == "tune":
        for yy, kx in ((-0.46, -0.28), (0.0, 0.3), (0.46, -0.02)):
            p = sk.Path()
            p.moveTo(-0.7 * s, yy * s)
            p.lineTo(0.7 * s, yy * s)
            c.drawPath(p, stroke)
            c.drawCircle(kx * s, yy * s, 0.2 * s, fillp)
    c.restore()


def cursor(c, x, y, scale=1.0, alpha=1.0):
    if alpha <= 0.004:
        return
    c.save()
    c.translate(x, y)
    c.scale(scale, scale)
    p = sk.Path()
    pts = [(0, 0), (0, 25.5), (6.6, 19.8), (10.9, 29.4), (14.7, 27.6), (10.4, 18.2), (18.6, 18.2)]
    p.moveTo(*pts[0])
    for q in pts[1:]:
        p.lineTo(*q)
    p.close()
    # soft drop shadow
    for i, (dx, dy, a) in enumerate(((2.0, 3.0, 0.22), (1.2, 1.8, 0.3))):
        c.save()
        c.translate(dx, dy)
        c.drawPath(p, sk.Paint(AntiAlias=True, Color=skcol((0, 0, 0), a * alpha)))
        c.restore()
    c.drawPath(p, sk.Paint(AntiAlias=True, Color=skcol((255, 255, 255), alpha)))
    c.drawPath(p, sk.Paint(AntiAlias=True, Color=skcol((18, 15, 22), 0.92 * alpha), Style=sk.Paint.kStroke_Style,
                           StrokeWidth=2.1, StrokeJoin=sk.Paint.kRound_Join))
    c.restore()


def ripple(c, x, y, p, rgb_col=WHITE, r0=8, r1=44, alpha=0.6, sw=3.0):
    if p <= 0 or p >= 1:
        return
    r = mix(r0, r1, ease_out(p))
    a = alpha * (1 - p) ** 1.6
    circle(c, x, y, r, stroke=rgb_col, alpha=a, sw=sw)
    circle(c, x, y, r * 0.55, fill=rgb_col, alpha=a * 0.22)


# ------------------------------------------------------------------ record, sleeve, tonearm


def draw_cover(c, name, x, y, size, radius, alpha=1.0, sheen=True):
    """Draw the square cover art with x, y at the top-left."""
    if alpha <= 0.004:
        return
    c.save()
    path = sk.Path()
    path.addRRect(sk.RRect.MakeRectXY(sk.Rect.MakeXYWH(x, y, size, size), radius, radius))
    c.clipPath(path, doAntiAlias=True)
    draw_image(c, img(f"covers/{name}.png"), x, y, size, size, alpha)
    if sheen:
        p = sk.Paint(Shader=linear((x, y), (x + size, y + size), [((255, 255, 255), 0.10 * alpha), ((255, 255, 255), 0.0),
                                                                   ((0, 0, 0), 0.16 * alpha)]))
        c.drawRect(sk.Rect.MakeXYWH(x, y, size, size), p)
    c.restore()


def draw_sleeve(c, cx, cy, side, angle, cover, alpha=1.0, label=None):
    if alpha <= 0.004:
        return
    c.save()
    c.translate(cx, cy)
    c.rotate(angle)
    half = side / 2
    # printed edge: a soft dark fall-off and a thin highlight so it reads as a jacket
    draw_cover(c, cover, -half, -half, side, side * 0.035, alpha)
    rrect(c, -half, -half, side, side, side * 0.035, stroke=(255, 255, 255), alpha=0.16 * alpha, sw=max(1.0, side * 0.004))
    c.restore()


def draw_record(c, cx, cy, R, angle, label, alpha=1.0, title_text=None, with_shadow=True, glow_acc=None,
                glow_alpha=0.30):
    if alpha <= 0.004:
        return
    if glow_acc is not None and glow_alpha > 0:
        glow(c, cx, cy, R * 1.9, glow_acc["primary"], glow_alpha * alpha)
    if with_shadow:
        soft_shadow(c, cx + 0.03 * R, cy + 0.09 * R, R * 1.16, R * 1.16, 0.48 * alpha)
    c.save()
    c.translate(cx, cy)
    c.rotate(angle)
    v = img("vinyl.png")
    p = sk.Paint()
    p.setAlphaf(alpha)
    c.drawImageRect(v, sk.Rect.MakeWH(v.width(), v.height()), sk.Rect.MakeXYWH(-R, -R, 2 * R, 2 * R), SAMP, p)
    # label
    lr = 0.378 * R
    if alpha > 0.02:
        shader = sk.GradientShader.MakeLinear(points=[sk.Point(-lr, -lr), sk.Point(lr, lr)],
                                              colors=[skcol(label[0], alpha), skcol(label[1], alpha), skcol(label[2], alpha)],
                                              positions=[0.0, 0.48, 1.0])
        c.drawCircle(0, 0, lr, sk.Paint(AntiAlias=True, Shader=shader))
        c.drawCircle(0, 0, lr * 0.955, sk.Paint(AntiAlias=True, Color=skcol((20, 12, 26), 0.30 * alpha),
                                                Style=sk.Paint.kStroke_Style, StrokeWidth=max(1.0, 0.022 * R)))
        # sheen across the label
        c.save()
        clip = sk.Path()
        clip.addCircle(0, 0, lr)
        c.clipPath(clip, doAntiAlias=True)
        c.drawPaint(sk.Paint(Shader=linear((-lr, -lr), (lr, lr), [((255, 255, 255), 0.20 * alpha), ((255, 255, 255), 0.0),
                                                                  ((0, 0, 0), 0.14 * alpha)])))
        c.restore()
        if title_text and R >= 120:
            text(c, title_text, 0, -0.20 * lr, lr * 0.26, weight=800, col=(22, 16, 30), alpha=0.9 * alpha, rounded=True)
            text(c, "SIDE A  ·  33⅓ RPM", 0, 0.12 * lr, lr * 0.155, weight=700, col=(22, 16, 30), alpha=0.72 * alpha)
            text(c, "RECORD PLAYER", 0, 0.40 * lr, lr * 0.13, weight=700, col=(22, 16, 30), alpha=0.55 * alpha, tracking=0.14)
    c.restore()
    # rim
    c.drawCircle(cx, cy, R - 1.0, sk.Paint(AntiAlias=True, Color=skcol((255, 255, 255), 0.13 * alpha),
                                          Style=sk.Paint.kStroke_Style, StrokeWidth=max(1.2, R * 0.008)))


def draw_tonearm(c, px, py, unit, arm_len, angle_deg, accent_rgb, alpha=1.0, show_base=True):
    """Silver tonearm. (px, py) is the pivot; `arm_len` is the reach from pivot to the stylus tip,
    and `angle_deg` is measured from straight down. Same geometry as the app's TonearmGeometry."""
    if alpha <= 0.004:
        return
    L = arm_len
    head_len = 0.170 * unit
    tube_end = L - head_len - 0.030 * unit
    bow = 0.050 * unit
    c.save()
    c.translate(px, py)
    # soft shadow under the arm
    c.save()
    c.translate(0.045 * unit, 0.065 * unit)
    c.rotate(angle_deg)
    sp = sk.Path()
    sp.moveTo(0, 0)
    sp.cubicTo(bow, tube_end * 0.34, -bow, tube_end * 0.68, 0, tube_end)
    c.drawPath(sp, sk.Paint(AntiAlias=True, Color=skcol((0, 0, 0), 0.18 * alpha), Style=sk.Paint.kStroke_Style,
                            StrokeWidth=0.050 * unit, StrokeCap=sk.Paint.kRound_Cap))
    c.restore()
    c.rotate(angle_deg)

    def arm_path(ox=0.0, oy=0.0):
        p = sk.Path()
        p.moveTo(ox, oy)
        p.cubicTo(ox + bow, tube_end * 0.34 + oy, ox - bow, tube_end * 0.68 + oy, ox, tube_end + oy)
        return p

    # counterweight behind the pivot
    c.save()
    c.translate(0.0, -0.100 * unit)
    path = sk.Path()
    path.addRRect(sk.RRect.MakeRectXY(sk.Rect.MakeXYWH(-0.052 * unit, -0.090 * unit, 0.104 * unit, 0.160 * unit),
                                      0.028 * unit, 0.028 * unit))
    c.drawPath(path, sk.Paint(AntiAlias=True, Shader=linear((-0.052 * unit, 0), (0.052 * unit, 0),
                                                            [((226, 230, 238), alpha), ((152, 160, 174), alpha), ((96, 103, 116), alpha)])))
    c.drawPath(path, sk.Paint(AntiAlias=True, Color=skcol((24, 26, 32), 0.55 * alpha), Style=sk.Paint.kStroke_Style, StrokeWidth=0.010 * unit))
    rrect(c, -0.030 * unit, -0.098 * unit, 0.060 * unit, 0.022 * unit, 0.010 * unit, fill=(52, 56, 66), alpha=0.9 * alpha)
    c.restore()

    # tube: dark outline, silver body, crisp highlight
    for sw_, rgb_, a_, ox in ((0.050, (38, 42, 50), 0.85, 0.0), (0.036, (196, 203, 214), 1.0, 0.0),
                              (0.011, (255, 255, 255), 0.80, -0.009 * unit)):
        c.drawPath(arm_path(ox, 0), sk.Paint(AntiAlias=True, Color=skcol(rgb_, a_ * alpha), Style=sk.Paint.kStroke_Style,
                                              StrokeWidth=sw_ * unit, StrokeCap=sk.Paint.kRound_Cap))

    # headshell: sits at the end of the tube; the stylus tip reaches exactly arm_len
    c.save()
    c.translate(0.0, tube_end)
    c.rotate(-8.0)
    path = sk.Path()
    path.addRRect(sk.RRect.MakeRectXY(sk.Rect.MakeXYWH(-0.046 * unit, -0.016 * unit, 0.092 * unit, 0.156 * unit),
                                      0.022 * unit, 0.022 * unit))
    c.drawPath(path, sk.Paint(AntiAlias=True, Shader=linear((-0.046 * unit, 0), (0.046 * unit, 0),
                                                            [((232, 236, 244), alpha), ((156, 164, 178), alpha), ((104, 112, 126), alpha)])))
    c.drawPath(path, sk.Paint(AntiAlias=True, Color=skcol((26, 28, 34), 0.6 * alpha), Style=sk.Paint.kStroke_Style, StrokeWidth=0.011 * unit))
    for i in range(3):
        c.drawCircle(0.0, (0.014 + i * 0.042) * unit, 0.011 * unit, sk.Paint(AntiAlias=True, Color=skcol((34, 36, 44), 0.8 * alpha)))
    # stylus
    tip_y = (L - tube_end) / unit + 0.030
    c.drawLine(0.0, 0.140 * unit, 0.012 * unit, (tip_y + 0.012) * unit,
               sk.Paint(AntiAlias=True, Color=skcol((206, 212, 222), alpha), Style=sk.Paint.kStroke_Style,
                        StrokeWidth=0.014 * unit, StrokeCap=sk.Paint.kRound_Cap))
    c.drawCircle(0.012 * unit, tip_y * unit, 0.010 * unit, sk.Paint(AntiAlias=True, Color=skcol((30, 30, 36), alpha)))
    # finger lift
    c.drawLine(-0.040 * unit, 0.085 * unit, -0.095 * unit, 0.118 * unit,
               sk.Paint(AntiAlias=True, Color=skcol((206, 212, 222), alpha), Style=sk.Paint.kStroke_Style,
                        StrokeWidth=0.012 * unit, StrokeCap=sk.Paint.kRound_Cap))
    c.restore()

    # pivot base, drawn on top
    if show_base:
        r = 0.078 * unit
        c.drawCircle(0, 0, r, sk.Paint(AntiAlias=True, Shader=radial((-0.3 * r, -0.35 * r), r * 1.7,
                                                                     [((246, 248, 251), alpha), ((170, 177, 190), alpha), ((88, 95, 108), alpha)])))
        c.drawCircle(0, 0, r, sk.Paint(AntiAlias=True, Color=skcol((26, 28, 34), 0.55 * alpha), Style=sk.Paint.kStroke_Style, StrokeWidth=0.010 * unit))
        c.drawCircle(0, 0, r * 0.54, sk.Paint(AntiAlias=True, Color=skcol((52, 56, 66), 0.92 * alpha)))
        c.drawCircle(0, 0, r * 0.28, sk.Paint(AntiAlias=True, Shader=radial((-0.1 * r, -0.1 * r), r * 0.5,
                                                                          [((232, 236, 243), alpha), ((126, 134, 148), alpha)])))
    c.restore()


def draw_showcase(c, cx, cy, D, track, angle, arm_angle, acc, alpha=1.0):
    """Sleeve on the left, record on the right, tonearm over it. D = record diameter."""
    R = D / 2
    if alpha <= 0.004:
        return
    sleeve_side = 0.86 * D
    sleeve_cx = cx - 0.43 * D
    record_cx = cx + 0.36 * D
    soft_shadow(c, sleeve_cx + 0.02 * D, cy + 0.07 * D, 0.56 * D, 0.56 * D, 0.42 * alpha)
    draw_sleeve(c, sleeve_cx, cy, sleeve_side, -2.5, track["cover"], alpha)
    draw_record(c, record_cx, cy, R, angle, acc["label"], alpha, with_shadow=True,
                title_text=track["label"], glow_acc=acc, glow_alpha=0.26)
    # landscape tonearm geometry (from the app): pivot at (0.975, 0.055) of the record frame
    px = record_cx + 0.475 * D
    py = cy - 0.445 * D
    draw_tonearm(c, px, py, D, 0.76 * D, arm_angle, acc["primary"], alpha)


# ------------------------------------------------------------------ small UI parts


def progress_bar(c, cx, y, half, p, acc_rgb, alpha=1.0, knob=5.5, height=3.0, light=False):
    track_col = (255, 255, 255) if not light else (255, 255, 255)
    rrect(c, cx - half, y - height / 2, 2 * half, height, height / 2, fill=track_col, alpha=0.17 * alpha)
    w = max(0.0, 2 * half * c01(p))
    if w > 0.5:
        rrect(c, cx - half, y - height / 2, w, height, height / 2, fill=acc_rgb, alpha=alpha)
    circle(c, cx - half + w, y, knob, fill=acc_rgb, alpha=alpha)
    circle(c, cx - half + w, y, knob * 1.9, fill=acc_rgb, alpha=0.18 * alpha)


def headline(c, s, alpha=1.0, y=94, size=46, weight=600, rise=0.0, tracking=-0.005):
    if SILENT_COPY or alpha <= 0.004:
        return
    text(c, s, W / 2, y + rise, size, weight=weight, col=WHITE, alpha=alpha, tracking=tracking)


# ------------------------------------------------------------------ Mac library window

WIN_W, WIN_H = 1440, 880
SIDEBAR_W = 300
TOOLBAR_H = 46


def draw_mac_window(c, cx, cy, scale, t, acc, alpha=1.0, old_acc=None):
    """Draw the Mac app window centred at (cx, cy). Local coords are 1440 x 880."""
    s = scale
    soft_shadow(c, cx, cy + 40 * s, 820 * s, 560 * s, 0.55 * alpha)
    c.save()
    c.translate(cx - WIN_W * s / 2, cy - WIN_H * s / 2)
    c.scale(s, s)

    frame_path = sk.Path()
    frame_path.addRRect(sk.RRect.MakeRectXY(sk.Rect.MakeXYWH(0, 0, WIN_W, WIN_H), 16, 16))
    c.save()
    c.clipPath(frame_path, doAntiAlias=True)
    c.drawPaint(sk.Paint(Color=skcol((18, 17, 24), alpha)))

    # ---------------- detail (right)
    dx, dy, dw, dh = SIDEBAR_W, TOOLBAR_H, WIN_W - SIDEBAR_W, WIN_H - TOOLBAR_H
    c.save()
    detail_path = sk.Path()
    detail_path.addRect(sk.Rect.MakeXYWH(dx, dy, dw, dh))
    c.clipPath(detail_path, doAntiAlias=True)
    c.drawPaint(sk.Paint(Color=skcol((11, 10, 17), alpha)))
    glow(c, dx + 0.34 * dw + 40 * sin(t * 0.5), dy + 0.34 * dh, 560, acc["glow1"], 0.50 * alpha)
    glow(c, dx + 0.78 * dw + 50 * cos(t * 0.43 + 1), dy + 0.82 * dh, 600, acc["glow2"], 0.50 * alpha)
    glow(c, dx + 0.52 * dw, dy + 0.48 * dh, 430, acc["primary"], 0.18 * alpha)
    c.save()
    c.translate(dx + dw / 2, dy + dh / 2)
    c.scale(1.0, dh / dw)
    vign = sk.GradientShader.MakeRadial(center=sk.Point(0, 0), radius=0.62 * dw,
                                        colors=[skcol((0, 0, 0), 0), skcol((0, 0, 0), 0.30 * alpha), skcol((0, 0, 0), 0.62 * alpha)],
                                        positions=[0.5, 0.8, 1.0])
    c.drawPaint(sk.Paint(Shader=vign))
    c.restore()

    # header
    text(c, "VINYL", dx + 30, dy + 40, 22, weight=850, col=WHITE, alpha=alpha, rounded=True, tracking=0.16, align="l")
    text(c, "NOW PLAYING", dx + 31, dy + 64, 9.5, weight=700, col=WHITE, alpha=0.52 * alpha, tracking=0.2, align="l")
    # mode chip
    rrect(c, dx + dw - 30 - 96, dy + 27, 96, 30, 15, fill=(255, 255, 255), alpha=0.08 * alpha)
    rrect(c, dx + dw - 30 - 96, dy + 27, 96, 30, 15, stroke=(255, 255, 255), alpha=0.08 * alpha, sw=1.0)
    icon(c, "sparkle", dx + dw - 30 - 96 + 20, dy + 42, 5.2, WHITE, 0.8 * alpha)
    text(c, "Demo Mode", dx + dw - 30 - 96 + 32, dy + 42, 11, weight=600, col=WHITE, alpha=0.8 * alpha, align="l")

    # track state
    cur = "last_light" if t < T_CLICK else "low_tide"
    old = TRACKS["last_light"] if cur == "low_tide" else None
    track = TRACKS[cur]
    mix_p = ease(c01((t - T_CLICK) / 0.24)) if old is not None else 1.0

    # plinth + record + tonearm
    pcx, pcy, side = dx + dw / 2, dy + 364, 476
    soft_shadow(c, pcx, pcy + 36, side * 0.62, side * 0.5, 0.5 * alpha)
    plinth = sk.Path()
    plinth.addRRect(sk.RRect.MakeRectXY(sk.Rect.MakeXYWH(pcx - side / 2, pcy - side / 2, side, side), 46, 46))
    c.drawPath(plinth, sk.Paint(AntiAlias=True, Shader=linear((pcx - side / 2, pcy - side / 2), (pcx + side / 2, pcy + side / 2),
                                                              [((44, 42, 56), alpha), ((24, 23, 33), alpha), ((13, 12, 19), alpha)])))
    c.drawPath(plinth, sk.Paint(AntiAlias=True, Color=skcol((255, 255, 255), 0.10 * alpha), Style=sk.Paint.kStroke_Style, StrokeWidth=1.6))
    rrect(c, pcx - side / 2 + 14, pcy - side / 2 + 14, side - 28, side - 28, 36, stroke=(255, 255, 255), alpha=0.05 * alpha, sw=1.2)
    # brushed top sheen
    c.save()
    c.clipPath(plinth, doAntiAlias=True)
    c.drawPaint(sk.Paint(Shader=linear((pcx - side / 2, pcy - side / 2), (pcx, pcy + side * 0.2),
                                       [((255, 255, 255), 0.08 * alpha), ((255, 255, 255), 0.0)])))
    c.restore()

    # corner details: deck screws and the speed label (TurntableView.cornerDetails)
    k = side / 450.0
    inset = 18 * k
    lx0, lx1 = pcx - side / 2 + inset, pcx + side / 2 - inset
    ty0, ty1 = pcy - side / 2 + inset, pcy + side / 2 - inset
    screw_r = 4.5 * k

    def deck_screw(sx, sy):
        circle(c, sx, sy, screw_r, fill=mix_rgb((205, 210, 222), (58, 62, 74), 0.45), alpha=0.9 * alpha)
        circle(c, sx, sy, screw_r, stroke=(10, 9, 14), alpha=0.55 * alpha, sw=1.2 * k)
        c.drawLine(sx - 0.55 * screw_r, sy + 0.22 * screw_r, sx + 0.55 * screw_r, sy - 0.22 * screw_r,
                   sk.Paint(AntiAlias=True, Color=skcol((16, 15, 22), 0.7 * alpha), Style=sk.Paint.kStroke_Style,
                            StrokeWidth=1.5 * k, StrokeCap=sk.Paint.kRound_Cap))

    deck_screw(lx0 + screw_r, ty0 + screw_r)
    deck_screw(lx1 - screw_r, ty0 + screw_r)
    deck_screw(lx1 - screw_r, ty1 - screw_r)
    dot_r = 3.5 * k
    label_y = ty1 - screw_r
    circle(c, lx0 + dot_r, label_y, dot_r, fill=acc["primary"], alpha=alpha)
    text(c, "33 1/3 RPM", lx0 + dot_r * 2 + 7 * k, label_y, 8.6 * k, weight=700, col=WHITE, alpha=0.62 * alpha, align="l")

    R = 0.37 * side
    rcx, rcy = pcx, pcy + 4
    glow(c, rcx, rcy, R * 1.9, acc["primary"], 0.22 * alpha)
    if old is not None and mix_p < 1.0:
        draw_record(c, rcx, rcy, R, spin(t), old_acc["label"], (1 - mix_p) * alpha, title_text=old["label"], with_shadow=False)
    draw_record(c, rcx, rcy, R, spin(t), acc["label"], (mix_p if old is not None else 1.0) * alpha,
                title_text=track["label"], with_shadow=True)
    draw_tonearm(c, rcx + 1.12 * R, rcy - 1.16 * R, R, 1.58 * R, 12.5, acc["primary"], alpha)

    # track text
    if old is not None and mix_p < 1.0:
        text(c, old["title"], pcx, dy + 658, 27, weight=750, col=WHITE, alpha=(1 - mix_p) * alpha, rounded=True)
        text(c, f"{old['artist']} — {old['album']}", pcx, dy + 688, 13.5, weight=500, col=WHITE, alpha=0.66 * (1 - mix_p) * alpha)
    text(c, track["title"], pcx, dy + 658, 27, weight=750, col=WHITE, alpha=(mix_p if old is not None else 1.0) * alpha, rounded=True)
    text(c, f"{track['artist']} — {track['album']}", pcx, dy + 688, 13.5, weight=500, col=WHITE,
         alpha=0.66 * (mix_p if old is not None else 1.0) * alpha)

    # progress
    prog = 0.34 if cur == "last_light" else 0.15 + 0.022 * (t - T_CLICK)
    half = 206
    progress_bar(c, pcx, dy + 716, half, prog, acc["primary"], alpha)
    text(c, "1:33" if cur == "last_light" else "0:37", pcx - half, dy + 735, 10.5, weight=500, col=WHITE, alpha=0.55 * alpha, align="l")
    text(c, track["duration"], pcx + half, dy + 735, 10.5, weight=500, col=WHITE, alpha=0.55 * alpha, align="r")

    # controls
    cy_ctl = dy + 772
    for dxp, name in ((-64, "prev"), (64, "next")):
        circle(c, pcx + dxp, cy_ctl, 17, fill=(255, 255, 255), alpha=0.08 * alpha)
        icon(c, name, pcx + dxp, cy_ctl, 8.5, WHITE, 0.92 * alpha)
    circle(c, pcx, cy_ctl, 22, fill=acc["primary"], alpha=alpha)
    circle(c, pcx, cy_ctl, 22, stroke=(255, 255, 255), alpha=0.18 * alpha, sw=1.0)
    icon(c, "pause", pcx, cy_ctl, 11.5, (16, 14, 20), alpha)
    # option pills: shuffle, repeat, Up Next, lyrics (MainWindowView.playbackOptions)
    for dxp, name, on in ((-81, "shuffle", False), (-27, "repeat", True), (27, "queue", False), (81, "lyrics", False)):
        rrect(c, pcx + dxp - 22, cy_ctl - 18, 44, 36, 18, fill=(255, 255, 255), alpha=(0.14 if on else 0.065) * alpha)
        rrect(c, pcx + dxp - 22, cy_ctl - 18, 44, 36, 18, stroke=acc["primary"] if on else (255, 255, 255),
              alpha=(0.55 if on else 0.08) * alpha, sw=1.0)
        icon(c, name, pcx + dxp, cy_ctl, 8.0, acc["primary"] if on else WHITE, (1.0 if on else 0.72) * alpha, sw=0.18)
    c.restore()

    # ---------------- sidebar
    c.drawRect(sk.Rect.MakeXYWH(0, TOOLBAR_H, SIDEBAR_W, WIN_H - TOOLBAR_H), sk.Paint(Color=skcol((15, 14, 22), alpha)))
    c.drawLine(SIDEBAR_W, TOOLBAR_H, SIDEBAR_W, WIN_H, sk.Paint(Color=skcol((255, 255, 255), 0.07 * alpha), StrokeWidth=1))
    # search
    rrect(c, 14, 58, 272, 34, 9, fill=(255, 255, 255), alpha=0.07 * alpha)
    icon(c, "search", 32, 75, 6.2, WHITE, 0.42 * alpha, sw=0.19)
    text(c, "Search library", 46, 75, 13, weight=500, col=WHITE, alpha=0.42 * alpha, align="l")
    # quick picks
    text(c, "QUICK PICKS", 14, 118, 10.5, weight=700, col=WHITE, alpha=0.44 * alpha, tracking=0.12, align="l")
    picks = [("Night Drive", "night_drive"), ("Slow Sunday", "slow_sunday"), ("Friends", "friends_aux"), ("Discover", "new_discoveries")]
    for i, (name, cover) in enumerate(picks):
        px = 14 + i * 68
        draw_cover(c, cover, px, 132, 60, 9, alpha)
        text(c, name, px, 204, 9.5, weight=600, col=WHITE, alpha=0.86 * alpha, align="l")
        text(c, "Pinned", px, 217, 8.5, weight=500, col=WHITE, alpha=0.42 * alpha, align="l")
    text(c, "LIBRARY", 14, 248, 10.5, weight=700, col=WHITE, alpha=0.44 * alpha, tracking=0.12, align="l")
    # rows
    row_h = 42
    hover_row = 5 if 3.05 <= t < 4.4 else None
    for i, (name, sub, cover) in enumerate(SIDEBAR_ROWS):
        ry = 260 + i * row_h
        rcy = ry + row_h / 2
        is_current = (i == 4 and cur == "last_light") or (i == 5 and cur == "low_tide")
        if is_current or i == hover_row:
            rrect(c, 8, ry + 2, 284, row_h - 4, 9, fill=acc["primary"] if is_current else (255, 255, 255),
                  alpha=(0.15 if is_current else 0.07) * alpha)
        draw_cover(c, cover, 16, rcy - 14, 28, 6, alpha)
        text(c, name, 52, rcy - 6.5, 12.5, weight=600, col=WHITE, alpha=(1.0 if is_current else 0.86) * alpha, align="l")
        text(c, sub, 52, rcy + 9, 10, weight=500, col=WHITE, alpha=0.48 * alpha, align="l")
        if is_current:
            ph = (t * 3.0 + i) % 2.0
            for b in range(3):
                hgt = 5 + 6.5 * abs(sin(ph * 2.2 + b * 1.15))
                rrect(c, 272 + b * 4.2, rcy - hgt / 2, 2.6, hgt, 1.3, fill=acc["primary"], alpha=alpha)
    text(c, "Demo library", 14, 858, 10, weight=500, col=WHITE, alpha=0.34 * alpha, align="l")

    # ---------------- toolbar
    c.drawRect(sk.Rect.MakeXYWH(0, 0, WIN_W, TOOLBAR_H), sk.Paint(Color=skcol((22, 21, 30), alpha)))
    c.drawLine(0, TOOLBAR_H, WIN_W, TOOLBAR_H, sk.Paint(Color=skcol((255, 255, 255), 0.06 * alpha), StrokeWidth=1))
    for i, col_ in enumerate(((255, 95, 87), (254, 188, 46), (40, 200, 64))):
        circle(c, 24 + i * 22, 23, 6.5, fill=col_, alpha=alpha)
    text(c, "Record Player", WIN_W / 2, 23, 13, weight=600, col=WHITE, alpha=0.62 * alpha)

    c.restore()
    # border
    c.drawPath(frame_path, sk.Paint(AntiAlias=True, Color=skcol((255, 255, 255), 0.12 * alpha), Style=sk.Paint.kStroke_Style, StrokeWidth=1.5))
    c.restore()


def window_point(cx, cy, scale, lx, ly):
    return (cx - WIN_W * scale / 2 + lx * scale, cy - WIN_H * scale / 2 + ly * scale)


# ------------------------------------------------------------------ iPhone library


def draw_iphone_library(c, cx, cy, w, angle, t, alpha=1.0, pressed=0.0):
    """iPhone portrait, 375 x 812 design points, scaled to width w. Light 'Your Records' library."""
    k = w / 375.0
    if alpha <= 0.004:
        return
    soft_shadow(c, cx + 6, cy + 26 * k + 20, 235 * k, 440 * k, 0.5 * alpha)
    c.save()
    c.translate(cx, cy)
    c.rotate(angle)
    c.scale(k, k)
    c.translate(-187.5, -406)
    # titanium frame
    fr = sk.Path()
    fr.addRRect(sk.RRect.MakeRectXY(sk.Rect.MakeXYWH(-11, -11, 397, 834), 62, 62))
    c.drawPath(fr, sk.Paint(AntiAlias=True, Shader=linear((-11, -11), (386, 823), [((92, 92, 102), alpha), ((44, 44, 52), alpha),
                                                                                    ((22, 22, 27), alpha), ((64, 64, 74), alpha)])))
    c.drawPath(fr, sk.Paint(AntiAlias=True, Color=skcol((255, 255, 255), 0.16 * alpha), Style=sk.Paint.kStroke_Style, StrokeWidth=1.4))
    # side buttons
    rrect(c, -14, 150, 4, 62, 2, fill=(50, 50, 58), alpha=alpha)
    rrect(c, -14, 230, 4, 62, 2, fill=(50, 50, 58), alpha=alpha)
    rrect(c, 385, 210, 4, 96, 2, fill=(50, 50, 58), alpha=alpha)

    # screen
    c.save()
    screen = sk.Path()
    screen.addRRect(sk.RRect.MakeRectXY(sk.Rect.MakeXYWH(0, 0, 375, 812), 51, 51))
    c.clipPath(screen, doAntiAlias=True)
    c.drawPaint(sk.Paint(Color=skcol((242, 242, 247), alpha)))

    # status bar
    text(c, "9:41", 30, 27, 14.5, weight=700, col=INK, alpha=alpha, align="l")
    for i in range(4):
        hgt = 4 + i * 2.2
        rrect(c, 284 + i * 4.4, 32 - hgt, 2.8, hgt, 1.0, fill=INK, alpha=0.9 * alpha)
    # wifi arcs
    c.save()
    c.translate(318, 26)
    for rr in (3.5, 7.5):
        arc = sk.Rect.MakeLTRB(-rr, 1.5 - rr, rr, 1.5 + rr)
        c.drawArc(arc, -135, 90, False, sk.Paint(AntiAlias=True, Color=skcol(INK, 0.9 * alpha), Style=sk.Paint.kStroke_Style,
                                                 StrokeWidth=2.0, StrokeCap=sk.Paint.kRound_Cap))
    c.drawCircle(0, 2.5, 1.4, sk.Paint(AntiAlias=True, Color=skcol(INK, 0.9 * alpha)))
    c.restore()
    rrect(c, 334, 20, 24, 12, 3.6, stroke=INK, alpha=0.5 * alpha, sw=1.2)
    rrect(c, 336.2, 22.2, 17.5, 7.6, 2.2, fill=INK, alpha=0.9 * alpha)
    rrect(c, 359, 23.5, 2.2, 5, 1.1, fill=INK, alpha=0.5 * alpha)
    # dynamic island
    rrect(c, 143, 11, 89, 27, 13.5, fill=(10, 10, 12), alpha=alpha)

    # large title
    text(c, "Your Records", 20, 88, 31, weight=800, col=INK, alpha=alpha, align="l", tracking=-0.01)
    # search field
    rrect(c, 20, 106, 335, 34, 10, fill=(227, 227, 233), alpha=alpha)
    icon(c, "search", 36, 123, 6.0, (110, 110, 120), alpha, sw=0.2)
    text(c, "Search Playlists", 48, 123, 13, weight=500, col=(110, 110, 120), alpha=alpha, align="l")
    # chips
    cx0 = 20.0
    for name, sel in (("Playlists", True), ("Albums", False), ("Liked Songs", False)):
        tw = text_shape(name, 12.5, 600, False, 0.0)[1]
        ww = tw + 28
        rrect(c, cx0, 152, ww, 30, 15, fill=PINK if sel else (230, 230, 236), alpha=alpha)
        text(c, name, cx0 + ww / 2, 167, 12.5, weight=600, col=(255, 255, 255) if sel else INK, alpha=alpha)
        cx0 += ww + 8
    # quick picks
    text(c, "Quick Picks", 20, 206, 16.5, weight=700, col=INK, alpha=alpha, align="l")
    picks = [("Low Tide", "low_tide"), ("Night Drive", "night_drive"), ("Slow Sunday", "slow_sunday"), ("Mirage", "mirage")]
    for i, (name, cover) in enumerate(picks):
        px = 20 + i * 104
        draw_cover(c, cover, px, 218, 88, 9, alpha)
        text(c, name, px + 1, 320, 10.5, weight=600, col=INK, alpha=0.92 * alpha, align="l")
        text(c, "Pinned", px + 1, 333, 9, weight=500, col=INK, alpha=0.45 * alpha, align="l")
    # grid
    items = [("last_light", "Last Light", "The Night Lines"), ("low_tide", "Low Tide", "Mara Vale"),
             ("mirage", "Mirage", "Common Places"), ("new_discoveries", "New Discoveries", "Record Player")]
    for i, (cover, title, sub) in enumerate(items):
        gx = 20 + (i % 2) * 179
        gy = 346 + (i // 2) * 198
        if cover == "low_tide" and pressed > 0:
            c.save()
            c.translate(gx + 78, gy + 78)
            c.scale(1 - 0.05 * pressed, 1 - 0.05 * pressed)
            c.translate(-(gx + 78), -(gy + 78))
            draw_cover(c, cover, gx, gy, 156, 10, alpha)
            c.restore()
        else:
            draw_cover(c, cover, gx, gy, 156, 10, alpha)
        text(c, title, gx + 1, gy + 170, 13, weight=600, col=INK, alpha=0.95 * alpha, align="l")
        text(c, sub, gx + 1, gy + 185, 11, weight=500, col=INK, alpha=0.5 * alpha, align="l")

    # tab bar
    c.drawRect(sk.Rect.MakeXYWH(0, 742, 375, 70), sk.Paint(Color=skcol((249, 249, 251), 0.96 * alpha)))
    c.drawLine(0, 742, 375, 742, sk.Paint(Color=skcol((0, 0, 0), 0.08 * alpha), StrokeWidth=1))
    for tx, name, label, active in ((62, "grid", "Library", True), (187.5, "record", "Turntable", False), (313, "gear", "Settings", False)):
        icon(c, name, tx, 758, 9.5, PINK if active else (142, 142, 150), alpha, sw=0.18)
        text(c, label, tx, 780, 9.5, weight=600 if active else 500, col=PINK if active else (142, 142, 150), alpha=alpha)
    rrect(c, 187.5 - 56, 796, 112, 4.5, 2.2, fill=(20, 20, 24), alpha=0.32 * alpha)
    # glass sheen
    c.drawPaint(sk.Paint(Shader=linear((0, 0), (260, 320), [((255, 255, 255), 0.10 * alpha), ((255, 255, 255), 0.0)])))
    c.restore()
    c.restore()


# ------------------------------------------------------------------ iPhone landscape (phone on the desk)

# The same iPhone as the library shot (375 x 812 pt), turned on its side: screen 812 x 375 pt,
# 11 pt bezel, 51 pt screen radius. Shown at 2x in the middle of the frame with the room around
# it, so the shot reads as a phone in landscape, not as a tablet screen.
LAND_W, LAND_H = 812.0, 375.0
LAND_SCALE = 2.0
LAND_TILT = -2.0
LAND_CX, LAND_CY = 960.0, 570.0


def landscape_layout():
    """Control capsule in landscape screen points (812 x 375)."""
    cy, h = 342.0, 48.0
    xs = {}
    x = 15.0
    xs["title"] = (x, cy - 6); xs["artist"] = (x, cy + 8); x += 92 + 8
    xs["prev"] = (x + 13, cy); x += 26 + 4
    xs["play"] = (x + 17, cy); x += 34 + 4
    xs["next"] = (x + 13, cy); x += 26 + 8
    xs["shuffle"] = (x + 11, cy); x += 22 + 4
    xs["repeat"] = (x + 11, cy); x += 22 + 4
    xs["queue"] = (x + 11, cy); x += 22 + 10
    xs["slider"] = (x + 50, cy - 3); x += 100 + 10
    xs["tune"] = (x + 14, cy); x += 28 + 16
    w = x
    x0 = LAND_W / 2 - w / 2
    L = {"capsule": (x0, cy - h / 2, w, h), "slider_half": 50.0}
    for k, (px, py) in xs.items():
        L[k] = (x0 + px, py)
    return L


def draw_landscape(c, t, acc, aux):
    """iPhone landscape player (7.8-11.4 s): the phone on its side in the dark room."""
    L = landscape_layout()
    draw_bg(c, acc, t, base=(10, 9, 14), strength=0.85)
    glow(c, LAND_CX, LAND_CY + 20, 980, acc["primary"], 0.10)

    # phone arrives formed on the cut, then settles
    z = 1.0 + 0.035 * (1 - ease_out(c01((t - 7.8) / 0.45)))
    soft_shadow(c, LAND_CX, LAND_CY + 400 * z, 760 * z, 46 * z, 0.50)

    c.save()
    c.translate(LAND_CX, LAND_CY)
    c.scale(z, z)
    c.rotate(LAND_TILT)
    c.scale(LAND_SCALE, LAND_SCALE)
    c.translate(-LAND_W / 2, -LAND_H / 2)

    # titanium body, same finish as the library phone
    body = sk.Path()
    body.addRRect(sk.RRect.MakeRectXY(sk.Rect.MakeXYWH(-11, -11, 834, 397), 62, 62))
    c.drawPath(body, sk.Paint(AntiAlias=True, Shader=linear((-11, -11), (823, 386), [((96, 96, 108), 1.0), ((48, 48, 57), 1.0),
                                                                                     ((24, 24, 30), 1.0), ((66, 66, 78), 1.0)])))
    c.drawPath(body, sk.Paint(AntiAlias=True, Color=skcol((255, 255, 255), 0.18), Style=sk.Paint.kStroke_Style, StrokeWidth=1.1))
    # side buttons: volume on the bottom edge, power on the top edge (portrait left -> bottom)
    rrect(c, 150, 385, 62, 4, 2, fill=(52, 52, 61))
    rrect(c, 230, 385, 62, 4, 2, fill=(52, 52, 61))
    rrect(c, 210, -14, 96, 4, 2, fill=(52, 52, 61))

    # screen
    scr = sk.Path()
    scr.addRRect(sk.RRect.MakeRectXY(sk.Rect.MakeXYWH(0, 0, LAND_W, LAND_H), 51, 51))
    c.save()
    c.clipPath(scr, doAntiAlias=True)
    c.drawPaint(sk.Paint(Color=skcol((10, 9, 16))))
    # backdrop: blurred cover + glows
    bx = -6 + 10 * sin(t * 0.3)
    if t < T_SWEEP_B:
        draw_image(c, img("bg_low_tide.png"), bx, -4, LAND_W + 12, LAND_H + 8, 0.44, sk.BlendMode.kPlus)
    else:
        mix_bg = ease(c01((t - T_SWEEP_B) / 0.7))
        if mix_bg < 0.999:
            draw_image(c, img("bg_low_tide.png"), bx, -4, LAND_W + 12, LAND_H + 8, 0.44 * (1 - mix_bg), sk.BlendMode.kPlus)
        draw_image(c, img("bg_mirage.png"), bx, -4, LAND_W + 12, LAND_H + 8, 0.44 * mix_bg, sk.BlendMode.kPlus)
    glow(c, 0.26 * LAND_W + 24 * sin(t * 0.5), 0.30 * LAND_H, 380, acc["glow1"], 0.42)
    glow(c, 0.80 * LAND_W + 28 * cos(t * 0.44 + 1), 0.74 * LAND_H, 390, acc["glow2"], 0.42)
    glow(c, 0.55 * LAND_W, 0.5 * LAND_H, 280, acc["primary"], 0.16)
    c.save()
    c.translate(LAND_W / 2, LAND_H / 2)
    c.scale(1.0, LAND_H / LAND_W)
    vg = sk.GradientShader.MakeRadial(center=sk.Point(0, 0), radius=0.62 * LAND_W,
                                      colors=[skcol((0, 0, 0), 0), skcol((0, 0, 0), 0.28), skcol((0, 0, 0), 0.62)], positions=[0.5, 0.8, 1.0])
    c.drawPaint(sk.Paint(Shader=vg))
    c.restore()

    # gentle push-in on the showcase and controls
    lpush = 1.0 + 0.016 * c01((t - 7.8) / 3.6)
    c.save()
    c.translate(LAND_W / 2, 168)
    c.scale(lpush, lpush)
    c.translate(-LAND_W / 2, -168)

    D = 272.0
    R = D / 2
    # showcase (arrives already formed on the cut, then settles)
    appear = ease_out(c01((t - 7.8) / 0.42))
    enter = 0.76 + 0.24 * appear
    cx, cy = LAND_W / 2 + (1 - appear) * -18, 176.0
    sleeve_side = 0.86 * D
    sleeve_cx, record_cx = cx - 0.43 * D, cx + 0.36 * D
    switching = t >= T_SWEEP_B
    old = TRACKS["low_tide"] if switching else None
    track = TRACKS["mirage"] if switching else TRACKS["low_tide"]
    mix_p = ease(c01((t - T_SWEEP_B) / 0.26)) if switching else 1.0
    arm_rest, arm_on = 2.0, 11.6
    arm_p = ease(c01((t - 8.08) / 0.42))
    arm_angle = mix(arm_rest, mix(arm_on, arm_on + 1.4, c01((t - 8.5) / 2.8)), arm_p)
    if t > 8.5:
        e = t - 8.5
        arm_angle += 0.55 * np.exp(-e * 10) * sin(e * 34)

    # burst on track change: a wave from the record
    wave = c01((t - T_SWEEP_B) / 0.62)
    if 0 < wave < 1:
        rr = mix(64, 360, ease_out(wave))
        circle(c, record_cx, cy, rr, stroke=mix_rgb(acc["light"], acc["primary"], 0.4), alpha=0.34 * (1 - wave) ** 1.5, sw=1.8)

    soft_shadow(c, sleeve_cx + 0.02 * D, cy + 0.07 * D, 0.56 * D, 0.56 * D, 0.42 * enter)
    glow(c, record_cx, cy, R * 1.9, acc["primary"], 0.26 * enter)
    if switching and mix_p < 0.999:
        a_old = 1 - mix_p
        draw_sleeve(c, sleeve_cx, cy, sleeve_side, -2.5, old["cover"], a_old)
        draw_record(c, record_cx, cy, R, spin(t), acc["label"], a_old, with_shadow=True, title_text=old["label"])
        pop = 1.0 + 0.04 * sin(pi * mix_p)
        c.save()
        c.translate(sleeve_cx, cy)
        c.scale(pop, pop)
        c.translate(-sleeve_cx, -cy)
        draw_sleeve(c, sleeve_cx, cy, sleeve_side, -2.5, track["cover"], mix_p)
        c.restore()
        draw_record(c, record_cx, cy, R, spin(t), acc["label"], mix_p, with_shadow=False, title_text=track["label"])
    else:
        draw_sleeve(c, sleeve_cx, cy, sleeve_side, -2.5, track["cover"], enter)
        draw_record(c, record_cx, cy, R, spin(t), acc["label"], enter, with_shadow=True, title_text=track["label"])
    draw_tonearm(c, record_cx + 0.475 * D, cy - 0.445 * D, D, 0.76 * D, arm_angle, acc["primary"], enter)

    # needle landing ripple at 8.5
    land = c01((t - 8.5) / 0.5)
    if 0 < land < 1:
        circle(c, record_cx + 0.335 * D, cy + 0.302 * D, mix(7, 54, ease_out(land)), stroke=(255, 255, 255),
               alpha=0.4 * (1 - land) ** 1.6, sw=1.7)

    # controls capsule
    cap_enter = 0.84 + 0.16 * ease_out(c01((t - 7.82) / 0.4))
    cap_alpha = 1.0
    c.save()
    c.translate(0, (1 - cap_enter) * 12)
    x0, y0, w0, h0 = L["capsule"]
    soft_shadow(c, LAND_W / 2, y0 + h0 + 5, 200, 12, 0.45 * cap_alpha)
    rrect(c, x0, y0, w0, h0, h0 / 2, fill=(22, 20, 32), alpha=0.62 * cap_alpha)
    rrect(c, x0, y0, w0, h0, h0 / 2, stroke=(255, 255, 255), alpha=0.16 * cap_alpha, sw=0.7)
    c.save()
    clip = sk.Path()
    clip.addRRect(sk.RRect.MakeRectXY(sk.Rect.MakeXYWH(x0, y0, w0, h0), h0 / 2, h0 / 2))
    c.clipPath(clip, doAntiAlias=True)
    c.drawPaint(sk.Paint(Shader=linear((x0, y0), (x0, y0 + h0), [((255, 255, 255), 0.12 * cap_alpha), ((255, 255, 255), 0.0)])))
    c.restore()

    tx, tcy = L["title"]
    ax, acy = L["artist"]
    if old is not None and mix_p < 1.0:
        text(c, old["title"], tx, tcy, 12.5, weight=700, col=WHITE, alpha=(1 - mix_p) * cap_alpha, align="l")
        text(c, old["artist"], ax, acy, 9.5, weight=500, col=WHITE, alpha=0.62 * (1 - mix_p) * cap_alpha, align="l")
    text(c, track["title"], tx, tcy, 12.5, weight=700, col=WHITE, alpha=(mix_p if old is not None else 1.0) * cap_alpha, align="l")
    text(c, track["artist"], ax, acy, 9.5, weight=500, col=WHITE, alpha=0.62 * (mix_p if old is not None else 1.0) * cap_alpha, align="l")

    icon(c, "prev", *L["prev"], 9.0, WHITE, 0.92 * cap_alpha)
    press = ease_out(c01((t - 9.82) / 0.12)) * (1 - ease(c01((t - 9.98) / 0.18))) if t >= 9.82 else 0.0
    circle(c, *L["play"], 17 * (1 - 0.08 * press), fill=acc["primary"], alpha=cap_alpha)
    icon(c, "pause", L["play"][0], L["play"][1], 8.6, (16, 14, 20), cap_alpha)
    icon(c, "next", *L["next"], 9.0, WHITE, 0.92 * cap_alpha)
    icon(c, "shuffle", *L["shuffle"], 8.2, WHITE, 0.82 * cap_alpha)
    icon(c, "repeat", *L["repeat"], 8.2, WHITE, 0.82 * cap_alpha)
    icon(c, "queue", *L["queue"], 8.2, WHITE, 0.82 * cap_alpha)
    sx, sy = L["slider"]
    sh = L["slider_half"]
    prog = (0.36 + 0.02 * (t - 7.8)) if track is TRACKS["low_tide"] else 0.08 + 0.03 * (t - T_SWEEP_B)
    rrect(c, sx - sh, sy - 1.5, 2 * sh, 2.6, 1.3, fill=WHITE, alpha=0.2 * cap_alpha)
    rrect(c, sx - sh, sy - 1.5, 2 * sh * c01(prog), 2.6, 1.3, fill=acc["primary"], alpha=cap_alpha)
    circle(c, sx - sh + 2 * sh * c01(prog), sy - 0.2, 4.0, fill=acc["primary"], alpha=cap_alpha)
    text(c, "1:34" if track is TRACKS["low_tide"] else "0:18", sx - sh, sy + 11, 7.6, weight=500, col=WHITE, alpha=0.6 * cap_alpha, align="l")
    text(c, track["duration"], sx + sh, sy + 11, 7.6, weight=500, col=WHITE, alpha=0.6 * cap_alpha, align="r")
    circle(c, *L["tune"], 14, fill=(255, 255, 255), alpha=0.10 * cap_alpha)
    circle(c, *L["tune"], 14, stroke=(255, 255, 255), alpha=0.14 * cap_alpha, sw=0.7)
    icon(c, "tune", *L["tune"], 6.2, WHITE, 0.85 * cap_alpha, sw=0.2)
    c.restore()

    # touch indicator on Next at 9.52-10.15 (screen points)
    ta = c01((t - 9.52) / 0.12) * (1 - c01((t - 10.15) / 0.2))
    if ta > 0:
        nx, ny = L["next"][0], L["next"][1]
        circle(c, nx, ny, 11, fill=WHITE, alpha=0.20 * ta)
        circle(c, nx, ny, 11, stroke=WHITE, alpha=0.55 * ta, sw=0.9)
        ripple(c, nx, ny, c01((t - 9.8) / 0.35), WHITE, 9, 24, 0.6, sw=1.1)
    c.restore()

    # glass sheen
    c.drawPaint(sk.Paint(Shader=linear((0, 0), (300, 190), [((255, 255, 255), 0.07), ((255, 255, 255), 0.0)])))
    c.restore()
    # screen edge, then the Dynamic Island on the left edge (phone in landscape)
    c.drawPath(scr, sk.Paint(AntiAlias=True, Color=skcol((255, 255, 255), 0.14), Style=sk.Paint.kStroke_Style, StrokeWidth=0.9))
    rrect(c, 11, 127.5, 35, 120, 17.5, fill=(4, 4, 6))
    circle(c, 28.5, 226, 3.2, fill=(16, 18, 28), alpha=0.9)
    c.restore()

    # --- editorial copy (frame space, above the phone)
    if 7.95 <= t < 9.12:
        a = span(t, 7.95, 8.25) * (1 - span(t, 9.0, 9.12, ease_in))
        headline(c, "Turn the phone.", alpha=a, y=96 + (1 - span(t, 7.95, 8.3)) * 12, size=48)
    elif 9.14 <= t < 11.18:
        a = span(t, 9.14, 9.42) * (1 - span(t, 11.02, 11.18, ease_in))
        headline(c, "The record fills the screen.", alpha=a, y=96 + (1 - span(t, 9.14, 9.46)) * 12, size=46)


# ------------------------------------------------------------------ Mac lock screen (full bleed)


def draw_lockscreen(c, t, acc, aux):
    c.clear(skcol((6, 6, 10)))
    glow(c, W / 2, H / 2, 1150, acc["glow1"], 0.26)
    z = 1.0 + 0.02 * (1 - ease_out(c01((t - 11.4) / 0.5)))
    c.save()
    c.translate(W / 2, H / 2)
    c.scale(z, z)
    c.translate(-W / 2, -H / 2)
    scr = sk.Path()
    scr.addRRect(sk.RRect.MakeRectXY(sk.Rect.MakeXYWH(20, 20, W - 40, H - 40), 34, 34))
    c.save()
    c.clipPath(scr, doAntiAlias=True)
    c.drawPaint(sk.Paint(Color=skcol((8, 7, 13))))

    # track state: press Next on the lock-screen controls at T_LOCK_NEXT
    switching = t >= T_LOCK_NEXT
    old = TRACKS["mirage"] if switching else None
    track = TRACKS["last_light"] if switching else TRACKS["mirage"]
    mix_p = ease(c01((t - T_LOCK_NEXT) / 0.26)) if switching else 1.0

    # backdrop: blurred cover + glows (crossfade on the track change)
    bx = -50 + 24 * sin(t * 0.3)
    if not switching:
        draw_image(c, img("bg_mirage.png"), bx, -40, W + 100, H + 80, 0.36 + 0.05 * sin(t * 0.5), sk.BlendMode.kPlus)
    else:
        bgmix = ease(c01((t - T_LOCK_NEXT) / 0.7))
        if bgmix < 0.999:
            draw_image(c, img("bg_mirage.png"), bx, -40, W + 100, H + 80, (0.36 + 0.05 * sin(t * 0.5)) * (1 - bgmix), sk.BlendMode.kPlus)
        draw_image(c, img("bg_last_light.png"), bx, -40, W + 100, H + 80, 0.40 * bgmix, sk.BlendMode.kPlus)
    glow(c, 0.24 * W + 50 * sin(t * 0.4 + 1), 0.32 * H, 900, acc["glow1"], 0.46)
    glow(c, 0.80 * W + 60 * cos(t * 0.36 + 0.5), 0.72 * H, 980, acc["glow2"], 0.46)
    glow(c, W / 2, H / 2, 620, acc["primary"], 0.18)
    c.save()
    c.translate(W / 2, H / 2)
    c.scale(1.0, H / W)
    vg = sk.GradientShader.MakeRadial(center=sk.Point(0, 0), radius=0.62 * W,
                                      colors=[skcol((0, 0, 0), 0), skcol((0, 0, 0), 0.30), skcol((0, 0, 0), 0.66)], positions=[0.5, 0.8, 1.0])
    c.drawPaint(sk.Paint(Shader=vg))
    c.restore()

    # gentle push-in keeps the frame alive while the copy reads
    push = 1.0 + 0.012 * ease(c01((t - 11.4) / 4.2))
    c.save()
    c.translate(W / 2, H / 2)
    c.scale(push, push)
    c.translate(-W / 2, -H / 2)

    # preview chrome (this is the app's lock screen preview)
    rrect(c, 52, 38, 176, 30, 15, fill=(255, 255, 255), alpha=0.08)
    rrect(c, 52, 38, 176, 30, 15, stroke=(255, 255, 255), alpha=0.16, sw=1.0)
    icon(c, "lock", 72, 53, 5.6, WHITE, 0.85)
    text(c, "Lock Screen Preview", 86, 53, 11.5, weight=600, col=WHITE, alpha=0.86, align="l")
    rrect(c, W - 52 - 128, 38, 128, 30, 15, fill=(255, 255, 255), alpha=0.14)
    rrect(c, W - 52 - 128, 38, 128, 30, 15, stroke=(255, 255, 255), alpha=0.2, sw=1.0)
    icon(c, "xmark", W - 52 - 128 + 22, 53, 4.6, WHITE, 0.9)
    text(c, "Close Preview", W - 52 - 128 + 36, 53, 11.5, weight=600, col=WHITE, alpha=0.92, align="l")

    # showcase
    D = 420.0
    R = D / 2
    cy = 362 - 6 * ease(c01((t - 11.4) / 4.2))
    cx = 960.0
    sleeve_side = 0.86 * D
    sleeve_cx, record_cx = cx - 0.43 * D, cx + 0.36 * D
    arm_angle = 12.4 + 0.8 * c01((t - 11.4) / 4.2)

    # wave from the record on the track change
    wave = c01((t - T_LOCK_NEXT) / 0.62)
    if 0 < wave < 1:
        rr = mix(160, 860, ease_out(wave))
        circle(c, record_cx, cy, rr, stroke=mix_rgb(acc["light"], acc["primary"], 0.4), alpha=0.32 * (1 - wave) ** 1.5, sw=4)

    soft_shadow(c, sleeve_cx + 0.02 * D, cy + 0.07 * D, 0.56 * D, 0.56 * D, 0.42)
    glow(c, record_cx, cy, R * 1.9, acc["primary"], 0.26)
    if switching and mix_p < 0.999:
        a_old = 1 - mix_p
        draw_sleeve(c, sleeve_cx, cy, sleeve_side, -2.5, old["cover"], a_old)
        draw_record(c, record_cx, cy, R, spin(t), acc["label"], a_old, with_shadow=True, title_text=old["label"])
        pop = 1.0 + 0.04 * sin(pi * mix_p)
        c.save()
        c.translate(sleeve_cx, cy)
        c.scale(pop, pop)
        c.translate(-sleeve_cx, -cy)
        draw_sleeve(c, sleeve_cx, cy, sleeve_side, -2.5, track["cover"], mix_p)
        c.restore()
        draw_record(c, record_cx, cy, R, spin(t), acc["label"], mix_p, with_shadow=False, title_text=track["label"])
    else:
        draw_sleeve(c, sleeve_cx, cy, sleeve_side, -2.5, track["cover"], 1.0)
        draw_record(c, record_cx, cy, R, spin(t), acc["label"], 1.0, with_shadow=True, title_text=track["label"])
    draw_tonearm(c, record_cx + 0.475 * D, cy - 0.445 * D, D, 0.76 * D, arm_angle, acc["primary"], 1.0)

    if old is not None and mix_p < 1.0:
        text(c, old["title"], 960, 632, 30, weight=750, col=WHITE, alpha=1 - mix_p, rounded=True)
        text(c, f"{old['artist']} — {old['album']}", 960, 664, 14.5, weight=500, col=WHITE, alpha=0.68 * (1 - mix_p))
    text(c, track["title"], 960, 632, 30, weight=750, col=WHITE, alpha=(mix_p if old is not None else 1.0), rounded=True)
    text(c, f"{track['artist']} — {track['album']}", 960, 664, 14.5, weight=500, col=WHITE,
         alpha=0.68 * (mix_p if old is not None else 1.0))

    half = 212
    prog = (0.39 + 0.018 * (t - 11.4)) if not switching else (0.09 + 0.028 * (t - T_LOCK_NEXT))
    progress_bar(c, 960, 704, half, prog, acc["primary"], knob=6.5, height=3.4)
    text(c, "2:07" if not switching else "0:12", 960 - half, 726, 11.5, weight=500, col=WHITE, alpha=0.6, align="l")
    text(c, track["duration"], 960 + half, 726, 11.5, weight=500, col=WHITE, alpha=0.6, align="r")

    press_next = sin(pi * c01((t - 12.78) / 0.16)) if t >= 12.78 else 0.0
    cy_ctl = 782
    for dxp, name in ((-132, "prev"), (132, "next")):
        bump = press_next if dxp > 0 else 0.0
        circle(c, 960 + dxp, cy_ctl, 24 * (1 - 0.10 * bump), fill=(255, 255, 255), alpha=0.10 + 0.12 * bump)
        icon(c, name, 960 + dxp, cy_ctl, 10.5, WHITE, 0.95)
    circle(c, 960, cy_ctl, 33, fill=acc["primary"])
    glow(c, 960, cy_ctl + 10, 110, acc["primary"], 0.22)
    circle(c, 960, cy_ctl, 33, stroke=(255, 255, 255), alpha=0.22, sw=1.2)
    icon(c, "pause", 960, cy_ctl, 17, (16, 14, 20))

    # options: shuffle, repeat, Up Next, lyrics (LockScreenView.optionsRow)
    opts = [(-84, "shuffle", True), (-28, "repeat", False), (28, "queue", False), (84, "lyrics", False)]
    for dxp, name, on in opts:
        rrect(c, 960 + dxp - 23, 846 - 18, 46, 36, 18, fill=(255, 255, 255), alpha=(0.16 if on else 0.08))
        rrect(c, 960 + dxp - 23, 846 - 18, 46, 36, 18, stroke=acc["primary"] if on else (255, 255, 255),
              alpha=(0.5 if on else 0.08), sw=1.0)
        icon(c, name, 960 + dxp, 846, 8.5, acc["primary"] if on else WHITE, 0.95 if on else 0.82, sw=0.18)

    # unlock zone: hover the pill -> the macOS password field shows through a cutout
    hover = ease(c01((t - 13.82) / 0.24))
    reveal = ease(c01((t - 14.08) / 0.32))
    pill_w, pill_h = 166, 52
    pill_cy = 1024
    px, py = 960 - pill_w / 2, pill_cy - pill_h / 2
    if reveal < 0.999:
        if hover > 0:
            glow(c, 960, pill_cy, 220, acc["primary"], 0.28 * hover * (1 - reveal))
        rrect(c, px + 3, py + 4, pill_w - 6, pill_h - 8, (pill_h - 8) / 2, fill=mix_rgb((255, 255, 255), acc["primary"], hover),
              alpha=(0.08 + 0.30 * hover) * (1 - reveal))
        rrect(c, px, py, pill_w, pill_h, pill_h / 2, stroke=mix_rgb((255, 255, 255), acc["primary"], hover),
              alpha=(0.22 + 0.7 * hover) * (1 - reveal), sw=1.2 + 0.8 * hover)
        icon(c, "lock", 960, pill_cy - 10, 5.4, WHITE, (0.62 + 0.36 * hover) * (1 - reveal))
        text(c, "Hover here to unlock", 960, pill_cy + 11, 11.0, weight=600, col=WHITE,
             alpha=(0.58 + 0.40 * hover) * (1 - reveal))
    if reveal > 0.001:
        oy = (1 - reveal) * 14
        gw, gh = 372.0, 86.0
        gx, gy = 960 - gw / 2, 1080 - 26 - gh + oy
        soft_shadow(c, 960, gy + gh * 0.62, gw * 0.55, 40, 0.5 * reveal)
        rrect(c, gx, gy, gw, gh, 24, fill=(13, 12, 20), alpha=0.88 * reveal)
        rrect(c, gx, gy, gw, gh, 24, stroke=mix_rgb((255, 255, 255), acc["primary"], 0.5), alpha=0.36 * reveal, sw=1.4)
        fx, fy = gx + 36, gy + 21
        rrect(c, fx, fy, 262, 44, 22, fill=(255, 255, 255), alpha=0.09 * reveal)
        rrect(c, fx, fy, 262, 44, 22, stroke=(255, 255, 255), alpha=0.22 * reveal, sw=1.0)
        icon(c, "lock", fx + 26, fy + 22, 6.0, WHITE, 0.7 * reveal)
        for i in range(8):
            circle(c, fx + 50 + i * 15, fy + 22, 3.3, fill=WHITE, alpha=0.55 * reveal)
        bx, by = fx + 262 + 10 + 18, fy + 22
        circle(c, bx, by, 18, fill=acc["primary"], alpha=reveal)
        icon(c, "next", bx, by, 7.6, (16, 14, 20), reveal)
    c.restore()

    c.restore()
    # display bezel + notch
    c.drawPath(scr, sk.Paint(AntiAlias=True, Color=skcol((255, 255, 255), 0.10), Style=sk.Paint.kStroke_Style, StrokeWidth=2.0))
    rrect(c, W / 2 - 100, 20, 200, 36, 16, fill=(5, 5, 8))
    c.restore()

    # editorial copy
    a = span(t, 11.62, 11.92) * (1 - span(t, 15.3, 15.48, ease_in))
    headline(c, "It even takes over your lock screen.", alpha=a, y=100 + (1 - span(t, 11.62, 12.0)) * 12, size=44)

    # cursor: goes to Next, presses it, then moves to the unlock pill and hovers
    ca = 0.0 if HIDE_CURSOR else c01((t - 12.10) / 0.2) * (1 - c01((t - 15.1) / 0.2))
    if ca > 0:
        x0, y0 = 1330.0, 900.0
        nx1, ny1 = 1094.0, 784.0
        q1 = ease(c01((t - 12.12) / 0.60))
        ax = (1 - q1) ** 2 * x0 + 2 * (1 - q1) * q1 * ((x0 + nx1) / 2 + 70) + q1**2 * nx1
        ay = (1 - q1) ** 2 * y0 + 2 * (1 - q1) * q1 * ((y0 + ny1) / 2 + 46) + q1**2 * ny1
        p2 = ease(c01((t - 13.16) / 0.72))
        bx1, by1 = 1032.0, 1046.0
        bx = (1 - p2) ** 2 * nx1 + 2 * (1 - p2) * p2 * ((nx1 + bx1) / 2 + 90) + p2**2 * bx1
        by = (1 - p2) ** 2 * ny1 + 2 * (1 - p2) * p2 * ((ny1 + by1) / 2 + 40) + p2**2 * by1
        x, y = (ax, ay) if t < 13.16 else (bx, by)
        press = 1 - 0.14 * press_next
        cursor(c, x, y, press, ca)
        ripple(c, nx1 - 2, ny1 - 2, c01((t - 12.80) / 0.36), acc["light"], 8, 48, 0.6, 2.6)
        ripple(c, 960, 1006, c01((t - 14.06) / 0.44), acc["light"], 14, 64, 0.45)


# ------------------------------------------------------------------ opening (0-2.4)


def draw_opening(c, t, aux):
    acc = accent(min(t, 2.3))
    brand = AC["brand"]
    draw_bg(c, brand, t, base=(10, 9, 14), strength=1.0)
    # extra violet bridge between pink and blue
    glow(c, 0.52 * W, 0.40 * H, 700, (124, 77, 255), 0.22)
    c.save()
    push = 1.0 + 0.014 * ease(c01(t / 2.4))
    c.translate(960, 480)
    c.scale(push, push)
    c.translate(-960, -480)

    enter = ease_out(c01(t / 0.62))
    R = 286.0 * (0.62 + 0.38 * enter)
    rcx, rcy = 960.0, 404.0 - (1 - enter) * 16
    # bloom ring when the needle lands (0.95 s)
    land = c01((t - 0.95) / 0.75)
    if 0 < land < 1:
        circle(c, rcx, rcy, mix(R, R * 1.75, ease_out(land)), stroke=acc["light"], alpha=0.34 * (1 - land) ** 1.5, sw=3)

    # record
    a_rec = 0.35 + 0.65 * c01(t / 0.22)
    draw_record(c, rcx, rcy, R, spin(t), acc["label"], a_rec, title_text="LAST LIGHT",
                glow_acc=acc, glow_alpha=0.32 * enter)

    # tonearm drops onto the record at 0.45-0.95 s, with a small settle
    arm_p = ease(c01((t - 0.42) / 0.5))
    angle = mix(1.5, 11.2, arm_p)
    if t > 0.92:
        e = t - 0.92
        angle += 0.5 * np.exp(-e * 9) * sin(e * 30)
    px, py = rcx + 0.475 * (2 * R), rcy - 0.445 * (2 * R)
    draw_tonearm(c, px, py, 2 * R, 0.76 * (2 * R), angle, acc["primary"], c01((t - 0.1) / 0.3))

    # title lockup
    a1 = span(t, 0.22, 0.62)
    y1 = 820 + (1 - span(t, 0.22, 0.7)) * 26
    text(c, "Record Player", 960, y1, 104, weight=820, col=WHITE, alpha=a1, rounded=True)
    a2 = span(t, 0.62, 1.0)
    y2 = 904 + (1 - span(t, 0.62, 1.05)) * 14
    text(c, "Your Spotify library, on a turntable.", 960, y2, 31, weight=500, col=WHITE, alpha=0.74 * a2)
    a3 = span(t, 1.15, 1.5)
    text(c, "FOR MAC  +  IPHONE", 960, 962 + (1 - span(t, 1.15, 1.5)) * 8, 15, weight=650, col=WHITE, alpha=0.50 * a3, tracking=0.26)
    c.restore()


# ------------------------------------------------------------------ library shot (2.4-7.8)


def draw_library(c, t, acc, aux):
    draw_bg(c, acc, t, base=(10, 9, 15), strength=0.9)
    # extra warm light behind the devices
    glow(c, 960, 620, 760, acc["primary"], 0.12)

    mac_in = ease_out(c01((t - 2.4) / 0.5))
    to_pair = ease(c01((t - 5.10) / 0.62))       # Mac window -> left, phone enters
    turn = ease(c01((t - 7.20) / 0.6))           # phone turns to landscape at the end

    # ---------------- Mac window
    if t < 7.62:
        mcx = mix(960, 560, to_pair)
        mcy = mix(604, 640, to_pair)
        mscale = mix(0.93, 0.64, to_pair)
        m_alpha = (0.80 + 0.20 * c01((t - 2.4) / 0.16)) * (1 - ease(c01((t - 7.20) / 0.34)))
        if t < 7.6 and m_alpha > 0.004:
            c.save()
            c.translate(0, (1 - mac_in) * 22 - turn * 40)
            # leaving during the turn: slide left
            c.translate(-to_pair * 0, 0)
            c.translate(-turn * 380, 0)
            old_acc = AC["coral"]
            draw_mac_window(c, mcx, mcy, mscale, t, acc, m_alpha, old_acc)
            # click ripple on the sidebar row (frame coords)
            rx_, ry_ = window_point(mcx, mcy, mscale, 150, 260 + 5 * 42 + 21)
            ripple(c, rx_, ry_, c01((t - T_CLICK) / 0.42), acc["light"], 6, 52 * mscale, 0.7, 2.5)
            c.restore()

    # ---------------- iPhone library
    if 5.05 <= t < 7.86:
        pin = ease_out(c01((t - 5.10) / 0.62))
        ph_alpha = c01((t - 5.12) / 0.32)
        ph_cx = mix(1750, 1425, pin)
        ph_cy = mix(650, 598, pin) - 14 * sin(c01((t - 5.1) / 3.0) * 0.9)
        ph_angle = mix(9.0, -2.2, pin) - 2.3 * sin(c01((t - 5.6) / 2.4) * 1.2)
        ph_w = 380.0
        ph_alpha = c01((t - 5.12) / 0.32)
        tap_p = 0.0
        if T_TAP <= t < T_TAP + 0.3:
            tap_p = sin(pi * c01((t - T_TAP) / 0.3))
        # turn: move to centre, rotate to -90 (top of phone to the left) and grow
        if t > 7.2:
            ph_cx = mix(ph_cx, 960, turn)
            ph_cy = mix(ph_cy, 540, turn)
            ph_angle = mix(ph_angle, -90, turn)
            ph_w = mix(ph_w, 820, ease(c01((t - 7.2) / 0.6)))
        draw_iphone_library(c, ph_cx, ph_cy, ph_w, ph_angle, t, ph_alpha, tap_p)
        # tap ripple on the Low Tide card
        if T_TAP <= t < T_TAP + 0.55:
            k = ph_w / 375.0
            # local card centre (20+179+78, 346+78) relative to screen centre (187.5, 406)
            lx, ly = (277 - 187.5) * k, (424 - 406) * k
            ang = radians(ph_angle)
            tx = ph_cx + lx * cos(ang) - ly * sin(ang)
            ty = ph_cy + lx * sin(ang) + ly * cos(ang)
            ripple(c, tx, ty, c01((t - T_TAP) / 0.5), PINK, 10, 64, 0.7, 2.6)

    # ---------------- cursor (Mac part)
    ca = 0.0 if HIDE_CURSOR else c01((t - 2.52) / 0.2) * (1 - c01((t - 4.95) / 0.22))
    if ca > 0:
        p = ease(c01((t - 2.58) / 0.66))
        x0, y0 = 1290, 820
        # row 5 in frame coordinates while Mac window is at its large position (scale 0.93)
        tx_, ty_ = window_point(960, 604, 0.93, 150, 260 + 5 * 42 + 21)
        x1, y1 = tx_ + 2, ty_ + 2
        mx_, my_ = mix(x0, x1, 0.48), min(y0, y1) - 46
        bx = (1 - p) ** 2 * x0 + 2 * (1 - p) * p * mx_ + p**2 * x1
        by = (1 - p) ** 2 * y0 + 2 * (1 - p) * p * my_ + p**2 * y1
        press = 1 - 0.15 * (sin(pi * c01((t - T_CLICK + 0.02) / 0.16)) if t >= T_CLICK - 0.02 else 0.0)
        cursor(c, bx, by, press, ca)

    # ---------------- editorial copy
    if t < 5.06:
        a = span(t, 2.5, 2.78) * (1 - span(t, 4.86, 5.04, ease_in))
        headline(c, "Browse your whole library.", alpha=a, y=96 + (1 - span(t, 2.5, 2.84)) * 12, size=46)
    elif t < 7.2:
        a = span(t, 5.14, 5.42) * (1 - span(t, 7.02, 7.18, ease_in))
        headline(c, "Your library, on Mac and iPhone.", alpha=a, y=96 + (1 - span(t, 5.14, 5.48)) * 12, size=46)


# ------------------------------------------------------------------ end card (15.6-18.0)


def draw_endcard(c, t, aux):
    brand = AC["brand"]
    bloom = span(t, 15.6, 16.1)
    draw_bg(c, brand, t - 15.6, base=(9, 8, 13), strength=0.55 + 0.45 * bloom, drift=0.6)
    glow(c, 0.50 * W, 0.42 * H, 660, (124, 77, 255), 0.22 * bloom)

    # spring for the icon: already visible on the beat
    bt = c01((t - 15.6) / 0.58)
    spring = 1 - (1 - bt) ** 3 * cos(bt * 5.6) * 0.82 if bt < 1 else 1.0
    scale = mix(0.50, 1.0, spring)
    a_icon = 1.0
    icx, icy, size = 960.0, 400.0, 204.0
    glow(c, icx, icy, 330, (255, 45, 106), 0.30 + 0.10 * bloom)
    soft_shadow(c, icx, icy + 34, 150 * scale, 60 * scale, 0.55 * a_icon)
    c.save()
    c.translate(icx, icy)
    c.scale(scale, scale)
    c.rotate(-4 * (1 - bt))
    draw_image(c, img("icon.png"), -size / 2, -size / 2, size, size, a_icon)
    c.restore()

    a1 = span(t, 15.88, 16.22)
    text(c, "Record Player", 960, 588 + (1 - span(t, 15.88, 16.26)) * 18, 96, weight=820, col=WHITE, alpha=a1, rounded=True, tracking=0.0)
    a2 = span(t, 16.06, 16.38)
    text(c, "Your Spotify library, on a turntable.", 960, 664 + (1 - span(t, 16.06, 16.4)) * 12, 29, weight=500, col=WHITE, alpha=0.74 * a2)
    a3 = span(t, 16.22, 16.52)
    text(c, "FOR MAC  +  IPHONE", 960, 730 + (1 - span(t, 16.22, 16.55)) * 8, 15, weight=650, col=WHITE, alpha=0.52 * a3, tracking=0.26)


# ------------------------------------------------------------------ scene


def flash(c, t, t0, rgb_col, length=0.42, alpha=0.20):
    p = (t - t0) / length
    if 0 <= p < 1:
        glow(c, W / 2, H / 2, 900, rgb_col, alpha * (1 - p) ** 2)


def scene(t, frame):
    surface = SURFACE
    c = surface.getCanvas()
    c.save()
    c.resetMatrix()
    acc = accent(t)
    if frame < F_LIB:
        draw_opening(c, t, None)
        flash(c, t, 0.0, (255, 180, 220), 0.4, 0.22)
    elif frame < F_LAND:
        draw_library(c, t, acc, None)
        flash(c, t, 2.4, acc["light"], 0.4, 0.14)
    elif frame < F_LOCK:
        draw_landscape(c, t, acc, None)
        flash(c, t, 7.8, acc["light"], 0.4, 0.20)
    elif frame < F_END:
        draw_lockscreen(c, t, acc, None)
        flash(c, t, 11.4, acc["light"], 0.45, 0.20)
    else:
        draw_endcard(c, t, None)
        flash(c, t, 15.6, (255, 190, 225), 0.45, 0.24)
    c.restore()
    data = surface.makeImageSnapshot().toarray(colorType=sk.kRGBA_8888_ColorType, alphaType=sk.kPremul_AlphaType)
    return cv2.cvtColor(data, cv2.COLOR_RGBA2RGB)


SURFACE = sk.Surface(W, H)

CUTS = [0, F_LIB, F_LAND, F_LOCK, F_END]


def render_frame(frame):
    return scene(frame / FPS, frame)


# ------------------------------------------------------------------ CLI


def cmd_still(times):
    OUT.mkdir(exist_ok=True)
    for t in times:
        frame = int(round(t * FPS))
        img_rgb = render_frame(frame)
        path = OUT / f"still_{t:05.2f}.png"
        cv2.imwrite(str(path), cv2.cvtColor(img_rgb, cv2.COLOR_RGB2BGR))
        print(path, img_rgb.shape)


def cmd_sheet(times):
    OUT.mkdir(exist_ok=True)
    tiles = []
    for t in times:
        frame = int(round(t * FPS))
        small = cv2.resize(render_frame(frame), (640, 360), interpolation=cv2.INTER_AREA)
        tiles.append(small)
    while len(tiles) % 3:
        tiles.append(np.zeros_like(tiles[0]))
    rows = [np.hstack(tiles[i:i + 3]) for i in range(0, len(tiles), 3)]
    sheet = np.vstack(rows)
    path = OUT / "sheet.png"
    cv2.imwrite(str(path), cv2.cvtColor(sheet, cv2.COLOR_RGB2BGR))
    print(path, sheet.shape)


def cmd_preview(start, stop, out_name="preview.mp4", samples=1):
    import stage as st
    OUT.mkdir(exist_ok=True)
    out = OUT / out_name
    if out.exists():
        out.unlink()
    st.render(scene, str(out), DURATION, fps=FPS, start=start, stop=stop, samples=samples, threads=6,
              cuts=[f for f in CUTS if start <= f < stop], crf=17)
    print(out)


def cmd_render():
    import stage as st
    OUT.mkdir(exist_ok=True)
    out = OUT / "picture.mp4"
    if out.exists():
        out.unlink()
    st.render(scene, str(out), DURATION, fps=FPS, samples=1, threads=10, cuts=CUTS, crf=15,
              cache=str(OUT / "parts"), inputs=[str(Path(__file__).resolve()), str(HERE / "covers.py")], revision="take-1")
    print(out)


def cmd_photos():
    """Save README stills (no copy, no cursor except the hero)."""
    global SILENT_COPY, HIDE_CURSOR
    PHOTOS.mkdir(exist_ok=True)

    def save(name, rgb):
        path = PHOTOS / name
        cv2.imwrite(str(path), cv2.cvtColor(rgb, cv2.COLOR_RGB2BGR), [cv2.IMWRITE_JPEG_QUALITY, 94])
        print(path, rgb.shape)

    def grab():
        data = SURFACE.makeImageSnapshot().toarray(colorType=sk.kRGBA_8888_ColorType, alphaType=sk.kPremul_AlphaType)
        return cv2.cvtColor(data, cv2.COLOR_RGBA2RGB)

    # iPhone library on its own, like a product photo
    c = SURFACE.getCanvas()
    c.save()
    c.resetMatrix()
    acc = AC["ocean"]
    draw_bg(c, acc, 0.0, base=(10, 9, 15), strength=0.95)
    glow(c, 960, 540, 760, acc["primary"], 0.14)
    glow(c, 960, 610, 520, PINK, 0.12)
    draw_iphone_library(c, 960, 540, 412, 0.0, 0.0, 1.0, 0.0)
    c.restore()
    save("iphone-library.jpg", grab())

    HIDE_CURSOR = True
    save("hero.jpg", render_frame(int(round(6.55 * FPS))))
    SILENT_COPY = True
    save("mac-library.jpg", render_frame(int(round(4.75 * FPS))))
    save("iphone-landscape.jpg", render_frame(int(round(10.90 * FPS))))
    save("mac-lockscreen.jpg", render_frame(int(round(14.80 * FPS))))
    SILENT_COPY = False
    save("endcard.jpg", render_frame(int(round(17.30 * FPS))))


def cmd_final():
    import stage as st
    picture = OUT / "picture.mp4"
    target = HERE / "RecordPlayer-Launch.mp4"
    if target.exists():
        target.unlink()
    st.finish(str(picture), str(target), DURATION, FPS, bed=("audio/score.wav", 0.0), lufs=-14.5)
    print(target)


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "sheet"
    if cmd == "still":
        cmd_still([float(x) for x in sys.argv[2:]])
    elif cmd == "sheet":
        cmd_sheet([float(x) for x in sys.argv[2:]])
    elif cmd == "preview":
        a = int(sys.argv[2]) if len(sys.argv) > 2 else 0
        b = int(sys.argv[3]) if len(sys.argv) > 3 else 120
        name = sys.argv[4] if len(sys.argv) > 4 else "preview.mp4"
        cmd_preview(a, b, name)
    elif cmd == "render":
        cmd_render()
    elif cmd == "final":
        cmd_final()
    elif cmd == "photos":
        cmd_photos()
