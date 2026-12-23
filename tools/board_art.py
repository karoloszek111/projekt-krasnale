"""Plansza z brzozy i mchu, stół i drewniane panele dla okna 1280x800.

Rozmiary muszą zgadzać się ze stałymi na początku src/shim.c.
"""
import math
import random
import sys
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

from materials import felt, layer, noise, scaled, shade, shape, smooth, stitches, wood

WINDOW = (1280, 800)
CELL_W, CELL_H, CELL_EDGE = 88, 76, 16
BOARD_X, BOARD_Y = (WINDOW[0] - 8 * CELL_W) // 2, 118
PANEL_W, PANEL_H = 240, 752

BIRCH = (232, 208, 165)
STONES = ((112, 118, 104), (124, 128, 112), (100, 108, 98), (118, 118, 102))
MOSS = (106, 128, 48)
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


# ----------------------------------------------------------------------- pola

TILE_SS = 4
TILE = (CELL_W * TILE_SS, (CELL_H + CELL_EDGE) * TILE_SS)


def tile_body(colour, texture):
    """Płytka z wierzchem CELL_W x CELL_H i widocznym bokiem na dole."""
    canvas = empty(TILE)
    side = rounded(TILE, (0.5, 8, CELL_W - 0.5, CELL_H + CELL_EDGE - 1), 6, TILE_SS)
    layer(canvas, side, colour, texture, 0.3, 4, TILE_SS)
    return canvas, rounded(TILE, (0.5, 0.5, CELL_W - 0.5, CELL_H - 0.5), 6, TILE_SS)


