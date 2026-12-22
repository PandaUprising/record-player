"""Original artwork for the Record Player launch film.

Draws the album covers, the app icon cut-out and the vinyl surface texture into
assets/. All artwork is generated from code; nothing is downloaded.

Run:  python covers.py
"""

from pathlib import Path

import cv2
import numpy as np
import skia as sk

HERE = Path(__file__).resolve().parent
ASSETS = HERE / "assets"
COVERS = ASSETS / "covers"
ICON_SOURCE = HERE.parent / "RecordPlayer/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
N = 1024


def rgb(hex_string):
    v = int(hex_string.lstrip("#"), 16)
    return ((v >> 16) & 255, (v >> 8) & 255, v & 255)


def argb(hex_string, alpha=255):
    r, g, b = rgb(hex_string)
    return (alpha << 24) | (r << 16) | (g << 8) | b


def linear(p0, p1, stops):
    colors = [argb(c) if isinstance(c, str) else c for c, _ in stops]
    positions = [p for _, p in stops]
    return sk.GradientShader.MakeLinear(points=[sk.Point(*p0), sk.Point(*p1)], colors=colors, positions=positions)


def radial(center, radius, stops):
    colors = [argb(c) if isinstance(c, str) else c for c, _ in stops]
    positions = [p for _, p in stops]
    return sk.GradientShader.MakeRadial(center=sk.Point(*center), radius=radius, colors=colors, positions=positions)


def fill(c, paint):
    paint.setAntiAlias(True)
    c.drawPaint(paint)


def circle(c, x, y, r, paint):
    paint.setAntiAlias(True)
    c.drawCircle(x, y, r, paint)


def rect(c, x, y, w, h, paint):
    c.drawRect(sk.Rect.MakeXYWH(x, y, w, h), paint)


def grain(surface, amount=5.0, seed=7):
    """A little print grain so flat gradients feel like paper and ink."""
    pixels = surface.makeImageSnapshot().toarray(colorType=sk.kRGBA_8888_ColorType)
    noise = np.random.default_rng(seed).standard_normal(pixels.shape[:2], dtype="f")
    rgb_part = pixels[:, :, :3].astype("f") + noise[:, :, None] * amount
    pixels[:, :, :3] = np.clip(rgb_part + 0.5, 0, 255).astype("u1")
    return sk.Image.fromarray(np.ascontiguousarray(pixels), colorType=sk.kRGBA_8888_ColorType, copy=True)


def save(surface, name, amount=5.0, seed=7):
    image = grain(surface, amount, seed) if amount else surface.makeImageSnapshot()
    path = COVERS / f"{name}.png"
    data = image.encodeToData(sk.kPNG, 100)
    path.write_bytes(bytes(data))
    return path


def stripes(c, cx, cy, r, color_hex, bands):
    """Horizontal gaps cut through a sun disc (retro record-sleeve sun)."""
    c.save()
    clip = sk.Path()
    clip.addCircle(cx, cy, r)
    c.clipPath(clip, doAntiAlias=True)
    paint = sk.Paint(Color=argb(color_hex), AntiAlias=True)
    for y, h in bands:
        c.drawRect(sk.Rect.MakeXYWH(cx - r - 2, cy + y, 2 * r + 4, h), paint)
    c.restore()


# ---------------------------------------------------------------- covers


def last_light():
    s = sk.Surface(N, N)
    c = s.getCanvas()
    fill(c, sk.Paint(Shader=linear((0, 0), (0, N), [("#2A0E2A", 0), ("#6E1B46", 0.52), ("#160818", 1)])))
    # sun
    circle(c, 512, 470, 290, sk.Paint(Shader=radial((470, 380), 430, [("#FFE9A6", 0), ("#FF9A4A", 0.45), ("#FF3D6E", 1)], )))
    stripes(c, 512, 470, 290, "#3A1036", [(40, 10), (96, 16), (156, 24), (222, 34), (300, 120)])
    # horizon glow
    rect(c, 0, 752, N, 3, sk.Paint(Shader=linear((0, 0), (N, 0), [(argb("#FFC27A", 0), 0), (argb("#FFC27A", 150), 0.5), (argb("#FFC27A", 0), 1)])))
    # foreground plain
    rect(c, 0, 762, N, 262, sk.Paint(Shader=linear((0, 762), (0, N), [(argb("#150818", 0), 0), (argb("#150818", 245), 0.35), (argb("#120714", 255), 1)])))
    # thin reflection line
    rect(c, 240, 792, 544, 5, sk.Paint(Color=argb("#FFB56B", 110)))
    return save(s, "last_light", 5.5, 11)


