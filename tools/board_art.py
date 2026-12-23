"""Grafiki 2D do sceny 3D: stół, runy, światła, panele HUD i tablica zasad.

Rozmiary paneli i tablicy muszą zgadzać się ze stałymi na początku src/render.asm.
"""
import math
import random
import re
import sys
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

from materials import felt, layer, noise, scaled, shade, shape, stitches, wood

CELL = 88                                   # układ run i świateł na polu
PANEL_W, PANEL_H = 240, 752
RULES_W, RULES_H = 920, 704                 # tablica zasad
PAGE_W, PAGE_H = 868, 452                   # jej kartka

RED, BLUE = (178, 34, 38), (44, 80, 152)
CREAM = (232, 220, 194)
FONT = Path("/usr/share/fonts/opentype/lobstertwo/LobsterTwo-Bold.otf")   # pakiet fonts-lobstertwo


def empty(size, colour=(0, 0, 0, 0)):
    return Image.new("RGBA", size, colour)


def tint(canvas, mask, colour, opacity):
    """Barwi płótno przez maskę, nie zmieniając jego przezroczystości."""
    alpha = canvas.getchannel("A")
    canvas.paste(colour, mask=mask.point([round(v * opacity) for v in range(256)]))
    canvas.putalpha(alpha)


def rounded(size, box, radius, ss):
    return shape(lambda d: d.rounded_rectangle([v * ss for v in box], radius * ss, fill=255), size)


