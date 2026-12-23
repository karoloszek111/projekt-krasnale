#!/usr/bin/env python3
"""Przygotowuje grafiki do Krasnalowych Szachów 2.0.

1. Tnie raw_sprites.png (6 kolumn x 2 wiersze, ciemne tło) na 12 przezroczystych
   sprite'ów assets/gnome_<gracz>_<figura>.png, gracz 0..1, figura 1..6.
2. Rysuje fire.png, barricade.png, mushroom.png i heart.png w stylu filcu i drewna.

Użycie: python3 tools/prepare_assets.py [--input raw_sprites.png] [--output assets]
Wymaga tylko biblioteki Pillow. Wynik jest powtarzalny (stałe ziarno losowe).
"""
import argparse
import math
import random
import sys
from collections import deque
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
COLS, ROWS = 6, 2

# Różnica względem tła: do LO piksel jest tłem, od HI w pełni sprite'em.
LO, HI = 8, 28
OUTLINE = 5        # węższe ciemne przejścia to kontury, tło przez nie nie przecieka
MIN_HOLE = 40      # mniejsze ciemne plamki wewnątrz postaci to cienie, nie dziury
MIN_PART = 12      # drobniejsze skupiska pikseli to szum tła
MARGIN = 6


# --------------------------------------------------------------- cięcie siatki

def regions(mask, w, h, diagonal):
    """Spójne obszary maski (bytes 0/1) jako listy indeksów pikseli."""
    seen = bytearray(w * h)
    steps = [(1, 0), (-1, 0), (0, 1), (0, -1)]
    if diagonal:
        steps += [(1, 1), (1, -1), (-1, 1), (-1, -1)]
    for start in range(w * h):
        if not mask[start] or seen[start]:
            continue
        seen[start] = 1
        queue, found = deque([start]), []
        while queue:
            i = queue.popleft()
            found.append(i)
            x, y = i % w, i // w
            for dx, dy in steps:
                nx, ny = x + dx, y + dy
                if 0 <= nx < w and 0 <= ny < h:
                    j = ny * w + nx
                    if mask[j] and not seen[j]:
                        seen[j] = 1
                        queue.append(j)
        yield found