def low_tide():
    s = sk.Surface(N, N)
    c = s.getCanvas()
    fill(c, sk.Paint(Shader=linear((0, 0), (0, N), [("#04263B", 0), ("#0C6382", 0.5), ("#0E4A63", 1)])))
    # moon
    circle(c, 700, 280, 140, sk.Paint(Shader=radial((660, 240), 200, [("#FFFFFF", 0), ("#E6FFF8", 0.5), ("#9FE8DD", 1)])))
    circle(c, 700, 280, 190, sk.Paint(Color=argb("#BFF6EC", 26)))
    # stars
    rng = np.random.default_rng(3)
    for _ in range(26):
        x, y = rng.uniform(60, 960), rng.uniform(50, 520)
        r = rng.uniform(1.2, 3.0)
        circle(c, x, y, r, sk.Paint(Color=argb("#E8FFFB", int(rng.uniform(70, 190)))))
    # waves: back to front
    waves = [
        (560, 56, 0.9, "#0C5A78", "#7FE3D6", 0.0),
        (650, 66, -0.7, "#0A4863", "#5CD3C8", 1.8),
        (746, 74, 0.8, "#083750", "#48BFC0", 3.4),
        (846, 86, -0.6, "#062A40", "#38A8B4", 5.1),
        (940, 96, 0.7, "#04202F", "#2D93A6", 0.9),
    ]
    for base, amp, freq, body, foam, phase in waves:
        path = sk.Path()
        path.moveTo(-10, base)
        for x in range(-10, N + 21, 16):
            u = x / N * np.pi * 2
            y = base + amp * np.sin(u * (1.7 + freq) + phase) + 0.4 * amp * np.sin(u * 3.1 + phase * 2)
            path.lineTo(x, y)
        path.lineTo(N + 10, N + 10)
        path.lineTo(-10, N + 10)
        path.close()
        c.drawPath(path, sk.Paint(Shader=linear((0, base - amp), (0, base + 260), [(body, 0.92), (body, 1)]), AntiAlias=True))
        # foam line
        foam_path = sk.Path()
        for i, x in enumerate(range(-10, N + 21, 16)):
            u = x / N * np.pi * 2
            y = base + amp * np.sin(u * (1.7 + freq) + phase) + 0.4 * amp * np.sin(u * 3.1 + phase * 2)
            if i == 0:
                foam_path.moveTo(x, y)
            else:
                foam_path.lineTo(x, y)
        c.drawPath(foam_path, sk.Paint(Color=argb(foam, 130), Style=sk.Paint.kStroke_Style, StrokeWidth=5, AntiAlias=True))
    return save(s, "low_tide", 5.0, 21)


def mirage():
    s = sk.Surface(N, N)
    c = s.getCanvas()
    fill(c, sk.Paint(Shader=linear((0, 0), (N, N), [("#1B0B40", 0), ("#5A27D8", 0.45), ("#C637BE", 0.82), ("#FF7A6B", 1)])))
    # small high sun
    circle(c, 512, 250, 86, sk.Paint(Shader=radial((490, 220), 130, [("#FFF2C9", 0), ("#FFD27A", 0.6), ("#FF9A5A", 1)])))
    # dune rings rising from the bottom
    colors = ["#FFC46B", "#FF9A5C", "#F2678F", "#B048E8", "#7B2BE0", "#5C22C8", "#43189E", "#2E1178", "#200B58"]
    cx, cy = 512, 1180
    for i, colour in enumerate(colors):
        rx = 1130 - i * 112
        ry = 760 - i * 76
        c.drawOval(sk.Rect.MakeLTRB(cx - rx, cy - ry, cx + rx, cy + ry), sk.Paint(Color=argb(colour), AntiAlias=True))
    # rim light on second ring
    c.drawOval(sk.Rect.MakeLTRB(cx - 1018, cy - 684, cx + 1018, cy + 684),
               sk.Paint(Color=argb("#FFE2A8", 110), Style=sk.Paint.kStroke_Style, StrokeWidth=5, AntiAlias=True))
    return save(s, "mirage", 5.5, 5)