def tile_save(canvas, path):
    canvas.resize((TILE[0] // 2, TILE[1] // 2), Image.LANCZOS).save(path)


def moss_cover(rng, top, amount):
    """Kępki mchu: gęste przy brzegach pola, rzadkie na środku."""
    edge = Image.radial_gradient("L").resize((TILE[0], CELL_H * TILE_SS))
    edge = edge.crop((0, 0) + TILE)
    clumps = Image.blend(noise(rng, 70, 70, TILE), noise(rng, 14, 14, TILE), 0.3)
    field = Image.blend(clumps, edge, 0.5).filter(ImageFilter.GaussianBlur(3))
    cut = 255 - amount
    mask = field.point([max(0, min(255, (v - cut) * 24)) for v in range(256)])
    return ImageChops.multiply(mask, top)


def draw_birch(path, seed):
    rng = random.Random(seed)
    canvas, top = tile_body((168, 128, 82), wood(rng, True, TILE))
    grain = Image.blend(wood(rng, True, TILE), noise(rng, 120, 40, TILE), 0.3)
    layer(canvas, top, BIRCH, grain, 0.16, 2, TILE_SS)

    # Krótkie ciemne kreski, po których poznaje się brzozę
    marks = Image.new("L", TILE, 0)
    draw = ImageDraw.Draw(marks)
    for _ in range(9):
        x, y = rng.uniform(8, CELL_W - 18), rng.uniform(8, CELL_H - 8)
        length = rng.uniform(3, 11)
        draw.line(scaled([(x, y), (x + length, y + rng.uniform(-0.5, 0.5))], TILE_SS),
                  fill=rng.randrange(90, 200), width=rng.choice((3, 4, 6)))
    tint(canvas, marks.filter(ImageFilter.GaussianBlur(1.2)), (92, 64, 42), 0.6)

    lines = Image.new("L", TILE, 0)
    draw = ImageDraw.Draw(lines)
    cx, cy = CELL_W / 2, CELL_H / 2
    if seed % 2:                                      # rzeźbiony węzeł
        def ring(x, y, rx, ry, width=1.1):
            draw.ellipse([v * TILE_SS for v in (x - rx, y - ry, x + rx, y + ry)],
                         outline=255, width=round(width * TILE_SS))
        ring(cx, cy, 32, 27)
        ring(cx, cy, 28, 23.5)
        for dx, dy in ((-9, 0), (9, 0), (0, -7.5), (0, 7.5)):
            ring(cx + dx, cy + dy, 17, 14)
            ring(cx + dx, cy + dy, 13.5, 11)
    else:                                             # słoje wokół sęka
        kx, ky = cx + rng.uniform(-18, 18), cy + rng.uniform(-12, 12)
        for k in range(1, 6):
            draw.ellipse([v * TILE_SS for v in (kx - 5 * k - 3, ky - 2.1 * k, kx + 5 * k + 3, ky + 2.1 * k)],
                         outline=150, width=2)
        draw.ellipse([v * TILE_SS for v in (kx - 3, ky - 1.6, kx + 3, ky + 1.6)], fill=230)
    carve(canvas, ImageChops.multiply(lines, top), TILE_SS, 0.42)
    tile_save(canvas, path)


def draw_moss(path, seed):
    rng = random.Random(seed)
    canvas, top = tile_body((62, 74, 50), felt(rng, TILE))
    layer(canvas, top, (58, 72, 38), felt(rng, TILE), 0.4, 2, TILE_SS)

    # Kamienie w nierównej siatce 2 rzędów
    split = [rng.uniform(26, 36), rng.uniform(52, 62)], [rng.uniform(34, 54)]
    middle = rng.uniform(33, 43)
    if rng.random() < 0.5:
        split = split[1], split[0]
    for cuts, y0, y1 in ((split[0], 2, middle), (split[1], middle, CELL_H - 2)):
        xs = [2, *cuts, CELL_W - 2]
        for x0, x1 in zip(xs, xs[1:]):
            def wobble():
                return rng.uniform(1.2, 4.5)
            pts = [(x0 + wobble(), y0 + wobble()), ((x0 + x1) / 2, y0 + wobble() / 2),
                   (x1 - wobble(), y0 + wobble()), (x1 - wobble() / 2, (y0 + y1) / 2),
                   (x1 - wobble(), y1 - wobble()), ((x0 + x1) / 2, y1 - wobble() / 2),
                   (x0 + wobble(), y1 - wobble()), (x0 + wobble() / 2, (y0 + y1) / 2)]
            stone = shape(lambda d: d.polygon(scaled(smooth(pts), TILE_SS), fill=255), TILE)
            layer(canvas, ImageChops.multiply(stone, top), rng.choice(STONES),
                  Image.blend(felt(rng, TILE), noise(rng, 60, 60, TILE), 0.4), 0.3, 3, TILE_SS)

    speckle = Image.blend(noise(rng, 5, 5, TILE), noise(rng, 11, 11, TILE), 0.5)
    layer(canvas, moss_cover(rng, top, 112), MOSS, speckle, 0.75, 2, TILE_SS)
    layer(canvas, moss_cover(rng, top, 92), (140, 158, 62), speckle, 0.7, 2, TILE_SS)
    tile_save(canvas, path)


# --------------------------------------------------------------- tło i światła

def draw_background(path):
    ss, rng = 2, random.Random(11)
    size = (WINDOW[0] * ss, WINDOW[1] * ss)
    canvas = empty(size, (60, 36, 20, 255))
    y = 0
    while y < WINDOW[1]:                              # deski stołu
        height = rng.randrange(88, 122)
        plank = shape(lambda d: d.rectangle((0, y * ss, size[0], (y + height - 2) * ss), fill=255), size)
        base = rng.choice(((138, 92, 54), (128, 84, 48), (146, 99, 59)))
        layer(canvas, plank, base, wood(rng, True, size), 0.34, 2, ss)
        y += height

    # Cień planszy i przyciemnione brzegi stołu
    box = (BOARD_X - 6, BOARD_Y + 4, BOARD_X + 8 * CELL_W + 6, BOARD_Y + 8 * CELL_H + CELL_EDGE + 16)
    shadow = rounded(size, box, 12, ss).filter(ImageFilter.GaussianBlur(11 * ss))
    tint(canvas, shadow, (20, 10, 4), 0.75)
    vignette = Image.radial_gradient("L").resize(size)
    tint(canvas, vignette.point([max(0, v - 70) for v in range(256)]), (18, 9, 4), 0.95)
    canvas.convert("RGB").resize(WINDOW, Image.LANCZOS).save(path)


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
    select = glow_ring((CELL_W, CELL_H), (9, 13, CELL_W - 9, CELL_H - 5), (90, 226, 255), 4, 4)
    edge = rounded(select.size, (2, 2, CELL_W - 2, CELL_H - 2), 6, 2)
    inner = rounded(select.size, (4.5, 4.5, CELL_W - 4.5, CELL_H - 4.5), 4, 2)
    select.paste((120, 232, 255, 255), mask=ImageChops.subtract(edge, inner))
    select.save(out_dir / "select.png")
    glow_ring((PANEL_W, PANEL_W), (27, 27, PANEL_W - 27, PANEL_W - 27), (255, 200, 84), 6, 8).save(out_dir / "turn.png")

    size = (128, 48)
    soft = shape(lambda d: d.ellipse((16, 8, 112, 40), fill=170), size).filter(ImageFilter.GaussianBlur(6))
    shadow = empty(size, (12, 8, 4, 0))
    shadow.putalpha(soft)
    shadow.save(out_dir / "shadow.png")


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
    size = (CELL_W * ss, CELL_H * ss)
    for name, strokes in RUNES.items():
        frame_colour = GOLD if name == "capture" else CYAN
        rune_colour = CYAN if name.startswith("step") else GOLD

        # Narożniki ramki i elipsa, jak podświetlenia na makiecie
        def frame(d):
            for x, sx in ((6, 1), (CELL_W - 6, -1)):
                for y, sy in ((6, 1), (CELL_H - 6, -1)):
                    d.line(scaled([(x + 15 * sx, y), (x, y), (x, y + 13 * sy)], ss), fill=255, width=9, joint="curve")
            d.ellipse([v * ss for v in (14, 12, CELL_W - 14, CELL_H - 12)], outline=255, width=8)

        def rune(d):
            for line in strokes:
                pts = scaled([(CELL_W / 2 + x * 13, CELL_H / 2 + y * 15) for x, y in line], ss)
                d.line(pts, fill=255, width=14, joint="curve")
                for x, y in pts:
                    d.ellipse((x - 7, y - 7, x + 7, y + 7), fill=255)

        # Ciemny podkład, żeby złoto było czytelne także na jasnej brzozie
        both = ImageChops.lighter(shape(frame, size), shape(rune, size)).filter(ImageFilter.GaussianBlur(9))
        canvas = empty(size, (58, 30, 8, 0))
        canvas.putalpha(both.point([min(190, v * 2) for v in range(256)]))
        canvas.alpha_composite(glowing(size, shape(frame, size), frame_colour, 12))
        canvas.alpha_composite(glowing(size, shape(rune, size), rune_colour, 14))
        canvas.resize((CELL_W * 2, CELL_H * 2), Image.LANCZOS).save(out_dir / f"rune_{name}.png")


def star(cx, cy, r):
    return [(cx + (r if i % 2 == 0 else r * 0.45) * math.sin(math.pi * i / 5),
             cy - (r if i % 2 == 0 else r * 0.45) * math.cos(math.pi * i / 5)) for i in range(10)]


def draw_stun(path):
    """Filcowe gwiazdki krążące nad głową ogłuszonego krasnala."""
    ss, rng = 4, random.Random(70)
    size = (120 * ss, 60 * ss)
    canvas = empty(size)
    ring = shape(lambda d: d.ellipse([v * ss for v in (14, 14, 106, 46)], outline=255, width=2 * ss), size)
    canvas.alpha_composite(glowing(size, ring, GOLD, 8))
    for x, y, r in ((24, 24, 13), (96, 24, 13), (60, 44, 15)):
        mask = shape(lambda d: d.polygon(scaled(star(x, y, r), ss), fill=255), size)
        layer(canvas, mask, (244, 190, 60), felt(rng, size), 0.2, 2, ss)
    canvas.resize((120, 60), Image.LANCZOS).save(path)


def draw_frost(path):
    """Kryształy lodu wokół stóp ogłuszonego krasnala."""
    ss, rng = 4, random.Random(72)
    size = (152 * ss, 76 * ss)
    canvas = empty(size)
    pool = shape(lambda d: d.ellipse([v * ss for v in (12, 38, 140, 74)], fill=150), size)
    sheet = empty(size, (170, 226, 255, 0))
    sheet.putalpha(pool.filter(ImageFilter.GaussianBlur(5 * ss)))
    canvas.alpha_composite(sheet)
    for x, base, height, lean in ((22, 58, 30, -9), (130, 58, 32, 9), (40, 66, 26, -5), (112, 66, 25, 6),
                                  (58, 71, 19, -3), (94, 71, 20, 3), (76, 73, 15, 0)):
        width = height * 0.3
        tip = (x + lean, base - height)
        left, right = (x - width, base - 5), (x + width, base - 5)
        crystal = empty(size)
        mask = shape(lambda d: d.polygon(scaled([tip, right, (x, base + 2), left], ss), fill=255), size)
        layer(crystal, mask, (150, 212, 246), felt(rng, size), 0.08, 1, ss)
        ImageDraw.Draw(crystal).polygon(scaled([tip, (x, base + 2), left], ss), fill=(226, 246, 255, 255))
        crystal.putalpha(crystal.getchannel("A").point([v * 9 // 10 for v in range(256)]))
        canvas.alpha_composite(crystal)
    canvas.resize((152, 76), Image.LANCZOS).save(path)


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


def draw_button(path):
    ss, rng, w, h = 3, random.Random(90), 260, 48
    size = (w * ss, h * ss)
    canvas = empty(size)
    layer(canvas, rounded(size, (3, 2, w - 3, h - 5), 12, ss), (92, 56, 30), wood(rng, True, size), 0.4, 3, ss)
    layer(canvas, rounded(size, (7, 6, w - 7, h - 9), 9, ss), (156, 102, 58), wood(rng, True, size), 0.4, 2, ss)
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
    canvas = empty(size, (128, 122, 118, 0))
    canvas.putalpha(puff.filter(ImageFilter.GaussianBlur(9)))
    canvas.save(path)


def draw_all(out_dir):
    if not FONT.is_file():
        sys.exit(f"BŁĄD: brak fontu {FONT} (pakiet fonts-lobstertwo)")
    for i in range(4):
        draw_birch(out_dir / f"birch_{i}.png", 20 + i)
        draw_moss(out_dir / f"moss_{i}.png", 40 + i)
    draw_background(out_dir / "background.png")
    draw_lights(out_dir)
    draw_runes(out_dir)
    draw_stun(out_dir / "stun.png")
    draw_frost(out_dir / "frost.png")
    draw_pip(out_dir / "pip.png")
    # Biały pierścień; shim barwi go na kolor gracza, który rozpalił ogień
    glow_ring((CELL_W, CELL_H), (9, 13, CELL_W - 9, CELL_H - 5), (255, 255, 255), 5, 5).save(out_dir / "fire_ring.png")
    draw_labels(out_dir)
    draw_button(out_dir / "button.png")
    draw_horn(out_dir / "horn.png")
    draw_smoke(out_dir / "smoke.png")
    Image.new("RGB", (4, 4), (255, 255, 255)).save(out_dir / "white.png")
    draw_banner(out_dir / "win_red.png", RED, "Czerwoni wygrali!", 80)
    draw_banner(out_dir / "win_blue.png", BLUE, "Niebiescy wygrali!", 81)
    draw_panel(out_dir / "panel_red.png", RED, 60, False)
    draw_panel(out_dir / "panel_blue.png", BLUE, 61, True)
    print("  birch_0..3, moss_0..3, background, select, turn, shadow, panel_red, panel_blue,\n"
          "  rune_step_0..3, rune_capture, rune_skill, stun, frost, pip, fire_ring, win_red, win_blue,\n"
          "  name_1..6, turn_*, again, mode_*, digit_1..3, button, horn, smoke, white")