def background_colour(img):
    """Mediana koloru ramki obrazu."""
    w, h = img.size
    px = img.load()
    edge = [px[x, y] for x in range(w) for y in (0, h - 1)]
    edge += [px[x, y] for y in range(h) for x in (0, w - 1)]
    return tuple(sorted(c[i] for c in edge)[len(edge) // 2] for i in range(3))


def cut_background(img):
    """Zamienia ciemne tło na przezroczystość, zachowując ciemne kontury postaci."""
    w, h = img.size
    bg = background_colour(img)
    bands = [b.point([abs(v - c) for v in range(256)]) for b, c in zip(img.split(), bg)]
    diff = ImageChops.lighter(ImageChops.lighter(bands[0], bands[1]), bands[2])
    d = diff.tobytes()

    # Kontury mają prawie kolor tła. Zwężenie maski zamyka je przed zalewaniem,
    # a po wybraniu tła maska jest poszerzana z powrotem do krawędzi postaci.
    dark = diff.point([255 if v < HI else 0 for v in range(256)])
    core = dark.filter(ImageFilter.MinFilter(OUTLINE)).tobytes()
    chosen = bytearray(w * h)
    for area in regions(core, w, h, diagonal=False):
        touches_edge = any(i % w in (0, w - 1) or i // w in (0, h - 1) for i in area)
        # Zamknięta dziura (np. między ręką a widłami) musi mieć kolor tła.
        pure = sum(d[i] <= LO for i in area)
        if touches_edge or (pure >= MIN_HOLE and pure * 10 > len(area) * 9):
            for i in area:
                chosen[i] = 255
    grown = Image.frombytes("L", (w, h), bytes(chosen)).filter(ImageFilter.MaxFilter(OUTLINE + 2))
    outside = ImageChops.multiply(grown, dark).tobytes()
    ramp = [max(0, min(255, (v - LO) * 255 // (HI - LO))) for v in range(256)]
    alpha = bytes(ramp[v] if o else 255 for v, o in zip(d, outside))

    # Odjęcie koloru tła z półprzezroczystych krawędzi, żeby nie było obwódki.
    rgb = bytearray(img.tobytes())
    for i in range(w * h):
        a = alpha[i]
        if outside[i] and 0 < a < 255:
            for c in range(3):
                v = (rgb[3 * i + c] * 255 - bg[c] * (255 - a)) // a
                rgb[3 * i + c] = max(0, min(255, v))
    out = Image.frombytes("RGB", (w, h), bytes(rgb))
    out.putalpha(Image.frombytes("L", (w, h), alpha))
    return out


def slice_sprites(source, out_dir):
    """Postacie wystają poza równe komórki siatki, więc każdy spójny kształt
    trafia w całości do komórki, w której leży jego środek."""
    sheet = cut_background(Image.open(source).convert("RGB"))
    w, h = sheet.size
    alpha = sheet.getchannel("A").tobytes()

    cells = {}
    for area in regions(bytes(a > 0 for a in alpha), w, h, diagonal=True):
        if len(area) < MIN_PART:
            continue
        cx = sum(i % w for i in area) / len(area)
        cy = sum(i // w for i in area) / len(area)
        key = (min(ROWS - 1, int(cy * ROWS / h)), min(COLS - 1, int(cx * COLS / w)))
        cells.setdefault(key, []).extend(area)

    missing = [(r, c + 1) for r in range(ROWS) for c in range(COLS) if (r, c) not in cells]
    if missing:
        sys.exit(f"BŁĄD: puste komórki siatki (wiersz, kolumna): {missing}")

    # Wspólne płótno: ta sama skala i linia stóp dla wszystkich figur,
    # a oś postaci (środek ciężkości) zawsze w połowie szerokości.
    info, half = {}, 0
    for key, area in cells.items():
        xs = [i % w for i in area]
        weight = sum(alpha[i] for i in area)
        axis = round(sum((i % w) * alpha[i] for i in area) / weight)
        info[key] = axis
        half = max(half, axis - min(xs), max(xs) - axis)
    tops = [min(i // w for (r, _), a in cells.items() if r == row for i in a) for row in range(ROWS)]
    bottoms = [max(i // w for (r, _), a in cells.items() if r == row for i in a) for row in range(ROWS)]
    height = max(b - t for t, b in zip(tops, bottoms)) + 1 + 2 * MARGIN
    width = 2 * (half + MARGIN) + 1

    for (row, col), area in sorted(cells.items()):
        keep = bytearray(w * h)
        for i in area:
            keep[i] = alpha[i]
        single = sheet.copy()
        single.putalpha(Image.frombytes("L", (w, h), bytes(keep)))
        left = info[row, col] - half - MARGIN
        low = bottoms[row] + MARGIN + 1
        sprite = single.crop((left, low - height, left + width, low))
        path = out_dir / f"gnome_{row}_{col + 1}.png"
        sprite.save(path)
        print(f"  {path.name}  {width}x{height}")


# ------------------------------------------------------ grafiki filc i drewno

SIZE, SS = 256, 4          # rozmiar końcowy i nadpróbkowanie
BIG = SIZE * SS
THREAD = (247, 226, 190)


def noise(rng, step_x, step_y):
    """Szum rozciągnięty do pełnego płótna; różne kroki dają włókna lub słoje."""
    w, h = max(2, BIG // step_x), max(2, BIG // step_y)
    return Image.frombytes("L", (w, h), rng.randbytes(w * h)).resize((BIG, BIG), Image.BICUBIC)


def shape(draw_fn):
    mask = Image.new("L", (BIG, BIG), 0)
    draw_fn(ImageDraw.Draw(mask))
    return mask


def scaled(points):
    return [(x * SS, y * SS) for x, y in points]


def shade(colour, texture, strength):
    """Kolor rozjaśniany i przyciemniany teksturą w skali szarości."""
    channels = []
    for c in colour:
        table = [max(0, min(255, round(c * (1 + strength * (v - 128) / 128)))) for v in range(256)]
        channels.append(texture.point(table))
    return Image.merge("RGB", channels)


def layer(canvas, mask, colour, texture, strength=0.22, bevel=5):
    """Nakłada kształt z cieniem pod spodem i wypukłym brzegiem."""
    shadow = ImageChops.offset(mask, 0, 3 * SS).filter(ImageFilter.GaussianBlur(3 * SS))
    canvas.alpha_composite(Image.merge("RGBA", [Image.new("L", mask.size, 20)] * 3
                                       + [shadow.point([v * 2 // 5 for v in range(256)])]))
    body = shade(colour, texture, strength)
    soft = mask.filter(ImageFilter.GaussianBlur(bevel * SS))
    shift = bevel * SS // 2
    light = ImageChops.subtract(soft, ImageChops.offset(soft, shift, shift), 1, 0)
    dark = ImageChops.subtract(soft, ImageChops.offset(soft, -shift, -shift), 1, 0)
    body.paste((255, 244, 225), mask=light.point([min(110, v) for v in range(256)]))
    body.paste((25, 12, 8), mask=dark.point([min(150, v * 2) for v in range(256)]))
    canvas.paste(body, mask=mask)


def felt(rng):
    return Image.blend(noise(rng, 5, 5), noise(rng, 26, 26), 0.35)


def wood(rng, horizontal=True):
    grain = noise(rng, 200, 7) if horizontal else noise(rng, 7, 200)
    return Image.blend(grain, noise(rng, 6, 6), 0.2)


def stitches(canvas, points, colour=THREAD, dash=8, gap=6, width=2.4, closed=True):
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
                _thread(draw, start, colour, width)
                start = None
        pos += length
    if start:
        _thread(draw, start, colour, width)


def _thread(draw, pts, colour, width):
    r = width * SS / 2
    for offset, tint in ((1.3 * SS, (60, 25, 15, 255)), (0, colour + (255,))):
        line = [(x * SS, y * SS + offset) for x, y in pts]
        if len(line) > 1:
            draw.line(line, fill=tint, width=round(2 * r), joint="curve")
        for x, y in (line[0], line[-1]):
            draw.ellipse((x - r, y - r, x + r, y + r), fill=tint)


def shrink(points, factor, cx, cy):
    return [(cx + (x - cx) * factor, cy + (y - cy) * factor) for x, y in points]


def finish(canvas, path):
    canvas.resize((SIZE, SIZE), Image.LANCZOS).save(path)
    print(f"  {path.name}  {SIZE}x{SIZE}")


def blank():
    return Image.new("RGBA", (BIG, BIG), (0, 0, 0, 0))


def heart_points(cx, cy, scale):
    pts = []
    for i in range(160):
        t = 2 * math.pi * i / 160
        x = 16 * math.sin(t) ** 3
        y = 13 * math.cos(t) - 5 * math.cos(2 * t) - 2 * math.cos(3 * t) - math.cos(4 * t)
        pts.append((cx + x * scale, cy - y * scale))
    return pts


def draw_heart(path, rng):
    canvas = blank()
    pts = heart_points(128, 118, 6.9)
    layer(canvas, shape(lambda d: d.polygon(scaled(pts), fill=255)), (196, 34, 40), felt(rng), bevel=8)
    stitches(canvas, heart_points(128, 119, 5.7))
    finish(canvas, path)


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


def log_quad(x0, y0, x1, y1, thick):
    length = math.hypot(x1 - x0, y1 - y0)
    nx, ny = -(y1 - y0) / length * thick / 2, (x1 - x0) / length * thick / 2
    return [(x0 + nx, y0 + ny), (x1 + nx, y1 + ny), (x1 - nx, y1 - ny), (x0 - nx, y0 - ny)]


def draw_fire(path, rng):
    canvas = blank()
    flame = smooth([(128, 14), (150, 62), (178, 84), (196, 66), (206, 124), (190, 186),
                    (128, 208), (66, 186), (50, 128), (66, 88), (86, 104), (104, 66)])
    tones = [(1.0, (201, 52, 28)), (0.70, (236, 120, 30)), (0.42, (250, 196, 66))]
    for factor, colour in tones:
        pts = shrink(flame, factor, 128, 196)
        layer(canvas, shape(lambda d: d.polygon(scaled(pts), fill=255)), colour, felt(rng))
    stitches(canvas, shrink(flame, 0.87, 128, 186))
    for x0, y0, x1, y1 in ((42, 226, 208, 184), (214, 226, 48, 184)):
        def log(d, a=(x0, y0), b=(x1, y1)):
            d.polygon(scaled(log_quad(*a, *b, 27)), fill=255)
            for x, y in (a, b):
                d.ellipse(((x - 13.5) * SS, (y - 13.5) * SS, (x + 13.5) * SS, (y + 13.5) * SS), fill=255)
        layer(canvas, shape(log), (124, 78, 42), wood(rng), 0.35)
        end = shape(lambda d: d.ellipse(((x0 - 10) * SS, (y0 - 10) * SS, (x0 + 10) * SS, (y0 + 10) * SS), fill=255))
        layer(canvas, end, (206, 160, 104), wood(rng), 0.2, bevel=2)
        ImageDraw.Draw(canvas).ellipse(((x0 - 5) * SS, (y0 - 5) * SS, (x0 + 5) * SS, (y0 + 5) * SS),
                                       outline=(140, 92, 50, 255), width=SS)
    finish(canvas, path)


def draw_barricade(path, rng):
    canvas = blank()

    def plank(points, colour, horizontal):
        layer(canvas, shape(lambda d: d.polygon(scaled(points), fill=255)), colour,
              wood(rng, horizontal), 0.38, bevel=3)

    plank([(48, 34), (62, 22), (78, 36), (82, 232), (50, 232)], (112, 70, 38), False)
    plank([(178, 38), (194, 24), (208, 36), (206, 232), (174, 232)], (112, 70, 38), False)
    plank([(20, 74), (232, 58), (238, 92), (24, 108)], (164, 110, 62), True)
    plank([(16, 122), (236, 134), (232, 168), (20, 156)], (150, 98, 54), True)
    plank([(22, 186), (238, 174), (234, 206), (18, 218)], (170, 116, 66), True)
    draw = ImageDraw.Draw(canvas)
    for x, y in ((65, 88), (192, 78), (66, 142), (190, 149), (66, 198), (190, 193)):
        for r, fill in ((6.5, (48, 30, 20, 255)), (5, (150, 146, 140, 255)), (2, (222, 218, 208, 255))):
            shift = 1.5 if r == 2 else 0
            draw.ellipse(((x - shift - r) * SS, (y - shift - r) * SS,
                          (x - shift + r) * SS, (y - shift + r) * SS), fill=fill)
    finish(canvas, path)


def draw_mushroom(path, rng):
    canvas = blank()
    stem = smooth([(104, 128), (152, 128), (156, 180), (170, 226), (128, 238), (86, 226), (100, 180)])
    layer(canvas, shape(lambda d: d.polygon(scaled(stem), fill=255)), (236, 220, 190), felt(rng), 0.15)
    gills = shape(lambda d: d.ellipse((38 * SS, 112 * SS, 218 * SS, 160 * SS), fill=255))
    layer(canvas, gills, (206, 178, 138), felt(rng), 0.15)
    cap = smooth([(128, 20), (186, 40), (226, 92), (232, 132), (182, 146), (128, 150),
                  (74, 146), (24, 132), (30, 92), (70, 40)])
    layer(canvas, shape(lambda d: d.polygon(scaled(cap), fill=255)), (192, 36, 38), felt(rng), bevel=8)
    for x, y, rx, ry in ((128, 58, 21, 17), (74, 84, 17, 15), (182, 86, 18, 15), (124, 110, 16, 12),
                         (52, 118, 9, 7), (206, 120, 9, 7)):
        spot = shape(lambda d: d.ellipse(((x - rx) * SS, (y - ry) * SS, (x + rx) * SS, (y + ry) * SS), fill=255))
        layer(canvas, spot, (246, 236, 214), felt(rng), 0.12, bevel=2)
    stitches(canvas, shrink(cap, 0.9, 128, 92))
    finish(canvas, path)


# ----------------------------------------------------------------------- start

def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--input", type=Path, default=ROOT / "raw_sprites.png")
    parser.add_argument("--output", type=Path, default=ROOT / "assets")
    args = parser.parse_args()

    if not args.input.is_file():
        sys.exit(f"BŁĄD: brak pliku {args.input}")
    args.output.mkdir(parents=True, exist_ok=True)

    print(f"Sprite'y z {args.input}:")
    slice_sprites(args.input, args.output)
    print("Grafiki filcowo-drewniane:")
    for seed, (name, draw) in enumerate((("fire", draw_fire), ("barricade", draw_barricade),
                                         ("mushroom", draw_mushroom), ("heart", draw_heart)), 1):
        draw(args.output / f"{name}.png", random.Random(seed))


if __name__ == "__main__":
    main()