def night_drive():
    s = sk.Surface(N, N)
    c = s.getCanvas()
    fill(c, sk.Paint(Shader=linear((0, 0), (0, N), [("#05071A", 0), ("#151038", 0.45), ("#3A1A5C", 0.72), ("#0B0818", 0.76), ("#07060E", 1)])))
    rng = np.random.default_rng(9)
    for _ in range(40):
        x, y = rng.uniform(30, 990), rng.uniform(20, 560)
        circle(c, x, y, rng.uniform(1.0, 2.6), sk.Paint(Color=argb("#EDE6FF", int(rng.uniform(60, 170)))))
    circle(c, 512, 600, 236, sk.Paint(Shader=linear((0, 380), (0, 840), [("#FFD166", 0), ("#FF7A4D", 0.55), ("#FF2E63", 1)])))
    stripes(c, 512, 600, 236, "#1C1238", [(20, 10), (66, 16), (118, 24), (176, 34), (242, 52), (310, 80)])
    # road
    road = sk.Path()
    road.moveTo(372, N)
    road.lineTo(486, 646)
    road.lineTo(538, 646)
    road.lineTo(652, N)
    road.close()
    c.drawPath(road, sk.Paint(Shader=linear((0, 646), (0, N), [("#2A1B44", 0.9), ("#0C0A16", 1)]), AntiAlias=True))
    for i in range(6):
        t0 = i / 6.0
        y0 = 656 + (t0**1.9) * 360
        y1 = 656 + ((t0 + 0.075) ** 1.9) * 360
        half0 = 8 + t0 * 46
        half1 = 8 + (t0 + 0.075) * 46
        line = sk.Path()
        line.moveTo(512 - half0 * 0.05, y0)
        line.lineTo(512 + half0 * 0.05, y0)
        line.lineTo(512 + half1 * 0.05, y1)
        line.lineTo(512 - half1 * 0.05, y1)
        line.close()
        c.drawPath(line, sk.Paint(Color=argb("#FFD36B", 210), AntiAlias=True))
    rect(c, 0, 640, N, 4, sk.Paint(Color=argb("#FF8A6B", 140)))
    return save(s, "night_drive", 5.5, 8)


def slow_sunday():
    s = sk.Surface(N, N)
    c = s.getCanvas()
    fill(c, sk.Paint(Shader=linear((0, 0), (0, N), [("#F7E9CF", 0), ("#F0D8B4", 1)])))
    circle(c, 642, 372, 212, sk.Paint(Shader=radial((590, 320), 300, [("#FFC46B", 0), ("#FF8A3C", 0.55), ("#E8562F", 1)])))
    # terracotta hills
    hills = [
        (640, "#E7B25C", 0.0, 0.55),
        (730, "#D96A3C", 1.4, 0.6),
        (830, "#B44A2E", 2.6, 0.7),
        (930, "#7C3226", 0.6, 0.8),
    ]
    for base, colour, phase, alpha in hills:
        path = sk.Path()
        path.moveTo(-10, base)
        for x in range(-10, N + 21, 16):
            u = x / N * np.pi * 2
            y = base + 34 * np.sin(u * 1.3 + phase) + 12 * np.sin(u * 2.7 + phase * 2)
            path.lineTo(x, y)
        path.lineTo(N + 10, N + 10)
        path.lineTo(-10, N + 10)
        path.close()
        c.drawPath(path, sk.Paint(Color=argb(colour, int(255 * alpha)), AntiAlias=True))
    return save(s, "slow_sunday", 5.0, 14)


def friends_aux():
    s = sk.Surface(N, N)
    c = s.getCanvas()
    fill(c, sk.Paint(Color=argb("#C9F13C")))
    # halftone dots top-right
    for i in range(9):
        for j in range(6):
            r = 4 + i * 1.6
            circle(c, 700 + i * 36, 80 + j * 36, r, sk.Paint(Color=argb("#1E1550", 220)))
    circle(c, 400, 560, 290, sk.Paint(Color=argb("#2B1B8A")))
    circle(c, 650, 560, 206, sk.Paint(Color=argb("#FF4FA3")))
    c.drawArc(sk.Rect.MakeLTRB(120, 280, 680, 840), -60, 230, False,
              sk.Paint(Color=argb("#C9F13C"), Style=sk.Paint.kStroke_Style, StrokeWidth=26, AntiAlias=True, StrokeCap=sk.Paint.kRound_Cap))
    # small white eye
    circle(c, 400, 520, 62, sk.Paint(Color=argb("#F7FFE0")))
    circle(c, 400, 520, 26, sk.Paint(Color=argb("#1E1550")))
    return save(s, "friends_aux", 5.0, 17)


