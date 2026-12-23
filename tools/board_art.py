"""Plansza z brzozy i mchu, stół i drewniane panele dla okna 1280x800.

Rozmiary muszą zgadzać się ze stałymi na początku src/shim.c.
"""
import math
import random

from PIL import Image, ImageChops, ImageDraw, ImageFilter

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


# --------------------------------------------------------------------- panele

def circle(cx, cy, r, count=120):
    return [(cx + r * math.cos(2 * math.pi * i / count), cy + r * math.sin(2 * math.pi * i / count))
            for i in range(count)]


def draw_panel(path, colour, icons, seed, mirrored):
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
    add(lambda d: d.rounded_rectangle([v * ss for v in (10, 326, PANEL_W - 10, 356)], 5 * ss, fill=255),
        (142, 94, 54), wood(rng, True, size), 0.4)
    for x in (70, 170):
        flag = [(x - 24, 286), (x + 24, 286), (x + 24, 376), (x, 398), (x - 24, 376)]
        add(poly(flag), colour, felt(rng, size))
        stitches(canvas, [(x - 18, 296), (x - 18, 373), (x, 390), (x + 18, 373), (x + 18, 296)],
                 thread, 7, 5, 2, False, ss)
        add(poly(circle(x, 341, 11)), (150, 104, 60), felt(rng, size), 0.2, 2)
        draw = ImageDraw.Draw(canvas)
        for dx, dy in ((-3.5, -3.5), (3.5, -3.5), (-3.5, 3.5), (3.5, 3.5)):
            draw.ellipse([v * ss for v in (x + dx - 1.4, 341 + dy - 1.4, x + dx + 1.4, 341 + dy + 1.4)],
                         fill=(58, 34, 18, 255))
    weave = Image.blend(noise(rng, 3, 14, size), noise(rng, 14, 3, size), 0.5)
    add(lambda d: d.rounded_rectangle([v * ss for v in (7, 238, PANEL_W - 7, 300)], 6 * ss, fill=255),
        (204, 178, 134), weave, 0.55, 3)
    stitches(canvas, [(14, 245), (PANEL_W - 14, 245), (PANEL_W - 14, 293), (14, 293)], colour, 8, 6, 1.8, True, ss)

    # Filcowe żetony z ikonami
    for (x, y), icon in zip(((68, 460), (172, 460), (120, 566)), icons):
        add(poly(circle(x, y, 46)), (150, 100, 58), grain, 0.35)
        add(poly(circle(x, y, 41)), CREAM, felt(rng, size), 0.12, 2)
        stitches(canvas, circle(x, y, 36), colour, 7, 5, 1.8, True, ss)
        picture = icon.resize((56 * ss, 56 * ss), Image.LANCZOS)
        canvas.alpha_composite(picture, ((x - 28) * ss, (y - 28) * ss))
    canvas.resize((PANEL_W, PANEL_H), Image.LANCZOS).save(path)


def draw_all(out_dir):
    """Wymaga gotowych fire.png, barricade.png i mushroom.png w out_dir."""
    icons = [Image.open(out_dir / f"{n}.png").convert("RGBA") for n in ("fire", "barricade", "mushroom")]
    for i in range(4):
        draw_birch(out_dir / f"birch_{i}.png", 20 + i)
        draw_moss(out_dir / f"moss_{i}.png", 40 + i)
    draw_background(out_dir / "background.png")
    draw_lights(out_dir)
    draw_panel(out_dir / "panel_red.png", RED, icons, 60, False)
    draw_panel(out_dir / "panel_blue.png", BLUE, icons, 61, True)
    print("  birch_0..3, moss_0..3, background, select, turn, shadow, panel_red, panel_blue")
