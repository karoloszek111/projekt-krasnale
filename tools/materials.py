"""Wspólne materiały do rysowania grafik: filc, drewno, cienie i ściegi."""
import math

from PIL import Image, ImageChops, ImageDraw, ImageFilter

SIZE, SS = 256, 4          # rozmiar końcowy i nadpróbkowanie
BIG = SIZE * SS
THREAD = (247, 226, 190)


def noise(rng, step_x, step_y, size=(BIG, BIG)):
    """Szum rozciągnięty do pełnego płótna; różne kroki dają włókna lub słoje."""
    w, h = max(2, size[0] // step_x), max(2, size[1] // step_y)
    return Image.frombytes("L", (w, h), rng.randbytes(w * h)).resize(size, Image.BICUBIC)


def shape(draw_fn, size=(BIG, BIG)):
    mask = Image.new("L", size, 0)
    draw_fn(ImageDraw.Draw(mask))
    return mask


def scaled(points, ss=SS):
    return [(x * ss, y * ss) for x, y in points]


def shade(colour, texture, strength):
    """Kolor rozjaśniany i przyciemniany teksturą w skali szarości."""
    channels = []
    for c in colour:
        table = [max(0, min(255, round(c * (1 + strength * (v - 128) / 128)))) for v in range(256)]
        channels.append(texture.point(table))
    return Image.merge("RGB", channels)


def layer(canvas, mask, colour, texture, strength=0.22, bevel=5, ss=SS):
    """Nakłada kształt z cieniem pod spodem i wypukłym brzegiem."""
    shadow = ImageChops.offset(mask, 0, 3 * ss).filter(ImageFilter.GaussianBlur(3 * ss))
    canvas.alpha_composite(Image.merge("RGBA", [Image.new("L", mask.size, 20)] * 3
                                       + [shadow.point([v * 2 // 5 for v in range(256)])]))
    body = shade(colour, texture, strength)
    soft = mask.filter(ImageFilter.GaussianBlur(bevel * ss))
    shift = bevel * ss // 2
    light = ImageChops.subtract(soft, ImageChops.offset(soft, shift, shift), 1, 0)
    dark = ImageChops.subtract(soft, ImageChops.offset(soft, -shift, -shift), 1, 0)
    body.paste((255, 244, 225), mask=light.point([min(110, v) for v in range(256)]))
    body.paste((25, 12, 8), mask=dark.point([min(150, v * 2) for v in range(256)]))
    canvas.paste(body, mask=mask)


def felt(rng, size=(BIG, BIG)):
    return Image.blend(noise(rng, 5, 5, size), noise(rng, 26, 26, size), 0.35)


def wood(rng, horizontal=True, size=(BIG, BIG)):
    grain = noise(rng, 200, 7, size) if horizontal else noise(rng, 7, 200, size)
    return Image.blend(grain, noise(rng, 6, 6, size), 0.2)


def stitches(canvas, points, colour=THREAD, dash=8, gap=6, width=2.4, closed=True, ss=SS):
    """Przerywany ścieg wzdłuż łamanej (współrzędne w skali 256)."""
    draw = ImageDraw.Draw(canvas)
    pts = list(points) + ([points[0]] if closed else [])
    pos, start = 0.0, None
    for (x0, y0), (x1, y1) in zip(pts, pts[1:]):
        length = math.hypot(x1 - x0, y1 - y0)
        steps = max(1, int(length * 2))
        for s in range(steps):
            t = s / steps
            p = (x0 + (x1 - x0) * t, y0 + (y1 - y0) * t)
            on = (pos + length * t) % (dash + gap) < dash
            if on and start is None:
                start = [p]
            elif on:
                start.append(p)
            elif start:
                _thread(draw, start, colour, width, ss)
                start = None
        pos += length
    if start:
        _thread(draw, start, colour, width, ss)


def _thread(draw, pts, colour, width, ss):
    r = width * ss / 2
    for offset, tint in ((1.3 * ss, (60, 25, 15, 255)), (0, colour + (255,))):
        line = [(x * ss, y * ss + offset) for x, y in pts]
        if len(line) > 1:
            draw.line(line, fill=tint, width=round(2 * r), joint="curve")
        for x, y in (line[0], line[-1]):
            draw.ellipse((x - r, y - r, x + r, y + r), fill=tint)


def shrink(points, factor, cx, cy):
    return [(cx + (x - cx) * factor, cy + (y - cy) * factor) for x, y in points]


def smooth(points, per_segment=14):
    """Zamknięta krzywa Catmulla-Roma przez podane punkty."""
    out, n = [], len(points)
    for i in range(n):
        p0, p1, p2, p3 = (points[(i + k) % n] for k in (-1, 0, 1, 2))
        for s in range(per_segment):
            t = s / per_segment
            out.append(tuple(0.5 * (2 * b + (c - a) * t + (2 * a - 5 * b + 4 * c - d) * t * t
                                    + (3 * b - a - 3 * c + d) * t ** 3)
                             for a, b, c, d in zip(p0, p1, p2, p3)))
    return out