def new_discoveries():
    s = sk.Surface(N, N)
    c = s.getCanvas()
    fill(c, sk.Paint(Shader=linear((0, 0), (N, N), [("#FF5FA2", 0), ("#B14BF0", 0.5), ("#5B4BFF", 1)])))
    # big four-point star
    pts = []
    cx, cy, outer, inner = 512, 470, 270, 58
    for i in range(8):
        a = -np.pi / 2 + i * np.pi / 4
        r = outer if i % 2 == 0 else inner
        pts.append(sk.Point(cx + np.cos(a) * r, cy + np.sin(a) * r))
    star = sk.Path()
    star.moveTo(pts[0].x(), pts[0].y())
    for i in range(8):
        p1, p2 = pts[i], pts[(i + 1) % 8]
        ctrl_x, ctrl_y = (p1.x() + p2.x()) / 2 * 0.72 + cx * 0.28, (p1.y() + p2.y()) / 2 * 0.72 + cy * 0.28
        star.quadTo(ctrl_x, ctrl_y, p2.x(), p2.y())
    star.close()
    c.drawPath(star, sk.Paint(Color=argb("#FFF8E8")))
    circle(c, 812, 800, 54, sk.Paint(Color=argb("#FFE066")))
    c.drawCircle(512, 470, 350, sk.Paint(Color=argb("#FFFFFF", 80), Style=sk.Paint.kStroke_Style, StrokeWidth=4, AntiAlias=True))
    for x, y, r in [(190, 260, 9), (790, 180, 6), (180, 700, 7), (880, 540, 5)]:
        circle(c, x, y, r, sk.Paint(Color=argb("#FFF8E8", 220)))
    return save(s, "new_discoveries", 5.0, 23)


def liked():
    s = sk.Surface(N, N)
    c = s.getCanvas()
    fill(c, sk.Paint(Shader=linear((0, 0), (N, N), [("#FF3D81", 0), ("#B02BD8", 0.55), ("#5B3BFF", 1)])))
    # heart
    heart = sk.Path()
    top, cx = 330, 512
    heart.moveTo(cx, 742)
    heart.cubicTo(196, 606, 188, 396, 356, 330)
    heart.cubicTo(430, 300, 492, 344, cx, 420)
    heart.cubicTo(532, 344, 594, 300, 668, 330)
    heart.cubicTo(836, 396, 828, 606, cx, 742)
    heart.close()
    c.drawPath(heart, sk.Paint(Color=argb("#FFF6F0")))
    c.drawPath(heart, sk.Paint(Color=argb("#000000", 0)))
    return save(s, "liked", 5.0, 29)


# ---------------------------------------------------------------- textures