def carve(canvas, lines, ss, opacity=0.5):
    """Rowek w drewnie: ciemna linia i jasna krawędź tuż pod nią."""
    tint(canvas, ImageChops.offset(lines, ss // 2, ss), (255, 246, 222), opacity)
    tint(canvas, lines, (96, 62, 30), opacity)


# --------------------------------------------------------------- stół i światła

def draw_table(path):
    """Blat widziany z góry; w grze ma ok. 100 pikseli na pole."""
    size, rng = (2048, 2048), random.Random(11)
    canvas = empty(size, (48, 28, 16, 255))
    y = 0
    while y < size[1]:
        height = rng.randrange(170, 240)
        x = -rng.randrange(0, 900)
        while x < size[0]:
            length = rng.randrange(1100, 1700)
            plank = shape(lambda d: d.rounded_rectangle((x, y, x + length - 5, y + height - 5), 8, fill=255), size)
            base = rng.choice(((138, 92, 54), (124, 82, 47), (148, 100, 59), (132, 86, 52)))
            layer(canvas, plank, base, wood(rng, True, size), 0.36, 2, 2)
            x += length
        y += height
    canvas.convert("RGB").save(path)


def draw_beam(path):
    """Listwa ramy planszy: ciemne drewno ze słojami wzdłuż."""
    size, rng = (1024, 128), random.Random(12)
    canvas = empty(size, (92, 56, 30, 255))
    layer(canvas, Image.new("L", size, 255), (112, 70, 38), wood(rng, True, size), 0.5, 2, 2)
    canvas.convert("RGB").save(path)


def draw_soft(path, power):
    """Miękka biała kropka: im większa potęga, tym mniejszy rdzeń."""
    canvas = empty((128, 128), (255, 255, 255, 0))
    canvas.putalpha(Image.radial_gradient("L").resize((128, 128)).point(
        [round(255 * max(0, 1 - v / 181) ** power) if v < 181 else 0 for v in range(256)]))
    canvas.save(path)


def draw_flame(path):
    """Biały język ognia do barwienia: łza z jasnym dołem."""
    size = (256, 256)
    drop = [(128 + 74 * math.sin(a) * (0.5 - 0.5 * math.cos(a)) ** 0.8, 138 - 104 * math.cos(a))
            for a in (2 * math.pi * i / 80 for i in range(80))]
    mask = shape(lambda d: d.polygon(drop, fill=255), size).filter(ImageFilter.GaussianBlur(7))
    canvas = empty(size, (255, 255, 255, 0))
    canvas.putalpha(mask)
    canvas.save(path)


def glow_ring(size, box, colour, width, blur, ss=2):
    """Świecąca elipsa: szeroka poświata i jasny rdzeń."""
    full = (size[0] * ss, size[1] * ss)
    ring = shape(lambda d: d.ellipse([v * ss for v in box], outline=255, width=round(width * ss)), full)
    halo = ring.filter(ImageFilter.GaussianBlur(blur * ss)).point([min(255, v * 2) for v in range(256)])
    canvas = empty(full, colour + (0,))
    canvas.putalpha(ImageChops.lighter(halo, ring))
    core = shape(lambda d: d.ellipse([v * ss for v in box], outline=255, width=max(1, round(width * ss / 3))), full)
    canvas.paste((255, 255, 245, 255), mask=core)
    return canvas


def draw_lights(out_dir):
    box = (9, 9, CELL - 9, CELL - 9)
    glow_ring((CELL, CELL), box, (90, 226, 255), 4, 4, 3).save(out_dir / "select.png")
    # Białe pierścienie, render.asm nadaje im kolor
    glow_ring((CELL, CELL), box, (255, 255, 255), 5, 5, 3).save(out_dir / "fire_ring.png")
    glow_ring((CELL, CELL), (12, 12, CELL - 12, CELL - 12), (255, 255, 255), 9, 6, 6).save(out_dir / "wave.png")
    glow_ring((PANEL_W, PANEL_W), (27, 27, PANEL_W - 27, PANEL_W - 27), (255, 200, 84), 6, 8).save(out_dir / "turn.png")


# Runy fuþarku jako łamane w kwadracie -1..1
RUNES = {
    "step_0": [[(-.35, 1), (-.35, -1)], [(-.35, -.45), (.5, -1)], [(-.35, .15), (.5, -.4)]],        # fehu
    "step_1": [[(0, 1), (0, -1)], [(-.65, -1), (0, -.15), (.65, -1)]],                              # algiz
    "step_2": [[(-.6, 1), (.45, -.25), (0, -1), (-.45, -.25), (.6, 1)]],                            # othala
    "step_3": [[(0, 1), (0, -1)], [(-.6, -.35), (0, -1), (.6, -.35)]],                              # tiwaz
    "capture": [[(-.7, -1), (.7, 1)], [(.7, -1), (-.7, 1)]],                                        # gebo
    "skill": [[(-.7, 1), (-.7, -1), (.7, 1), (.7, -1), (-.7, 1)]],                                  # dagaz
}
CYAN, GOLD = (72, 222, 255), (255, 184, 28)


def glowing(size, mask, colour, blur):
    """Poświata w kolorze i rozjaśniony rdzeń z podanej maski."""
    halo = mask.filter(ImageFilter.GaussianBlur(blur)).point([min(255, round(v * 2.2)) for v in range(256)])
    canvas = empty(size, colour + (0,))
    canvas.putalpha(ImageChops.lighter(halo, mask))
    core = mask.filter(ImageFilter.MinFilter(5))
    canvas.paste(tuple((c + 510) // 3 for c in colour) + (255,), mask=core)
    return canvas


def draw_runes(out_dir):
    ss = 4
    size = (CELL * ss, CELL * ss)
    for name, strokes in RUNES.items():
        frame_colour = GOLD if name == "capture" else CYAN
        rune_colour = CYAN if name.startswith("step") else GOLD

        # Narożniki ramki i elipsa, jak podświetlenia na makiecie
        def frame(d):
            for x, sx in ((6, 1), (CELL - 6, -1)):
                for y, sy in ((6, 1), (CELL - 6, -1)):
                    d.line(scaled([(x + 15 * sx, y), (x, y), (x, y + 13 * sy)], ss), fill=255, width=9, joint="curve")
            d.ellipse([v * ss for v in (14, 12, CELL - 14, CELL - 12)], outline=255, width=8)

        def rune(d):
            for line in strokes:
                pts = scaled([(CELL / 2 + x * 13, CELL / 2 + y * 15) for x, y in line], ss)
                d.line(pts, fill=255, width=14, joint="curve")
                for x, y in pts:
                    d.ellipse((x - 7, y - 7, x + 7, y + 7), fill=255)

        # Ciemny podkład, żeby złoto było czytelne także na jasnej brzozie
        both = ImageChops.lighter(shape(frame, size), shape(rune, size)).filter(ImageFilter.GaussianBlur(9))
        canvas = empty(size, (58, 30, 8, 0))
        canvas.putalpha(both.point([min(190, v * 2) for v in range(256)]))
        canvas.alpha_composite(glowing(size, shape(frame, size), frame_colour, 12))
        canvas.alpha_composite(glowing(size, shape(rune, size), rune_colour, 14))
        canvas.resize((256, 256), Image.LANCZOS).save(out_dir / f"rune_{name}.png")


def star(cx, cy, r):
    return [(cx + (r if i % 2 == 0 else r * 0.45) * math.sin(math.pi * i / 5),
             cy - (r if i % 2 == 0 else r * 0.45) * math.cos(math.pi * i / 5)) for i in range(10)]


def draw_star(path):
    """Gwiazdka do cząsteczek: jasna, z ciemnym brzegiem, render.asm nadaje jej kolor."""
    size = (384, 384)
    canvas = empty(size, (140, 96, 60, 0))
    canvas.paste((140, 96, 60, 255), mask=shape(lambda d: d.polygon(star(192, 200, 180), fill=255), size))
    canvas.paste((255, 255, 255, 255), mask=shape(lambda d: d.polygon(star(192, 200, 132), fill=255), size))
    canvas.resize((128, 128), Image.LANCZOS).save(path)


def draw_pip(path):
    """Guzik odliczający cooldown."""
    ss, rng = 8, random.Random(73)
    size = (48 * ss, 48 * ss)
    canvas = empty(size)
    for r, tone in ((21, (66, 40, 22)), (17, (226, 170, 82))):
        mask = shape(lambda d: d.ellipse([v * ss for v in (24 - r, 23 - r, 24 + r, 23 + r)], fill=255), size)
        layer(canvas, mask, tone, felt(rng, size), 0.2, 2, ss)
    draw = ImageDraw.Draw(canvas)
    for dx in (-5, 5):
        draw.ellipse([v * ss for v in (24 + dx - 3, 20, 24 + dx + 3, 26)], fill=(66, 40, 22, 255))
    canvas.resize((48, 48), Image.LANCZOS).save(path)


def draw_banner(path, colour, winner, seed):
    ss, rng = 2, random.Random(seed)
    w, h = 640, 220
    size = (w * ss, h * ss)
    canvas = empty(size)
    layer(canvas, rounded(size, (8, 8, w - 8, h - 12), 24, ss), (124, 80, 46), wood(rng, True, size), 0.42, 5, ss)
    layer(canvas, rounded(size, (30, 28, w - 30, h - 32), 16, ss), CREAM, felt(rng, size), 0.12, 3, ss)
    corners = [(40, 38), (w - 40, 38), (w - 40, h - 42), (40, h - 42)]
    stitches(canvas, corners, colour, 10, 7, 2.4, True, ss)
    ImageDraw.Draw(canvas).text((w * ss / 2, 80 * ss), winner, font=ImageFont.truetype(str(FONT), 66 * ss),
                                fill=colour + (255,), anchor="mm")
    canvas.resize((w, h), Image.LANCZOS).save(path)


# --------------------------------------------------------------------- panele

def circle(cx, cy, r, count=120):
    return [(cx + r * math.cos(2 * math.pi * i / count), cy + r * math.sin(2 * math.pi * i / count))
            for i in range(count)]


def draw_panel(path, colour, seed, mirrored):
    ss, rng = 3, random.Random(seed)
    size = (PANEL_W * ss, PANEL_H * ss)
    thread = tuple(min(255, c + 60) for c in colour)
    canvas = empty(size)

    def add(mask_fn, tone, texture, strength=0.22, bevel=4):
        layer(canvas, shape(mask_fn, size), tone, texture, strength, bevel, ss)

    def poly(points):
        return lambda d: d.polygon(scaled(points, ss), fill=255)

    grain = wood(rng, False, size)
    add(lambda d: d.rounded_rectangle([v * ss for v in (5, 5, PANEL_W - 5, PANEL_H - 7)], 22 * ss, fill=255),
        (124, 80, 46), grain, 0.42, 5)
    seams = shape(lambda d: [d.line(scaled([(x, 14), (x + rng.uniform(-1, 1), PANEL_H - 16)], ss),
                                    fill=255, width=ss) for x in (64, 122, 180)], size)
    carve(canvas, seams, ss, 0.55)

    corner = PANEL_W - 14 if not mirrored else 14     # łata w rogu od strony planszy
    inward = -1 if not mirrored else 1
    patch = [(corner, 610), (corner, 737), (corner + inward * 92, 737)]
    add(poly(patch), colour, felt(rng, size))
    stitches(canvas, [patch[0], patch[2]], thread, 9, 6, 2.4, False, ss)

    border = [(15, 15), (PANEL_W - 15, 15), (PANEL_W - 15, PANEL_H - 17), (15, PANEL_H - 17)]
    stitches(canvas, border, thread, 9, 6, 2, True, ss)

    # Medalion na portret
    for r, tone, texture, strength in ((99, (92, 56, 30), grain, 0.4), (90, CREAM, felt(rng, size), 0.12)):
        add(poly(circle(120, 130, r)), tone, texture, strength)
    stitches(canvas, circle(120, 130, 80), colour, 8, 6, 2.4, True, ss)

    # Listwa, proporczyki z guzikami i lniany pas na serca
    add(lambda d: d.rounded_rectangle([v * ss for v in (10, 340, PANEL_W - 10, 370)], 5 * ss, fill=255),
        (142, 94, 54), wood(rng, True, size), 0.4)
    for x in (44, 196):
        flag = [(x - 22, 300), (x + 22, 300), (x + 22, 392), (x, 412), (x - 22, 392)]
        add(poly(flag), colour, felt(rng, size))
        stitches(canvas, [(x - 16, 310), (x - 16, 389), (x, 404), (x + 16, 389), (x + 16, 310)],
                 thread, 7, 5, 2, False, ss)
        add(poly(circle(x, 355, 11)), (150, 104, 60), felt(rng, size), 0.2, 2)
        draw = ImageDraw.Draw(canvas)
        for dx, dy in ((-3.5, -3.5), (3.5, -3.5), (-3.5, 3.5), (3.5, 3.5)):
            draw.ellipse([v * ss for v in (x + dx - 1.4, 355 + dy - 1.4, x + dx + 1.4, 355 + dy + 1.4)],
                         fill=(58, 34, 18, 255))
    weave = Image.blend(noise(rng, 3, 14, size), noise(rng, 14, 3, size), 0.5)
    add(lambda d: d.rounded_rectangle([v * ss for v in (7, 262, PANEL_W - 7, 318)], 6 * ss, fill=255),
        (204, 178, 134), weave, 0.55, 3)
    stitches(canvas, [(14, 269), (PANEL_W - 14, 269), (PANEL_W - 14, 311), (14, 311)], colour, 8, 6, 1.8, True, ss)

    # Filcowe szarfy na nazwę figury i status tury
    for y0, y1 in ((220, 256), (546, 584)):
        add(lambda d: d.rounded_rectangle([v * ss for v in (8, y0, PANEL_W - 8, y1)], 9 * ss, fill=255),
            colour, felt(rng, size), 0.2, 3)
        stitches(canvas, [(14, y0 + 5), (PANEL_W - 14, y0 + 5), (PANEL_W - 14, y1 - 5), (14, y1 - 5)],
                 thread, 7, 5, 1.6, True, ss)

    # Żeton skilla
    add(poly(circle(120, 466, 58)), (150, 100, 58), grain, 0.35)
    add(poly(circle(120, 466, 52)), CREAM, felt(rng, size), 0.12, 2)
    stitches(canvas, circle(120, 466, 46), colour, 8, 6, 2, True, ss)
    canvas.resize((PANEL_W, PANEL_H), Image.LANCZOS).save(path)


LABELS = {
    "name_1": "Widłowy", "name_2": "Górnik", "name_3": "Jeździec na Patyku", "name_4": "Alchemik",
    "name_5": "Berserker z Wałkiem", "name_6": "Król Piernik",
    "turn_0": "Tura Czerwonych", "turn_1": "Tura Niebieskich", "turn_wait": "Czeka na ruch", "turn_cpu": "CPU myśli",
    "again": "Zagraj ponownie", "mode_two": "Tryb: 2 graczy", "mode_cpu": "Tryb: 1 gracz vs CPU",
    "pick_two": "2 Graczy", "pick_cpu": "1 Gracz vs CPU", "play": "Graj!",
    "tab_1": "1. Cel gry", "tab_2": "2. Krasnale", "tab_3": "3. Skille i grzyby",
}


def draw_labels(out_dir):
    """Napisy 220x32 w podwójnej rozdzielczości; raylib nie ma w swoim foncie polskich liter."""
    for name, text in LABELS.items():
        ss, size = 2, (440, 64)
        canvas, mask = empty(size), Image.new("L", size, 0)
        font = ImageFont.truetype(str(FONT), 23 * ss)
        ImageDraw.Draw(mask).text((size[0] / 2, size[1] / 2 - ss), text, font=font, fill=255, anchor="mm")
        canvas.paste((40, 20, 8, 255), mask=ImageChops.offset(mask, 0, 3))
        canvas.paste((255, 243, 214, 255), mask=mask)
        canvas.save(out_dir / f"{name}.png")
    canvas = empty((160, 96))
    ImageDraw.Draw(canvas).text((80, 46), "Brak\nskilla", font=ImageFont.truetype(str(FONT), 34), fill=(120, 88, 60, 255),
                                anchor="mm", align="center", spacing=0)
    canvas.save(out_dir / "no_skill.png")
    for n in range(1, 4):
        canvas = empty((48, 48))
        ImageDraw.Draw(canvas).text((24, 22), str(n), font=ImageFont.truetype(str(FONT), 40),
                                    fill=(58, 30, 12, 255), anchor="mm")
        canvas.save(out_dir / f"digit_{n}.png")


def draw_button(path, tone=(156, 102, 58)):
    ss, rng, w, h = 3, random.Random(90), 260, 48
    size = (w * ss, h * ss)
    canvas = empty(size)
    layer(canvas, rounded(size, (3, 2, w - 3, h - 5), 12, ss), (92, 56, 30), wood(rng, True, size), 0.4, 3, ss)
    layer(canvas, rounded(size, (7, 6, w - 7, h - 9), 9, ss), tone, wood(rng, True, size), 0.4, 2, ss)
    canvas.resize((w * 2, h * 2), Image.LANCZOS).save(path)


def draw_horn(path):
    """Róg do Zbiórki!: zwężający się łuk z okuciami."""
    ss, rng = 4, random.Random(91)
    size = (256 * ss, 256 * ss)
    canvas = empty(size)
    outer, inner = [], []
    for i in range(61):
        t = i / 60
        angle = math.radians(-20 + 175 * t)
        x, y, half = 118 + 78 * math.cos(angle), 92 + 92 * math.sin(angle), 34 * (1 - t) ** 0.8 + 6
        outer.append((x + half * math.cos(angle), y + half * math.sin(angle)))
        inner.append((x - half * math.cos(angle), y - half * math.sin(angle)))
    body = outer + inner[::-1]
    layer(canvas, shape(lambda d: d.polygon(scaled(body, ss), fill=255), size), (206, 158, 98), felt(rng, size), 0.25, 9, ss)
    for a, b in ((0, 5), (24, 28), (54, 60)):
        band = outer[a:b + 1] + inner[a:b + 1][::-1]
        layer(canvas, shape(lambda d: d.polygon(scaled(band, ss), fill=255), size), (112, 66, 34), felt(rng, size), 0.25, 3, ss)
    mouth = shape(lambda d: d.ellipse([v * ss for v in (152, 34, 232, 72)], fill=255), size)
    layer(canvas, mouth, (112, 66, 34), felt(rng, size), 0.25, 3, ss)
    hole = shape(lambda d: d.ellipse([v * ss for v in (162, 40, 222, 66)], fill=255), size)
    layer(canvas, hole, (44, 24, 12), felt(rng, size), 0.2, 2, ss)
    canvas.resize((256, 256), Image.LANCZOS).save(path)


def draw_smoke(path):
    rng, size = random.Random(92), (128, 128)
    puff = Image.new("L", size, 0)
    draw = ImageDraw.Draw(puff)
    for _ in range(9):
        x, y, r = rng.uniform(44, 84), rng.uniform(44, 84), rng.uniform(16, 28)
        draw.ellipse((x - r, y - r, x + r, y + r), fill=rng.randrange(170, 250))
    canvas = empty(size, (255, 255, 255, 0))
    canvas.putalpha(puff.filter(ImageFilter.GaussianBlur(9)))
    canvas.save(path)


def draw_burst(path):
    """Złoty rozbłysk awansu: promienie na przemian długie i krótkie wokół jasnego środka."""
    size, middle = (256, 256), 128
    rays = Image.new("L", size, 0)
    draw = ImageDraw.Draw(rays)
    for i in range(16):
        angle, reach = 2 * math.pi * i / 16, 118 if i % 2 == 0 else 84
        tip = (middle + reach * math.sin(angle), middle - reach * math.cos(angle))
        side = (13 * math.cos(angle), 13 * math.sin(angle))
        draw.polygon([(middle + side[0], middle + side[1]), tip, (middle - side[0], middle - side[1])], fill=235)
    rays = rays.filter(ImageFilter.GaussianBlur(2.5))
    glow = Image.radial_gradient("L").resize(size).point([max(0, round(255 - v * 1.75)) for v in range(256)])
    canvas = empty(size, (255, 196, 62, 0))
    core = glow.point([max(0, v - 120) * 255 // 135 for v in range(256)])
    canvas.paste((255, 246, 200, 0), mask=core)
    canvas.putalpha(ImageChops.lighter(rays, glow))
    canvas.save(path)


# --------------------------------------------------------------- tablica zasad

INK, BROWN = (74, 42, 22), (120, 78, 44)


def draw_help(path):
    """Okrągła plakietka ze znakiem zapytania."""
    ss, rng = 6, random.Random(95)
    size = (56 * ss, 56 * ss)
    canvas = empty(size)
    for r, tone, texture in ((26, (92, 56, 30), wood(rng, True, size)), (22, (206, 60, 46), felt(rng, size))):
        layer(canvas, shape(lambda d: d.polygon(scaled(circle(28, 27, r), ss), fill=255), size), tone, texture, 0.25, 2, ss)
    stitches(canvas, circle(28, 27, 18), (255, 226, 176), 5, 4, 1.4, True, ss)
    ImageDraw.Draw(canvas).text((28 * ss, 26 * ss), "?", font=ImageFont.truetype(str(FONT), 34 * ss),
                                fill=(255, 243, 214, 255), anchor="mm")
    canvas.resize((168, 168), Image.LANCZOS).save(path)


def draw_tab(path, colour, seed):
    ss, rng, w, h = 3, random.Random(seed), 280, 56
    size = (w * ss, h * ss)
    canvas = empty(size)
    mask = shape(lambda d: d.rounded_rectangle([v * ss for v in (3, 3, w - 3, h + 20)], 14 * ss, fill=255), size)
    layer(canvas, mask, colour, felt(rng, size), 0.2, 3, ss)
    stitches(canvas, [(10, h), (10, 16), (16, 10), (w - 16, 10), (w - 10, 16), (w - 10, h)], (255, 226, 176),
             8, 6, 1.8, False, ss)
    canvas.resize((w * 2, h * 2), Image.LANCZOS).save(path)


def draw_rules_board(path):
    """Drewniana tablica z filcową kartką, szyldem i miejscem na przyciski."""
    ss, rng = 2, random.Random(96)
    size = (RULES_W * ss, RULES_H * ss)
    canvas = empty(size)
    layer(canvas, rounded(size, (6, 6, RULES_W - 6, RULES_H - 10), 26, ss), (88, 54, 30), wood(rng, True, size), 0.45, 6, ss)
    layer(canvas, rounded(size, (18, 18, RULES_W - 18, RULES_H - 22), 18, ss), (134, 88, 50), wood(rng, True, size), 0.42, 3, ss)
    seams = shape(lambda d: [d.line(scaled([(22, y), (RULES_W - 22, y + rng.uniform(-1, 1))], ss), fill=255, width=ss)
                             for y in (150, 300, 450, 596)], size)
    carve(canvas, seams, ss, 0.5)
    layer(canvas, rounded(size, (200, 22, RULES_W - 200, 74), 14, ss), RED, felt(rng, size), 0.2, 3, ss)
    stitches(canvas, [(208, 30), (RULES_W - 208, 30), (RULES_W - 208, 66), (208, 66)], (255, 214, 170), 9, 6, 1.8, True, ss)
    ImageDraw.Draw(canvas).text((RULES_W * ss / 2, 47 * ss), "Krasnalowe Szachy 2.0", anchor="mm",
                                font=ImageFont.truetype(str(FONT), 36 * ss), fill=(255, 243, 214, 255))
    x, y = (RULES_W - PAGE_W) // 2, 136
    layer(canvas, rounded(size, (x, y, x + PAGE_W, y + PAGE_H), 14, ss), CREAM, felt(rng, size), 0.1, 3, ss)
    stitches(canvas, [(x + 9, y + 9), (x + PAGE_W - 9, y + 9), (x + PAGE_W - 9, y + PAGE_H - 9), (x + 9, y + PAGE_H - 9)],
             RED, 10, 7, 2, True, ss)
    for cx, cy in ((30, 30), (RULES_W - 30, 30), (30, RULES_H - 34), (RULES_W - 30, RULES_H - 34)):
        layer(canvas, shape(lambda d: d.polygon(scaled(circle(cx, cy, 6), ss), fill=255), size), (196, 150, 70),
              felt(rng, size), 0.2, 2, ss)
    canvas.save(path)


class Page:
    """Kartka tablicy: tekst i obrazki w podwójnej rozdzielczości na przezroczystym tle."""
    SS = 2

    def __init__(self, assets):
        self.assets, self.canvas = assets, empty((PAGE_W * self.SS, PAGE_H * self.SS))
        self.draw = ImageDraw.Draw(self.canvas)

    def text(self, x, y, text, size=21, colour=INK, width=None, anchor="la", leading=1.22):
        """Zawija tekst do podanej szerokości i zwraca y pod ostatnią linią."""
        font, lines = ImageFont.truetype(str(FONT), size * self.SS), [""]
        text = re.sub(r"\b([aiouwzAIOUWZ]) ", r"\1~", text)  # "i", "w", "z" nie zostają na końcu linii
        for word in text.split(" "):
            line = (lines[-1] + " " + word.replace("~", " ")).strip()
            if width and lines[-1] and font.getlength(line) > width * self.SS:
                lines.append(word.replace("~", " "))
            else:
                lines[-1] = line
        for line in lines:
            self.draw.text((x * self.SS, y * self.SS), line, font=font, fill=colour + (255,), anchor=anchor)
            y += size * leading
        return y

    def icon(self, name, x, y, w, h, crop=1.0):
        image = Image.open(self.assets / f"{name}.png").convert("RGBA")
        image = image.crop((0, 0, image.width, round(image.height * crop)))
        scale = min(w * self.SS / image.width, h * self.SS / image.height)
        image = image.resize((round(image.width * scale), round(image.height * scale)), Image.LANCZOS)
        self.canvas.alpha_composite(image, (round(x * self.SS + (w * self.SS - image.width) / 2),
                                            round(y * self.SS + (h * self.SS - image.height) / 2)))

    def tile(self, name, x, y, size=54):
        """Runa na kawałku ciemnego drewna, żeby było widać jej blask."""
        box = [v * self.SS for v in (x, y, x + size, y + size)]
        self.draw.rounded_rectangle(box, 8 * self.SS, fill=(86, 58, 36, 255))
        self.icon(name, x, y, size, size)

    def save(self, name):
        self.canvas.save(self.assets / f"{name}.png")


def draw_page_goal(out_dir):
    page = Page(out_dir)
    page.icon("gnome_1_6", 34, 26, 130, 196)
    page.icon("heart_blue", 26, 224, 66, 60)
    page.icon("heart_blue", 104, 224, 66, 60)
    page.text(206, 26, "Zbij Króla Piernika przeciwnika", 32, RED)
    y = page.text(206, 74, "Król ma 2 serca. Pierwsze trafienie zabiera jedno i odrzuca napastnika o 1 pole. "
                           "Drugie kończy partię.", 22, INK, 630)
    y = page.text(206, y + 8, "Nie ma szacha ani mata. Nikt nie ostrzeże, że król jest w niebezpieczeństwie!",
                  22, INK, 630)
    page.text(206, y + 8, "Pozostałe krasnale mają po jednym sercu.", 22, INK, 630)
    page.text(34, 304, "Sterowanie", 25, RED)
    for x, rune, label in ((34, "rune_step_0", "ruch"), (170, "rune_capture", "bicie"), (312, "rune_skill", "umiejętność")):
        page.tile(rune, x, 344)
        page.text(x + 64, 359, label, 20)
    page.text(34, 408, "Lewy przycisk zaznacza krasnala i wykonuje ruch.", 18, BROWN)
    page.text(498, 304, "Kamera", 25, RED)
    page.text(498, 342, "Przeciągnij z wciśniętym środkowym lub prawym przyciskiem, żeby obrócić stół. Kółko przybliża. "
                        "Klik środkowym wraca do widoku początkowego.", 19, INK, 336)
    page.save("page_1")


CLASSES = (
    ("Widłowy", "1 pole w przód, bije na skos. Z linii startowej szarża o 2 pola, która odpycha figurę za celem."),
    ("Górnik", "Jak wieża. W każdym kierunku może przeskoczyć jedną przeszkodę."),
    ("Jeździec na Patyku", "Jak skoczek. Po skoku na puste pole zamraża sąsiednich wrogich Widłowych na turę."),
    ("Alchemik", "Jak goniec, a do tego rzuca ogniem."),
    ("Berserker z Wałkiem", "Jak hetman, do 4 pól. Po zbiciu ma darmowy krok na wolne pole obok."),
    ("Król Piernik", "1 pole w dowolną stronę, 2 serca."),
)


def draw_page_classes(out_dir):
    page = Page(out_dir)
    for i, (name, text) in enumerate(CLASSES):
        x, y = 24 + (i % 2) * 416, 20 + (i // 2) * 116
        page.icon(f"gnome_{i % 2}_{i + 1}", x, y, 72, 108, 0.62)
        page.text(x + 84, y + 4, name, 24, RED)
        page.text(x + 84, y + 35, text, 18, INK, 320, leading=1.18)
    page.draw.rounded_rectangle([v * page.SS for v in (24, 372, PAGE_W - 24, 434)], 12 * page.SS, fill=(244, 198, 92, 255))
    page.icon("gnome_0_1", 40, 374, 44, 58, 0.62)
    page.icon("gnome_0_5", 92, 374, 44, 58, 0.62)
    page.text(152, 379, "Awans: Widłowy, który dojdzie do ostatniego rzędu, od razu staje się Berserkerem z Wałkiem.",
              20, INK, 660, leading=1.2)
    page.save("page_2")


SKILLS = (
    ("barricade", "Górnik: barykada", "Stawia płot na pustym polu obok. Płot stoi, dopóki ktoś go nie zaatakuje. Potem 3 tury przerwy."),
    ("fire", "Alchemik: ognista butelka", "Rzut do 3 pól. Trafiony traci serce, a ogień przez 2 tury blokuje pole wrogom. "
                                          "Potem 3 tury przerwy."),
    ("horn", "Król: Zbiórka!", "Raz na partię. Krasnale stojące obok króla idą o 1 pole do przodu, jeśli mają miejsce."),
    ("mushroom", "Magiczny grzyb", "Wejście na grzyb od razu odnawia skill figury. Nowy grzyb wyrasta na losowym pustym polu."),
)


def draw_page_skills(out_dir):
    page = Page(out_dir)
    page.text(PAGE_W / 2, 20, "Skill: zaznacz krasnala i kliknij cel prawym przyciskiem. Zużywa turę.", 22, RED, anchor="ma")
    for i, (icon, name, text) in enumerate(SKILLS):
        y = 62 + i * 92
        page.icon(icon, 30, y, 84, 84)
        page.text(136, y + 4, name, 24, RED)
        page.text(136, y + 35, text, 19, INK, 694, leading=1.16)
    page.save("page_3")


def draw_all(out_dir):
    if not FONT.is_file():
        sys.exit(f"BŁĄD: brak fontu {FONT} (pakiet fonts-lobstertwo)")
    draw_table(out_dir / "table.png")
    draw_beam(out_dir / "beam.png")
    draw_soft(out_dir / "glow.png", 2.2)
    draw_flame(out_dir / "flame.png")
    draw_lights(out_dir)
    draw_runes(out_dir)
    draw_pip(out_dir / "pip.png")
    draw_star(out_dir / "star.png")
    draw_labels(out_dir)
    draw_button(out_dir / "button.png")
    draw_button(out_dir / "button_on.png", (206, 146, 44))
    draw_horn(out_dir / "horn.png")
    draw_smoke(out_dir / "smoke.png")
    draw_burst(out_dir / "burst.png")
    Image.new("RGB", (4, 4), (255, 255, 255)).save(out_dir / "white.png")
    draw_banner(out_dir / "win_red.png", RED, "Czerwoni wygrali!", 80)
    draw_banner(out_dir / "win_blue.png", BLUE, "Niebiescy wygrali!", 81)
    draw_panel(out_dir / "panel_red.png", RED, 60, False)
    draw_panel(out_dir / "panel_blue.png", BLUE, 61, True)
    draw_help(out_dir / "help.png")
    draw_tab(out_dir / "tab_off.png", (120, 86, 60), 97)
    draw_tab(out_dir / "tab_on.png", RED, 98)
    draw_rules_board(out_dir / "rules_board.png")
    draw_page_goal(out_dir)
    draw_page_classes(out_dir)
    draw_page_skills(out_dir)
    print("  table, beam, glow, flame, star, wave, select, turn, fire_ring, rune_step_0..3, rune_capture, rune_skill,\n"
          "  panel_red, panel_blue, pip, win_red, win_blue, button, button_on, horn, smoke, burst, white,\n"
          "  name_1..6, turn_*, again, mode_*, pick_*, play, tab_*, digit_1..3, help, rules_board, page_1..3")