def vinyl():
    """The dark record surface: grooves plus a slow rotated sheen. RGBA, transparent outside."""
    size = 1024
    s = sk.Surface(size, size)
    c = s.getCanvas()
    c.clear(0)
    cx = cy = size / 2
    r = size / 2 - 6
    # body
    body = sk.Path()
    body.addCircle(cx, cy, r)
    c.save()
    c.clipPath(body, doAntiAlias=True)
    c.drawPaint(sk.Paint(Shader=radial((cx, cy), r, [("#26252E", 0), ("#141318", 0.55), ("#0A0A0E", 1)])))
    # angular sheen: two broad sweeps of light opposite each other
    sweep_colors = [
        argb("#FFFFFF", 0), argb("#FFFFFF", 34), argb("#FFFFFF", 0), argb("#FFFFFF", 0),
        argb("#FFFFFF", 22), argb("#FFFFFF", 0), argb("#FFFFFF", 12), argb("#FFFFFF", 0),
    ]
    c.drawPaint(sk.Paint(Shader=sk.GradientShader.MakeSweep(cx, cy, sweep_colors), BlendMode=sk.BlendMode.kPlus))
    # grooves
    rng = np.random.default_rng(4)
    radius = r * 0.985
    while radius > r * 0.40:
        shade = 255 if rng.random() > 0.5 else 0
        alpha = int(rng.uniform(4, 16))
        c.drawCircle(cx, cy, radius, sk.Paint(Color=(alpha << 24) | (shade << 16) | (shade << 8) | shade,
                                              Style=sk.Paint.kStroke_Style, StrokeWidth=1.6, AntiAlias=True))
        radius -= rng.uniform(3.0, 5.6)
    # groove track bands (slightly wider, darker)
    for band in (0.93, 0.84, 0.76, 0.67, 0.58, 0.49):
        c.drawCircle(cx, cy, r * band, sk.Paint(Color=argb("#000000", 70), Style=sk.Paint.kStroke_Style, StrokeWidth=2.4, AntiAlias=True))
        c.drawCircle(cx, cy, r * band - 2.2, sk.Paint(Color=argb("#FFFFFF", 22), Style=sk.Paint.kStroke_Style, StrokeWidth=1.2, AntiAlias=True))
    # label seat
    c.drawCircle(cx, cy, r * 0.385, sk.Paint(Color=argb("#08080B", 235)))
    c.restore()
    # rim highlight
    c.drawCircle(cx, cy, r - 1, sk.Paint(Color=argb("#FFFFFF", 46), Style=sk.Paint.kStroke_Style, StrokeWidth=3, AntiAlias=True))
    c.drawArc(sk.Rect.MakeLTRB(cx - r + 6, cy - r + 6, cx + r - 6, cy + r - 6), -70, 70, False,
              sk.Paint(Color=argb("#FFFFFF", 80), Style=sk.Paint.kStroke_Style, StrokeWidth=4, AntiAlias=True, StrokeCap=sk.Paint.kRound_Cap))
    pixels = s.makeImageSnapshot().toarray(colorType=sk.kRGBA_8888_ColorType, alphaType=sk.kPremul_AlphaType)
    image = sk.Image.fromarray(np.ascontiguousarray(pixels), colorType=sk.kRGBA_8888_ColorType, alphaType=sk.kPremul_AlphaType, copy=True)
    path = ASSETS / "vinyl.png"
    path.write_bytes(bytes(image.encodeToData(sk.kPNG, 100)))
    return path


def icon():
    """Use the real app icon, resized and masked to the rounded app-icon shape."""
    source = cv2.imread(str(ICON_SOURCE), cv2.IMREAD_UNCHANGED)
    if source is None:
        raise FileNotFoundError(ICON_SOURCE)
    source = cv2.cvtColor(source, cv2.COLOR_BGRA2RGBA if source.shape[2] == 4 else cv2.COLOR_BGR2RGBA)
    out = cv2.resize(source, (512, 512), interpolation=cv2.INTER_AREA)
    # rounded-square mask
    mask = np.zeros((512, 512), dtype="u1")
    radius = 116
    cv2.rectangle(mask, (radius, 0), (511 - radius, 511), 255, -1)
    cv2.rectangle(mask, (0, radius), (511, 511 - radius), 255, -1)
    for cx, cy in [(radius, radius), (511 - radius, radius), (radius, 511 - radius), (511 - radius, 511 - radius)]:
        cv2.circle(mask, (cx, cy), radius, 255, -1, cv2.LINE_AA)
    out[:, :, 3] = mask
    rgba = cv2.cvtColor(out, cv2.COLOR_RGBA2BGRA)
    path = ASSETS / "icon.png"
    cv2.imwrite(str(path), rgba)
    return path


def backdrops():
    """Wide, blurred copies of the hero covers: the glow behind the player."""
    out = []
    for name in ("last_light", "low_tide", "mirage", "night_drive"):
        cover = cv2.imread(str(COVERS / f"{name}.png"))
        square = cv2.resize(cover, (960, 960), interpolation=cv2.INTER_AREA)
        wide = square[210:750]
        blurred = cv2.GaussianBlur(wide, (0, 0), 34)
        hsv = cv2.cvtColor(blurred, cv2.COLOR_BGR2HSV).astype("f")
        hsv[:, :, 1] = np.clip(hsv[:, :, 1] * 1.35, 0, 255)
        blurred = cv2.cvtColor(hsv.astype("u1"), cv2.COLOR_HSV2BGR)
        path = ASSETS / f"bg_{name}.png"
        cv2.imwrite(str(path), blurred)
        out.append(path)
    return out


def main():
    COVERS.mkdir(parents=True, exist_ok=True)
    made = [last_light(), low_tide(), mirage(), night_drive(), slow_sunday(), friends_aux(), new_discoveries(), liked(), vinyl(), icon()]
    made += backdrops()
    for p in made:
        print(p.relative_to(HERE))


if __name__ == "__main__":
    main()
