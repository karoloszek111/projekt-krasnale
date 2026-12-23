"""Modele 3D do Krasnalowych Szachów 2.0 (assets/models/*.glb).

    blender --background --python tools/generate_3d_models.py
    blender --background --python tools/generate_3d_models.py -- --only gnome_0_6 --texture 512

Skala: pole planszy ma bok 1, krasnal 1.8 wysokości. Punkt (0,0,0) to spód butów, a dla pól
środek wierzchu, więc figurę i pole rysuje się w tej samej pozycji. W Blenderze przód to -Y,
w pliku .glb i w raylibie to +Z (oś Y w górę).

Pod raylib:
- jeden model = jedna siatka i jeden atlas PNG (domyślny raylib nie czyta JPG); szkło flaszek
  to druga, przezroczysta siatka, rysowana na końcu;
- raylib czyta roughness tylko z tekstury, dlatego jest w atlasie, a nie jako sama liczba;
- cieniowanie AO siedzi w kolorach wierzchołków, więc bryła jest czytelna też bez świateł;
- raylib nie rysuje tylnych ścian, więc każda część jest zamkniętą bryłą.
"""
import argparse
import math
import os
import random
import sys
import zlib

import bpy
import numpy as np
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GRID = 8                    # atlas ma GRID x GRID kratek
HEIGHT = 1.8
TRIS = (1500, 3000)
TAU = math.tau
TEAMS = {0: (168, 28, 36), 1: (36, 78, 164)}
V = Vector


# --- tekstury ----------------------------------------------------------------
# Generator dostaje (rng, w, h, kolor drużyny) i zwraca (kolor sRGB 0..1, roughness, metal, emisja).
# Wiersz 0 to v = 0. Szum zapętla się w obu osiach, dlatego nie widać szwu z tyłu brył.

def noise(rng, w, h, nx, ny):
    """Gładki szum 0..1 o nx na ny komórkach."""
    nx, ny = max(1, min(nx, w)), max(1, min(ny, h))
    g = rng.random((ny, nx))
    x, y = np.arange(w) * nx / w, np.arange(h) * ny / h
    x0, y0 = x.astype(int), y.astype(int)
    fx, fy = x - x0, y - y0
    fx, fy = fx * fx * (3 - 2 * fx), (fy * fy * (3 - 2 * fy))[:, None]
    x1, y1 = (x0 + 1) % nx, (y0 + 1) % ny
    top = g[y0][:, x0] * (1 - fx) + g[y0][:, x1] * fx
    bot = g[y1][:, x0] * (1 - fx) + g[y1][:, x1] * fx
    return top * (1 - fy) + bot * fy


def paint(colour, value):
    return np.clip(np.array(colour)[None, None] / 255 * value[..., None], 0, 1)


def mix(a, b, mask):
    return a * (1 - mask[..., None]) + b * mask[..., None]


def uv_grid(w, h):
    return np.meshgrid((np.arange(w) + .5) / w, (np.arange(h) + .5) / h)


def fuzz(rng, w, h, sx, sy, angle=0.0):
    """Szum rozmyty filtrem Gaussa (sx na sy pikseli, obrócony), średnia 0 i odchylenie 1."""
    fx, fy = np.meshgrid(np.fft.rfftfreq(w), np.fft.fftfreq(h))
    c, s = math.cos(angle), math.sin(angle)
    blur = np.exp(-2 * math.pi ** 2 * (((fx * c + fy * s) * sx) ** 2 + ((fy * c - fx * s) * sy) ** 2))
    out = np.fft.irfft2(np.fft.rfft2(rng.standard_normal((h, w))) * blur, s=(h, w))
    out -= out.mean()
    return out / out.std()


def felt_value(rng, w, h, strength=1.0):
    """Filc: miękkie plamy i krótkie włókna w losowych kierunkach."""
    n = .055 * fuzz(rng, w, h, w / 28, w / 28) + .035 * fuzz(rng, w, h, 2.2, 2.2)
    fibres = np.max([fuzz(rng, w, h, 5, .7, math.pi * i / 6 + .2) for i in range(6)], axis=0)
    return 1 + strength * (n + .085 * (fibres - fibres.mean()))


def felt(colour, strength=1.0):
    def make(rng, w, h, team):
        n = felt_value(rng, w, h, strength)
        return paint(colour or team, n), .90 + (n - 1) * .25, 0, None
    return make


def tex_hat(rng, w, h, team):
    n = felt_value(rng, w, h)
    rgb = paint(team, n)
    u, v = uv_grid(w, h)
    stitch = (abs(v - .055) < .006) & ((u * 34) % 1 < .58)
    seam = np.exp(-((u - .5) / .004) ** 2) * .45                 # szew z przodu czapki
    rgb = rgb * (1 - seam)[..., None]
    rgb = mix(rgb, paint((240, 215, 180), n), stitch.astype(float))
    return rgb, .92 + (n - 1) * .2, 0, None


def tex_stripes(rng, w, h, team):
    n = felt_value(rng, w, h, .7)
    _, v = uv_grid(w, h)
    band = np.clip((np.sin(v * TAU * 9) * 6 + 1) / 2, 0, 1)
    return mix(paint(team, n * 1.05), paint((240, 234, 224), n), band), np.full((h, w), .9), 0, None


def tex_fur(rng, w, h, team):
    n = .6 * noise(rng, w, h, w // 4, 3) + .4 * noise(rng, w, h, w // 10, 2)
    return paint((255, 252, 247), .90 + .20 * n), .88 + .1 * n, 0, None


def wood(colour, contrast=.5, rough=.68):
    """Słoje biegną wzdłuż v."""
    def make(rng, w, h, team):
        n = (.5 * noise(rng, w, h, w // 6, 2) + .3 * noise(rng, w, h, w // 2, 4)
             + .2 * noise(rng, w, h, w // 20 + 1, 2))
        return paint(colour, 1 + (n - .5) * contrast * 2), rough + (n - .5) * .25, 0, None
    return make


def tex_birch(rng, w, h, team):
    rgb, rough, _, _ = wood((226, 196, 148), .28, .62)(rng, w, h, team)
    u, v = uv_grid(w, h)
    for _ in range(3):                                          # sęki
        cu, cv = rng.random(), .15 + .7 * rng.random()
        d = np.hypot((u - cu) * 26, (v - cv) * 9)
        rgb = mix(rgb, paint((150, 104, 62), np.ones((h, w))), np.exp(-d * d) * .7)
    return rgb, rough, 0, None


def tex_burlap(rng, w, h, team):
    u, v = uv_grid(w, h)
    weave = .5 + .25 * np.sin(u * TAU * w / 7) + .25 * np.sin(v * TAU * h / 7)
    n = noise(rng, w, h, w // 3, 24) * .5 + noise(rng, w, h, 24, h // 3) * .5
    return paint((198, 162, 104), .68 + .28 * weave + .34 * n), .95 - .08 * weave, 0, None


def soft(colour, rough, metal=0, amount=.25, emit=0):
    """Gładka powierzchnia z lekkimi przebarwieniami; emit = siła własnego światła."""
    def make(rng, w, h, team):
        n = 1 + (.6 * noise(rng, w, h, 5, 5) + .4 * noise(rng, w, h, w // 4, h // 4) - .5) * amount
        rgb = paint(colour, n)
        return rgb, rough + (n - 1) * .5, metal, rgb * emit if emit else None
    return make


def gradient(stops, rough, noisy=.15, emit=0):
    """Kolor zależny od v, np. płomień albo róg."""
    def make(rng, w, h, team):
        _, v = uv_grid(w, h)
        at = [s[0] for s in stops]
        rgb = np.stack([np.interp(v, at, [s[1][k] / 255 for s in stops]) for k in range(3)], -1)
        n = 1 + (noise(rng, w, h, 5, h // 4) - .5) * noisy
        rgb = np.clip(rgb * n[..., None], 0, 1)
        return rgb, np.full((h, w), rough), 0, rgb * emit if emit else None
    return make


def tex_bark(rng, w, h, team):
    n = noise(rng, w, h, w // 5, 6)
    lines = (noise(rng, w, h, 6, h // 4) > .74).astype(float) * .8
    return mix(paint((226, 218, 202), .85 + .25 * n), paint((70, 56, 46), n + .5), lines), .8 + .1 * n, 0, None


def tex_stone(rng, w, h, team):
    n = .5 * noise(rng, w, h, 6, 6) + .3 * noise(rng, w, h, 20, 20) + .2 * noise(rng, w, h, w // 2, h // 2)
    rgb = mix(paint((108, 116, 116), .62 + .76 * n), paint((104, 122, 72), .6 + .8 * n),
              np.clip(noise(rng, w, h, 4, 4) * 3 - 2, 0, .7))
    return rgb, .75 + .2 * n, 0, None


def tex_moss(rng, w, h, team):
    n = .45 * noise(rng, w, h, w // 3, h // 3) + .35 * noise(rng, w, h, w // 9, h // 9) + .2 * noise(rng, w, h, 5, 5)
    return mix(paint((62, 88, 28), .5 + n), paint((150, 176, 62), .6 + .7 * n),
               np.clip(n * 3 - 1, 0, 1)), .93 + .06 * n, 0, None


# nazwa: (szerokość i wysokość w kratkach atlasu, generator)
MATERIALS = {
    "hat": (4, 4, tex_hat),
    "body": (4, 2, felt((128, 130, 134), 1.15)),
    "team": (2, 2, felt(None)),
    "cape": (3, 3, felt(None)),
    "stripes": (1, 2, tex_stripes),
    "fur": (2, 2, tex_fur),
    "nose": (1, 1, wood((236, 186, 142), .16, .6)),
    "burlap": (4, 2, tex_burlap),
    "straw": (1, 1, wood((222, 184, 98), .35, .9)),
    "wood": (1, 2, wood((142, 98, 60), .45)),
    "wood_light": (2, 2, wood((214, 164, 108), .26, .58)),
    "leather": (1, 1, soft((116, 70, 40), .62, amount=.45)),
    "iron": (1, 1, soft((128, 134, 142), .42, .85, .3)),
    "gold": (1, 1, soft((236, 176, 58), .34, .75, .22)),
    "star": (1, 1, soft((244, 186, 58), .34, .8, .22)),
    "wax": (1, 1, soft((246, 232, 200), .5, amount=.08, emit=.12)),
    "flame": (1, 1, gradient([(0, (255, 120, 24)), (.45, (255, 196, 60)), (1, (255, 246, 196))], .9, .05, 1)),
    "plush": (2, 2, felt((204, 152, 98), .8)),
    "muzzle": (1, 1, felt((240, 216, 184), .7)),
    "mane": (1, 1, wood((104, 62, 34), .5, .92)),
    "black": (1, 1, soft((26, 20, 18), .2, amount=.1)),
    "glass": (1, 1, soft((150, 226, 190), .08, amount=.03)),
    "liquid": (2, 2, gradient([(0, (10, 128, 34)), (.75, (48, 206, 48)), (1, (150, 246, 90))], .25, .25, .55)),
    "bubble": (1, 1, soft((214, 255, 176), .2, amount=.05, emit=.7)),
    "cork": (1, 1, soft((190, 142, 92), .9, amount=.6)),
    "horn": (1, 2, gradient([(0, (112, 80, 56)), (.12, (222, 204, 172)), (.6, (206, 184, 150)), (1, (92, 66, 48))], .5)),
    "pretzel": (1, 1, soft((214, 138, 42), .26, .35, .4)),
    "salt": (1, 1, soft((250, 246, 236), .6, amount=.05)),
    "birch": (4, 4, tex_birch),
    "bark": (1, 1, tex_bark),
    "engrave": (1, 1, wood((132, 92, 56), .3, .8)),
    "stone": (4, 4, tex_stone),
    "moss": (4, 4, tex_moss),
    "earth": (1, 1, soft((84, 70, 44), .97, amount=.7)),
    "cap": (4, 4, felt((198, 30, 32), .75)),
    "dot": (1, 1, felt((250, 244, 232), .5)),
    "stem": (2, 2, tex_fur),
    "rope": (1, 1, wood((206, 172, 116), .5, .95)),
}


# --- budowanie siatki --------------------------------------------------------

class Model:
    """Zbiera części; UV są lokalne (0..1 w obrębie materiału) aż do spakowania atlasu."""

    def __init__(self, name, team=0):
        self.name, self.team = name, team
        self.rng = random.Random(name.split("_")[0] + name[-1])     # obie drużyny mają ten sam kształt
        self.verts, self.faces, self.uvs, self.mats, self.smooth = [], [], [], [], []

    def add(self, verts, faces, uvs, mat, smooth=True, m=None):
        """Dodaje zamkniętą bryłę i w razie potrzeby odwraca jej ściany na zewnątrz."""
        verts = [m @ V(p) for p in verts] if m else [V(p) for p in verts]
        mid = sum(verts, V()) / len(verts)
        volume = 0
        for f in faces:
            a = verts[f[0]] - mid
            for i in range(1, len(f) - 1):
                volume += a.dot((verts[f[i]] - mid).cross(verts[f[i + 1]] - mid))
        if volume < 0:
            faces, uvs = [f[::-1] for f in faces], [t[::-1] for t in uvs]
        base = len(self.verts)
        self.verts += verts
        self.faces += [tuple(base + i for i in f) for f in faces]
        self.uvs += uvs
        self.mats += [mat] * len(faces)
        self.smooth += [smooth] * len(faces)

    def loft(self, rings, mat, win=(0, 0, 1, 1), smooth=True, m=None, ring_closed=False):
        """Rozpina ściany między pierścieniami. Pierścień z 1 punktem to biegun, otwarte końce są zaślepiane."""
        rings = [[V(p) for p in r] for r in rings]
        n = max(len(r) for r in rings)
        u0, v0, u1, v1 = win
        span = [0.0]
        for a, b in zip(rings, rings[1:]):
            ca, cb = sum(a, V()) / len(a), sum(b, V()) / len(b)
            step = max((ca - cb).length, (a[0] - b[0]).length, 1e-6)
            span.append(span[-1] + step)
        vs = [v0 + (v1 - v0) * s / span[-1] for s in span]
        verts, start = [], []
        for r in rings:
            start.append(len(verts))
            verts += r
        faces, uvs = [], []
        pairs = [(i, i + 1) for i in range(len(rings) - 1)] + ([(len(rings) - 1, 0)] if ring_closed else [])
        for i, k in pairs:
            a, b, va = start[i], start[k], vs[i]
            vb = vs[k] if k else v1
            for j in range(n):
                j1 = (j + 1) % n
                ua, ub = u0 + (u1 - u0) * j / n, u0 + (u1 - u0) * (j + 1) / n
                if len(rings[i]) == 1:
                    faces.append((a, b + j1, b + j))
                    uvs.append([((ua + ub) / 2, va), (ub, vb), (ua, vb)])
                elif len(rings[k]) == 1:
                    faces.append((a + j, a + j1, b))
                    uvs.append([(ua, va), (ub, va), ((ua + ub) / 2, vb)])
                else:
                    faces.append((a + j, a + j1, b + j1, b + j))
                    uvs.append([(ua, va), (ub, va), (ub, vb), (ua, vb)])
        if not ring_closed:
            for i, flip in ((0, True), (len(rings) - 1, False)):
                if len(rings[i]) > 1:
                    f = [start[i] + j for j in range(n)]
                    t = [((u0 + u1) / 2 + math.cos(TAU * j / n) * (u1 - u0) * .3,
                          (v0 + v1) / 2 + math.sin(TAU * j / n) * (v1 - v0) * .3) for j in range(n)]
                    faces.append(tuple(f[::-1] if flip else f))
                    uvs.append(t[::-1] if flip else t)
        self.add(verts, faces, uvs, mat, smooth, m)

    def revolve(self, profile, n, mat, m=None, win=(0, 0, 1, 1), sy=1.0, wobble=0.0, smooth=True):
        """Obrót profilu [(promień, z)] wokół Z; szew z tyłu (+Y)."""
        rings = []
        for r, z in profile:
            if r < 1e-6:
                rings.append([(0, 0, z)])
                continue
            ring = []
            for j in range(n):
                a = TAU * j / n
                k = r * (1 + wobble * math.sin(3 * a + z * 17))
                ring.append((-k * math.sin(a), k * math.cos(a) * sy, z))
            rings.append(ring)
        self.loft(rings, mat, win, smooth, m)

    def ball(self, centre, radii, mat, n=8, rings=5, m=None, win=(0, 0, 1, 1)):
        rx, ry, rz = (radii,) * 3 if isinstance(radii, (int, float)) else radii
        place = (m or Matrix()) @ Matrix.Translation(centre) @ Matrix.Diagonal((rx, ry, rz, 1))
        self.revolve([(math.sin(math.pi * i / rings), -math.cos(math.pi * i / rings)) for i in range(rings + 1)],
                     n, mat, place, win)

    def tube(self, path, radii, n, mat, win=(0, 0, 1, 1), flat=1.0, m=None, closed=False, tip=False, side=None):
        """Rura wzdłuż ścieżki; tip kończy ją czubkiem, flat spłaszcza przekrój, side ustala oś szerokości."""
        path = [V(p) for p in path]
        k = len(path)
        if isinstance(radii, (int, float)):
            radii = [radii] * k
        rings, x = [], V(side) if side else None
        for i, p in enumerate(path):
            prev = path[i - 1] if i or closed else p
            nxt = path[(i + 1) % k] if i < k - 1 or closed else p
            t = (nxt - prev).normalized()
            if x is None:
                x = t.cross(V((0, 0, 1)) if abs(t.z) < .9 else V((0, 1, 0)))
            x = (x - t * x.dot(t)).normalized()
            y = t.cross(x)
            if tip and i == k - 1:
                rings.append([p])
            else:
                rings.append([p + (x * math.cos(TAU * j / n) + y * math.sin(TAU * j / n) * flat) * radii[i]
                              for j in range(n)])
        self.loft(rings, mat, win, True, m, closed)

    def box(self, centre, size, mat, m=None, bevel=.2, win=(0, 0, 1, 1)):
        """Klocek ze ściętymi krawędziami, oś Z to kierunek słojów."""
        w, d, h = (s / 2 for s in size)
        b = min(w, d, h) * 2 * bevel
        rings = []
        for z, k in ((-h, b), (-h + b, 0), (h - b, 0), (h, b)):
            x, y = w - k, d - k
            rings.append([(x, y - b, z), (x - b, y, z), (b - x, y, z), (-x, y - b, z),
                          (-x, b - y, z), (b - x, -y, z), (x - b, -y, z), (x, b - y, z)])
        self.loft(rings, mat, win, False, (m or Matrix()) @ Matrix.Translation(centre))

    def plate(self, outline, depth, mat, m=None, win=(0, 0, 1, 1), dome=0.0):
        """Płaski kształt z obrysu 2D, grubość w stronę +Z; dome wypycha środek."""
        lo = min(min(p) for p in outline)
        size = max(max(p) for p in outline) - lo
        n = len(outline)
        verts = [(x, y, 0) for x, y in outline] + [(x, y, depth) for x, y in outline] + [(0, 0, depth + dome), (0, 0, 0)]

        def uv(i):
            x, y, _ = verts[i]
            return win[0] + (win[2] - win[0]) * (x - lo) / size, win[1] + (win[3] - win[1]) * (y - lo) / size
        faces = []
        for i in range(n):
            j = (i + 1) % n
            faces += [(i, j, n + j, n + i), (n + i, n + j, 2 * n), (j, i, 2 * n + 1)]
        self.add(verts, faces, [[uv(i) for i in f] for f in faces], mat, False, m)

    def drop_hidden(self, rays=160):
        """Usuwa ściany, z których w żadnym kierunku nie widać świata: schowane w innych bryłach."""
        tree = BVHTree.FromPolygons(self.verts, [f for f, m in zip(self.faces, self.mats) if m != "glass"])
        dirs = hemisphere(rays)
        dirs = [dirs[i * 37 % rays] for i in range(rays)]       # rozrzucone, więc widoczne ściany odpadają od razu

        def visible(face):
            pts = [self.verts[i] for i in face]
            mid = sum(pts, V()) / len(pts)
            n = (pts[1] - pts[0]).cross(pts[2] - pts[0]).normalized()
            x = n.orthogonal().normalized()
            y = n.cross(x)
            world = [x * a + y * b + n * c for a, b, c in dirs]
            points = [mid] + [mid.lerp(q, .85) for q in pts]
            for q0, q1 in zip(pts, pts[1:] + pts[:1]):          # duże ściany sprawdzamy gęściej
                k = int(max((q0 - mid).length, (q1 - q0).length) / .05)
                points += [mid + (q0 - mid) * (i / k) * (1 - j / k) + (q1 - mid) * (i / k) * (j / k)
                           for i in range(1, k) for j in range(k)]
            for p in points:
                start = p + n * .0005
                if any(tree.ray_cast(start, d)[0] is None for d in world):
                    return True
            return False
        keep = [visible(f) for f in self.faces]
        for key in ("faces", "uvs", "mats", "smooth"):
            setattr(self, key, [v for v, k in zip(getattr(self, key), keep) if k])
        used = sorted({i for f in self.faces for i in f})
        index = {old: new for new, old in enumerate(used)}
        self.verts = [self.verts[i] for i in used]
        self.faces = [tuple(index[i] for i in f) for f in self.faces]

    def triangles(self):
        return sum(len(f) - 2 for f in self.faces)


def hemisphere(count):
    """Kierunki na półkuli wokół +Z (spirala Fibonacciego), gęściej przy osi."""
    out = []
    for i in range(count):
        z = math.sqrt((i + .5) / count)
        s = math.sqrt(1 - z * z)
        out.append((math.cos(i * 2.399963) * s, math.sin(i * 2.399963) * s, z))
    return out


def frame(pos, normal, up=(0, 0, 1), spin=0.0):
    """Układ z osią Z wzdłuż normalnej, do przyklejania detali do powierzchni."""
    z = V(normal).normalized()
    x = V(up).cross(z)
    x = x.normalized() if x.length > 1e-4 else V((1, 0, 0))
    y = z.cross(x)
    m = Matrix((x, y, z)).transposed().to_4x4()
    return Matrix.Translation(pos) @ m @ Matrix.Rotation(spin, 4, "Z")


def arc(centre, radius, n, plane="xy", start=0.0, sweep=TAU):
    c = V(centre)
    out = []
    for i in range(n):
        a = start + sweep * i / (n if abs(sweep - TAU) < 1e-6 else n - 1)
        p, q = math.cos(a) * radius, math.sin(a) * radius
        out.append(c + (V((p, q, 0)) if plane == "xy" else V((p, 0, q)) if plane == "xz" else V((0, p, q))))
    return out


def curve(points, n):
    """Catmull-Rom przez podane punkty, n próbek."""
    p = [V(q) for q in points]
    p = [2 * p[0] - p[1]] + p + [2 * p[-1] - p[-2]]
    out = []
    for i in range(n):
        s = i / (n - 1) * (len(p) - 3)
        k = min(int(s), len(p) - 4)
        t = s - k
        a, b, c, d = p[k:k + 4]
        out.append(.5 * (2 * b + (c - a) * t + (2 * a - 5 * b + 4 * c - d) * t ** 2 + (3 * b - a - 3 * c + d) * t ** 3))
    return out


# --- krasnal: wspólna baza ---------------------------------------------------

class Hat:
    """Czapka jako powierzchnia (t, kąt), żeby korona, pasek, rogi i gwiazdki leżały dokładnie na filcu."""
    BRIM = 1.055

    def __init__(self, shift=(0, 0, 0)):
        lo, hi = .5, 1.2
        self.shift = V(shift)
        for _ in range(30):                 # długość dobrana tak, by czubek sięgał HEIGHT
            self.length = (lo + hi) / 2
            top = max(self.point(i / 60, a).z for i in range(61) for a in (0, math.pi))
            lo, hi = (self.length, hi) if top < HEIGHT else (lo, self.length)

    def centre(self, t):
        y = z = 0.0
        for i in range(24):
            s = t * (i + .5) / 24
            phi = .10 * s + 1.25 * s ** 3
            y += math.sin(phi) * t / 24
            z += math.cos(phi) * t / 24
        return V((0, y * self.length + .01, z * self.length + self.BRIM)) + self.shift, .10 * t + 1.25 * t ** 3

    def radius(self, t):
        return .262 * max(0, 1 - t) ** 1.02 + .024 + .028 * math.exp(-t * 11)

    def point(self, t, a, out=0.0):
        """a = 0 to przód czapki."""
        c, phi = self.centre(t)
        r = self.radius(t) * (1 + .022 * math.sin(t * 24 + 2 * a) * min(1, t * 4)) + out
        x, y = math.sin(a) * r, -math.cos(a) * r
        return c + V((x, y * math.cos(phi), -y * math.sin(phi)))

    def normal(self, t, a):
        e = .01
        n = (self.point(t, a + e) - self.point(t, a - e)).cross(self.point(t + e, a) - self.point(t - e, a))
        return n.normalized()

    def build(self, g, n=14):
        ts = [0, .06, .16, .30, .44, .57, .69, .80, .90, 1]
        angles = [math.pi + TAU * j / n for j in range(n)]
        inner = [[self.point(.10, a, -.035) for a in angles], [self.point(0, a, -.03) for a in angles]]
        g.loft(inner, "hat", (0, 0, 1, .04))
        rings = [[self.point(0, a, -.03) for a in angles]] + [[self.point(t, a) for a in angles] for t in ts]
        end, phi = self.centre(1)
        rings.append([end + V((0, math.sin(phi), math.cos(phi))) * .02])
        g.loft(rings, "hat")

    def band(self, g, t0, t1, out, mat, n=18):
        """Zamknięta opaska wokół czapki."""
        angles = [math.pi + TAU * j / n for j in range(n)]
        corners = [(t0, -.02), (t0, out), (t1, out), (t1, -.02)]
        g.loft([[self.point(t, a, o) for a in angles] for t, o in corners], mat, ring_closed=True)


def boot(g, m):
    """Filcowy bucik; m ustawia kostkę, w układzie lokalnym podeszwa leży na z = 0."""
    rings = []
    for y, w, h in ((.075, .038, .055), (.05, .068, .10), (-.01, .078, .125), (-.08, .084, .118),
                    (-.14, .072, .098), (-.18, .04, .06)):
        ring = []
        for j in range(10):
            a = TAU * j / 10
            z = h / 2 + math.sin(a) * h * .62
            ring.append((math.cos(a) * w, y, min(h, max(0, z))))
        rings.append(ring)
    centre = [sum((V(p) for p in rings[i]), V()) / 10 for i in (0, -1)]
    g.loft([[centre[0] + V((0, .012, 0))]] + rings + [[centre[1] - V((0, .014, 0))]], "team", m=m)
    g.revolve([(.05, .06), (.060, .11), (.058, .165), (.07, .178), (.066, .208), (.03, .20)],
              8, "team", m @ Matrix.Translation((0, .025, 0)), (0, 0, 1, .7))


def leg(g, path, rings=4):
    g.tube(curve(path, rings), .036, 8, "stripes")


def mitten(g, pos, side, grip=False):
    p = V(pos)
    g.ball(p, (.052, .056, .062) if not grip else (.058, .054, .054), "team", 8, 5, win=(0, 0, .5, .5))
    g.ball(p + V((-side * .035, -.035, .018)), (.022, .026, .03), "team", 6, 4, win=(.5, 0, .8, .3))


def arm(g, side, hand, mat, shoulder=None, bend=(.06, .02, 0), grip=True):
    """Rękaw od barku do dłoni i mitenka w kolorze drużyny."""
    s = V(shoulder or (side * .17, .0, 1.0))
    h = V(hand)
    mid = (s + h) / 2 + V((side * bend[0], bend[1], bend[2]))
    wrist = h + (mid - h).normalized() * .045
    g.tube(curve([s, mid, wrist], 5), [.075, .083, .076, .066, .058], 8, mat, (0, 0, .5, .7))
    mitten(g, h, side, grip)


def beard(g, shift=(0, 0, 0)):
    """Broda z trzech warstw stożkowych kosmyków na białym podkładzie, na wierzchu wąsy."""
    o = V(shift)
    g.ball(o + V((0, -.185, .965)), (.165, .10, .15), "fur", 10, 6)
    #        ile, rozpiętość, z nasady, y nasady, z czubka, y czubka, promień
    layers = ((5, .11, .93, .225, .665, .335, .056), (7, .165, .985, .215, .765, .325, .053),
              (8, .20, 1.04, .205, .875, .305, .048))
    for count, wide, z0, y0, z1, y1, r in layers:
        for i in range(count):
            q = (i / (count - 1) * 2 - 1) if count > 1 else 0
            back = .10 * q * q
            root = V((q * wide, -y0 + back, z0))
            x = q * wide * (.72 if count == 5 else .95) + g.rng.uniform(-.012, .012)
            z = z1 + .10 * abs(q) ** 1.6 + g.rng.uniform(-.012, .012)
            belly = .93 * math.sqrt(max(0, body_radius(z) ** 2 - x * x)) + .022     # czubek nad brzuchem, nie w nim
            end = V((x, -max(y1 - back * 1.3, belly), z))
            mid = (root + end) / 2 + V((q * .018, -.022, .0))
            g.tube([o + root, o + mid, o + end], [r * .85, r, 0], 6, "fur",
                   (i / count, 0, (i + 1) / count, 1), .72, tip=True, side=(1, 0, 0))
    for side in (-1, 1):                    # wąsy pod nosem
        path = curve([(side * .012, -.325, 1.035), (side * .085, -.335, 1.005), (side * .165, -.275, .955)], 4)
        g.tube([o + p for p in path], [.036, .046, .036, 0], 6, "fur", (0, 0, .4, 1), .8, tip=True)
    g.ball(o + V((0, -.325, 1.066)), (.060, .055, .055), "nose", 10, 6)


def torso(g, shift=(0, 0, 0)):
    g.revolve([(0, .545), (.13, .55), (.225, .59), (.283, .67), (.297, .755), (.275, .86), (.232, .97), (.19, 1.08),
               (0, 1.10)], 14, "body", Matrix.Translation(shift), sy=.93, wobble=.008)


def body_radius(z):
    """Promień tułowia na wysokości z, do pasków i toreb."""
    return float(np.interp(z, [.55, .59, .67, .755, .86, .97, 1.08], [.13, .225, .283, .297, .275, .232, .19]))


def belt(g, z, mat, r=.018, out=.004, tilt=0.0, flat=1.0, n=20):
    k = body_radius(z) + out
    pts = [V((math.cos(a) * k, math.sin(a) * k * .93, z + tilt * math.cos(a))) for a in np.arange(n) * TAU / n]
    g.tube(pts, r, 6, mat, flat=flat, closed=True, side=(0, 0, 1))


def base(g, sleeve="body", hands=None, body=True):
    """Stojący krasnal; hands to pozycje dłoni {-1: prawa, 1: lewa}, None = ręka opuszczona."""
    hat = Hat()
    hat.build(g)
    if body:
        torso(g)
    for side in (-1, 1):
        leg(g, [(side * .10, 0, .60), (side * .10, 0, .16)], 2)
        boot(g, Matrix.Translation((side * .10, -.02, 0)) @ Matrix.Rotation(side * .16, 4, "Z"))
        hand = (hands or {}).get(side)
        arm(g, side, hand or (side * .37, -.05, .71), sleeve, grip=bool(hand))
    beard(g)
    return hat


# --- krasnal: atrybuty klas --------------------------------------------------

def flame(g, pos, h):
    """Płomyk o wysokości h stojący w punkcie pos."""
    m = Matrix.Translation(pos)
    g.revolve([(0, 0), (h * .20, h * .16), (h * .24, h * .34), (h * .14, h * .66), (0, h)], 8, "flame", m)


def flask(g, m, r, n=14, bubbles=6):
    """Kolba: płyn i bąbelki w środku, szkło jako osobna przezroczysta powłoka. Dno w z = 0."""
    c = r * .97
    def sphere(k, a0, a1, steps):
        return [(math.sin(a) * r * k, c - math.cos(a) * r * k) for a in np.linspace(a0, a1, steps)]
    liquid = [(0, c - r * .86)] + sphere(.86, 0, 1.75, 7)[1:]
    g.revolve(liquid + [(0, liquid[-1][1] + r * .02)], n, "liquid", m)
    for i in range(bubbles):
        a, k = i * 2.4 + .5, .30 + .5 * ((i * .37) % 1)
        z = c + r * (.22 + .34 * ((i * .61) % 1))
        g.ball((math.cos(a) * r * k * .8, math.sin(a) * r * k * .8, z), r * (.09 + .05 * (i % 3)), "bubble", 6, 4, m)
    neck = c + r * 1.75
    g.revolve([(0, neck - r * .3), (r * .24, neck - r * .3), (r * .27, neck + r * .32), (r * .22, neck + r * .38),
               (0, neck + r * .38)], 8, "cork", m)
    glass = [(0, 0), (r * .3, .0)] + sphere(1, .42, 2.72, 9)
    g.revolve(glass + [(r * .33, c + r * 1.12), (r * .33, neck - r * .08), (r * .44, neck - r * .04),
                       (r * .44, neck + r * .08), (r * .3, neck + r * .1), (0, neck + r * .1)], n, "glass", m)


def star_outline(r):
    return [(math.sin(a) * k, math.cos(a) * k) for a, k in
            ((TAU * i / 10, r if i % 2 == 0 else r * .50) for i in range(10))]


def peasant(g):
    """1 Widłowy: słomiana tunika i drewniane widły."""
    base(g, "burlap", {1: (.40, -.08, .78)}, body=False)
    n = 18
    outer = [(.355, .53), (.345, .56), (.315, .70), (.283, .84), (.24, .98), (.19, 1.08)]
    g.revolve([(0, .60), (.31, .59), (.335, .53)] + outer + [(0, 1.10)], n, "burlap", sy=.93, wobble=.018)
    for i in range(30):                     # wystające źdźbła na dole tuniki
        a = TAU * i / 30 + g.rng.uniform(-.06, .06)
        d = V((math.cos(a), math.sin(a) * .93, 0))
        g.tube([d * .325 + V((0, 0, .575)), d * .362 + V((0, 0, .47 + g.rng.uniform(-.015, .02)))], [.021, 0], 4,
               "straw", tip=True)
    pts = [V((math.cos(a) * .318, math.sin(a) * .298, .735)) for a in np.arange(20) * TAU / 20]
    g.tube(pts, .014, 5, "rope", closed=True)
    for dx, z in ((-.035, .61), (.045, .585)):
        g.tube([(.17, -.27, .73), (.17 + dx * .6, -.315, .67), (.17 + dx, -.325, z)], .010, 5, "rope")
    x, y = .425, -.10                       # widły
    g.tube(curve([(x + .015, y, .0), (x - .008, y, .5), (x + .008, y, .9), (x, y, 1.30)], 7),
           [.019, .02, .018, .02, .019, .018, .02], 7, "wood")
    g.revolve([(.026, 1.22), (.028, 1.24), (.026, 1.34), (.015, 1.36)], 8, "leather", Matrix.Translation((x, y, 0)))
    g.tube(curve([(x - .105, y, 1.42), (x - .06, y, 1.355), (x, y, 1.34), (x + .06, y, 1.355), (x + .105, y, 1.42)], 7),
           .016, 6, "wood")
    for dx in (-.105, -.037, .037, .105):
        z = 1.41 if abs(dx) > .1 else 1.35
        g.tube([(x + dx, y, z), (x + dx, y - .012, 1.53), (x + dx * 1.06, y + .012, 1.68)], [.0155, .0135, 0], 6,
               "wood", tip=True)


def miner(g):
    """2 Górnik: świeczka na pasku czapki, kilof, pas z sakiewką."""
    hand = V((.39, -.13, .76))
    hat = base(g, hands={1: hand})
    hat.band(g, .10, .175, .012, "leather")
    p = hat.point(.137, 0, .034)
    g.box(p - V((0, .0, .0)), (.085, .05, .07), "leather")
    top = p + V((0, -.016, .03))
    g.revolve([(.036, -.03), (.037, .10), (.033, .125), (.024, .118), (0, .112)], 10, "wax", Matrix.Translation(top))
    for a, l in ((-2.2, .06), (-1.2, .085), (.3, .05)):
        g.ball(top + V((math.cos(a) * .035, math.sin(a) * .035, .118 - l / 2)), (.010, .010, l / 2), "wax", 5, 4)
    g.tube([top + V((0, 0, .105)), top + V((.003, 0, .145))], .005, 4, "black")
    flame(g, top + V((0, 0, .128)), .125)
    belt(g, .70, "leather", .030, .002, flat=.42)
    r = body_radius(.70)
    g.box((-.21, -r * .80, .685), (.11, .06, .105), "leather", Matrix.Rotation(0, 4, "Z"))
    g.box((-.21, -r * .80 - .012, .715), (.118, .06, .045), "leather", win=(0, 0, .5, .5))
    g.ball((-.21, -r * .80 - .048, .70), .012, "gold", 6, 4)
    # kilof: trzonek przechodzi przez dłoń, żelazo na górze
    d = V((.34, -.16, 1)).normalized()
    a, b = hand - d * .17, hand + d * .30
    g.tube([a, hand, b, b + d * .03], [.021, .019, .023, .021], 8, "wood")
    x = V((1, 0, -.34)).normalized()
    g.box((0, 0, 0), (.062, .062, .07), "iron", frame(b, d))
    for s in (-1, 1):
        g.tube([b, b + x * s * .09 + d * .004, b + x * s * .17 - d * .030, b + x * s * .235 - d * .085],
               [.027, .024, .017, 0], 6, "iron", flat=.7, tip=True)


def rider(g):
    """3 Jeździec: konik na kiju i nogi w biegu."""
    Hat().build(g)
    torso(g)
    beard(g)
    # lewa noga wyrzucona do przodu, prawa odbija się z tyłu
    leg(g, [(.11, -.03, .62), (.15, -.21, .47), (.16, -.33, .25)], 6)
    boot(g, Matrix.Translation((.165, -.36, .098)) @ Matrix.Rotation(-.38, 4, "X"))
    leg(g, [(-.11, .03, .62), (-.15, .15, .42), (-.16, .33, .235)], 6)
    boot(g, Matrix.Translation((-.165, .37, .076)) @ Matrix.Rotation(.42, 4, "X"))
    a, b = V((0, .50, .33)), V((0, -.47, .80))
    g.tube([a, a.lerp(b, .5), b], .020, 8, "wood")
    for side in (-1, 1):
        hand = a.lerp(b, .86) + V((side * .035, 0, .012 * side))
        arm(g, side, hand, "body", bend=(.15, -.03, -.05))
    horse(g, Matrix.Translation(b + V((0, .015, -.02))) @ Matrix.Scale(.92, 4))


def horse(g, m):
    """Pluszowa głowa konika; szyja zaczyna się w (0,0,0), pysk patrzy w -Y."""
    neck = curve([(0, .035, -.05), (0, .0, .06), (0, -.03, .16), (0, -.075, .225)], 5)
    g.tube(neck, [.052, .068, .068, .066, .05], 10, "plush", m=m, side=(1, 0, 0), flat=1.15)
    head = curve([(0, .0, .235), (0, -.06, .215), (0, -.13, .165), (0, -.20, .11)], 5)
    g.tube(head, [.04, .068, .066, .054, .05], 10, "plush", m=m, side=(1, 0, 0))
    g.ball((0, -.205, .108), (.058, .055, .056), "muzzle", 10, 6, m)
    for side in (-1, 1):
        g.ball((side * .056, -.075, .222), (.013, .016, .018), "black", 6, 4, m)
        g.ball((side * .024, -.252, .125), .009, "black", 5, 3, m)
        g.tube([(side * .038, -.02, .255), (side * .052, -.025, .30), (side * .05, -.03, .345)], [.022, .024, 0], 6,
               "plush", flat=.6, m=m, tip=True)
    for i, p in enumerate(curve([(0, -.075, .285), (0, .0, .275), (0, .055, .19), (0, .075, .07), (0, .08, -.02)], 9)):
        s = -1 if i % 2 else 1
        out = V((s * .035, .035 if i > 1 else -.045, -.045 if i > 1 else .012))
        g.tube([p - V((0, .02, 0)), p + out * .7 + V((0, .015, .012)), p + out * 1.5], [.026, .026, 0], 5, "mane",
               m=m, tip=True)
    g.tube([V((math.cos(t) * .063, -.158 + math.sin(t) * .040, .145 + math.sin(t) * .052)) for t in np.arange(12) * TAU / 12],
           .009, 5, "leather", m=m, closed=True)
    g.tube([V((math.cos(t) * .073, -.045 + math.sin(t) * .028, .215 + math.sin(t) * .072)) for t in np.arange(12) * TAU / 12],
           .009, 5, "leather", m=m, closed=True)
    for side in (-1, 1):
        g.tube([(side * .060, -.150, .150), (side * .072, -.05, .205)], .008, 5, "leather", m=m)


def alchemist(g):
    """4 Alchemik: gwiazdki na czapce, świecąca kolba, torba przez ramię."""
    hand = V((-.40, -.15, .80))
    hat = base(g, hands={-1: hand})
    for t, a, r in ((.17, -.50, .058), (.18, .55, .052), (.37, .06, .060), (.55, -.42, .044), (.57, .62, .038),
                    (.20, 1.65, .056), (.21, -1.62, .054), (.42, -1.35, .048), (.43, 1.45, .046), (.17, 2.65, .056),
                    (.38, 2.95, .052), (.24, -2.65, .050), (.72, .1, .030)):
        g.plate(star_outline(r), .010, "star", frame(hat.point(t, a, -.002), hat.normal(t, a), spin=r * 40), dome=.007)
    flask(g, Matrix.Translation(hand + V((-.01, -.045, -.225))), .105, 10, 4)
    strap = [V((math.cos(a) * (body_radius(.84 + .17 * math.cos(a)) + .010),
                math.sin(a) * (body_radius(.84 + .17 * math.cos(a)) + .010) * .93,
                .84 - .17 * math.cos(a))) for a in np.arange(20) * TAU / 20]
    g.tube(strap, .020, 5, "leather", flat=.45, closed=True, side=(0, 0, 1))
    m = Matrix.Translation((.27, -.165, .655)) @ Matrix.Rotation(.75, 4, "Z")
    g.box((0, 0, 0), (.135, .065, .115), "leather", m)
    g.box((0, -.010, .030), (.145, .065, .062), "leather", m, win=(0, 0, .5, .5))
    g.ball((0, -.046, .008), .012, "gold", 6, 4, m)


def berserker(g):
    """5 Berserker: rogi wikinga i wałek do ciasta."""
    left, right = V((.225, -.365, .80)), V((-.225, -.365, .70))
    axis = (left - right).normalized()
    hat = Hat()
    hat.build(g)
    torso(g)
    beard(g)
    for side in (-1, 1):
        leg(g, [(side * .10, 0, .60), (side * .10, 0, .16)], 2)
        boot(g, Matrix.Translation((side * .10, -.02, 0)) @ Matrix.Rotation(side * .16, 4, "Z"))
        arm(g, side, left if side > 0 else right, "body", bend=(.15, .03, .0))
        root = hat.point(.20, side * math.pi / 2, -.02)
        path = curve([root, root + V((side * .105, 0, .0)), root + V((side * .185, -.01, .085)),
                      root + V((side * .175, -.02, .235))], 7)
        g.tube(path, [.060, .058, .052, .044, .033, .020, 0], 9, "horn", tip=True)
        g.tube(arc((0, 0, 0), .060, 12), .015, 5, "leather", m=frame(root + V((side * .035, 0, 0)), (side, 0, 0)), closed=True)
    m = frame((left + right) / 2 + V((0, -.052, .0)), axis)
    roll = [(0, -.20), (.050, -.20), (.062, -.19), (.062, 0), (.062, .19), (.050, .20), (0, .20)]
    g.revolve(roll, 14, "wood_light", m)
    for s in (-1, 1):
        g.revolve([(0, s * .19), (.020, s * .20), (.019, s * .235), (.030, s * .285), (.027, s * .325), (0, s * .34)],
                  8, "wood_light", m, (0, 0, .5, .5))


def king(g):
    """6 Król Piernik: korona, peleryna z białym obszyciem, berło z preclem."""
    hand = V((-.41, -.13, .80))
    hat = base(g, hands={-1: hand})
    # korona: 8 zębów, na każdym kulka
    n, teeth = 32, 8
    angles = [TAU * j / n for j in range(n)]
    def edge(j):
        return .185 + .095 * (1 - abs((j % 4) - 2) / 2)
    outer = [hat.point(.07, a, .018) for a in angles]
    top_o = [hat.point(.17, a, .022) + V((0, 0, (edge(j) - .185) * .95)) for j, a in enumerate(angles)]
    inner = [hat.point(.07, a, -.006) for a in angles]
    top_i = [p + (V((0, .01, p.z)) - p) * .055 for p in top_o]
    g.loft([inner, outer, top_o, top_i], "gold", ring_closed=True)
    for i in range(teeth):
        g.ball(top_o[i * 4 + 2] + V((0, 0, .012)), .019, "gold", 5, 3)
    for i in range(5):
        a = (i - 2) * .55
        g.ball(hat.point(.125, a, .024), (.016, .016, .02), "team", 5, 3)
    # peleryna: dwie powłoki, otwarta z przodu
    cols, rows = 13, 5
    def cape(i, j, out):
        q, v = i / (cols - 1) * 2 - 1, j / (rows - 1)
        a = q * (2.05 - .28 * v)
        r = .235 + .165 * v ** .7 + out + .014 * v * math.cos(q * 15)
        return V((math.sin(a) * r * 1.02, math.cos(a) * r * .96 + .015, 1.035 - .70 * v + .035 * v * abs(q) ** 2))
    # przekrój poprzeczny idzie po zewnętrznej stronie i wraca po wewnętrznej
    rings = [[cape(i, j, .012) for i in range(cols)] + [cape(i, j, -.012) for i in reversed(range(cols))]
             for j in range(rows)]
    g.loft(rings, "cape")
    rim = ([cape(0, j, 0) for j in range(rows)] + [cape(i, rows - 1, 0) for i in range(1, cols - 1)]
           + [cape(cols - 1, j, 0) for j in reversed(range(rows))])
    g.tube(rim, [.030 + .005 * (i % 2) for i in range(len(rim))], 6, "fur")
    collar = [cape(i, 0, .012) for i in range(0, cols, 2)]
    g.tube(collar, [.036 + .006 * (i % 2) for i in range(len(collar))], 6, "fur")
    # berło
    x, y = hand.x - .012, hand.y - .035
    g.tube([(x, y, 0), (x + .006, y, .65), (x, y, 1.20)], [.017, .018, .017], 8, "wood")
    g.revolve([(.021, 1.16), (.030, 1.17), (.026, 1.20), (.030, 1.225), (.012, 1.24)], 8, "gold", Matrix.Translation((x, y, 0)))
    half = [(-.062, .022), (-.018, .078), (.026, .128), (.052, .196), (.100, .205), (.128, .135), (.085, .035), (0, 0)]
    pretzel = half + [(-px, pz) for px, pz in reversed(half[:-1])]
    path = [p + V((x, y - .026 * abs(i / 12 - 1) ** 3 - (.012 if i > 20 else 0), 1.255))
            for i, p in enumerate(curve([(px, 0, pz) for px, pz in pretzel], 25))]
    g.tube(path, [.017 + .007 * math.sin(math.pi * i / 24) for i in range(25)], 5, "pretzel")
    for i in range(4, 22, 3):
        g.ball(path[i] + V((0, -.024, .004)), .0065, "salt", 4, 2)


GNOMES = {1: peasant, 2: miner, 3: rider, 4: alchemist, 5: berserker, 6: king}


# --- plansza -----------------------------------------------------------------

def tile_wood(g):
    """Brzozowe pole: cztery deski z korą na czołach, kołki i wpuszczone pierścienie."""
    size, planks = .985, 4
    g.box((0, 0, -.085), (size - .03, size - .03, .07), "engrave", bevel=.1)
    w = size / planks
    for k in range(planks):
        y0 = -size / 2 + w * k + .005
        y1 = y0 + w - .010
        rings, steps = [], 14
        for i in range(steps):
            x = -size / 2 + size * i / (steps - 1)
            pull = .010 if i in (0, steps - 1) else 0
            j0, j1 = (g.rng.uniform(0, .004) for _ in range(2))
            a, b, top, low = y0 + j0 + pull, y1 - j1 - pull, -pull, -.10 + pull
            e = .012
            rings.append([(x, a, low), (x, a, top - e), (x, a + e * .3, top - e * .3), (x, a + e, top),
                          (x, a * .5 + b * .5, top), (x, b - e, top), (x, b - e * .3, top - e * .3), (x, b, top - e),
                          (x, b, low)])
        g.loft(rings, "birch", (k / planks, 0, (k + 1) / planks, 1))
        for s in (-1, 1):
            # cienka kora na czołach desek
            g.box((s * (size / 2 - .002), (y0 + y1) / 2, -.05), (.012, w - .035, .066), "bark", bevel=.3)
            for dy in (-.055, .055):
                g.revolve([(.013, -.02), (.013, .001), (.010, .004), (0, .005)], 8, "engrave",
                          Matrix.Translation((s * .435, (y0 + y1) / 2 + dy, 0)))
    for r in (.30, .22):
        g.tube(arc((0, 0, -.0015), r, 40), .005, 4, "engrave", closed=True)


def tile_moss(g):
    """Omszałe pole: kamienie z płaskim wierzchem na z = 0 i kępki mchu w spoinach."""
    size = .985
    g.box((0, 0, -.0775), (size, size, .085), "earth", bevel=.08)
    e = size / 2 - .004
    g.plate([(-e, -e), (e, -e), (e, e), (-e, e)], .006, "moss", Matrix.Translation((0, 0, -.036)))
    rows = [(.31, (.36, .30, .30)), (.37, (.27, .40, .29)), (.28, (.33, .27, .36))]
    y, joints = -size / 2, []
    for h, widths in rows:
        x = -size / 2
        h *= size / .96
        for w in widths:
            w *= size / .96
            cx, cy = x + w / 2, y + h / 2
            joints += [(x, cy), (cx, y), (x, y)]
            rings, n = [], 14
            phase = g.rng.uniform(0, TAU)
            for k, z in ((.90, -.075), (.95, -.03), (.90, -.010), (.80, -.001), (.40, 0)):
                ring = []
                for j in range(n):
                    a = TAU * j / n
                    c, s = math.cos(a), math.sin(a)
                    q = (abs(c) ** 4 + abs(s) ** 4) ** -.25 * (1 + .03 * math.sin(2 * a + phase))
                    ring.append((cx + c * q * (w / 2 - .008) * k, cy + s * q * (h / 2 - .008) * k, z))
                rings.append(ring)
            u, v = (cx + .5) * .7, (cy + .5) * .7
            g.loft(rings + [[(cx, cy, 0)]], "stone", (u, v, u + .28, v + .28))
            x += w
        joints += [(x, y + h / 2), (x, y)]
        y += h
    joints += [(-.4, y), (-.16, y), (.1, y), (.3, y), (.47, y)]
    edge = size / 2
    for i, (x, y) in enumerate(joints):
        near = max(abs(x), abs(y))
        r = g.rng.uniform(.045, .085) if near > .4 else g.rng.uniform(.028, .042)
        tall = r * g.rng.uniform(.35, .5) if near > .4 else .016        # w środku nisko, żeby buty nie tonęły
        x = max(r - edge, min(edge - r, x + g.rng.uniform(-.03, .03)))
        y = max(r - edge, min(edge - r, y + g.rng.uniform(-.03, .03)))
        u, v = g.rng.uniform(0, .7), g.rng.uniform(0, .7)
        g.ball((x, y, -.012), (r, r * g.rng.uniform(.75, 1), tall + .012), "moss", 7, 4, win=(u, v, u + .3, v + .3))


def barricade(g):
    """Drewniany płotek z zaostrzonych kołków, poprzeczek i sznura."""
    posts = ((-.36, .66, .05), (-.18, .74, -.04), (0, .70, .03), (.18, .76, -.02), (.36, .67, -.06))
    for x, h, lean in posts:
        path = [(x, 0, 0), (x + lean * .1, 0, .012), (x + lean * .4, .004, h * .4), (x + lean * .7, -.004, h * .7),
                (x + lean * .92, 0, h - .10), (x + lean, 0, h)]
        g.tube(path, [.050, .056, .051, .053, .049, 0], 9, "wood_light", flat=.8, tip=True, side=(1, 0, 0),
               win=(.5 + x, 0, min(1, .9 + x), 1) if x < .1 else (x, 0, x + .4, 1))
    for z, tilt, y in ((.20, .05, -.062), (.38, -.045, .062), (.54, .035, -.062)):
        path = [(-.485, y, z - tilt), (-.47, y, z - tilt), (-.2, y, z - tilt * .3 + .008), (.15, y, z + tilt * .3 - .008),
                (.47, y, z + tilt), (.485, y, z + tilt)]
        g.tube(path, [.030, .040, .038, .041, .039, .029], 8, "wood", flat=.62, side=(0, 0, 1))
        for x, _, lean in posts:
            pz = z + tilt * x / .47
            g.ball((x + lean * pz, y * 1.42, pz), (.013, .008, .013), "iron", 6, 4)
    for i in (0, 4):                        # wiązania ze sznura na skrajnych kołkach
        x, _, lean = posts[i]
        for k in range(3):
            z = .295 + k * .022
            g.tube([V((x + lean * z + math.cos(a) * .062, math.sin(a) * .052, z + .010 * math.cos(a)))
                    for a in np.arange(12) * TAU / 12], .0125, 5, "rope", closed=True)
    for i, (x, _, _) in enumerate(posts):   # mech u podstawy
        for s in (-1, 1):
            r = g.rng.uniform(.045, .065)
            g.ball((x + s * .035, s * .045, .008), (r, r * .8, .034), "moss", 7, 4, win=(.2 * i % .7, .1, .2 * i % .7 + .3, .4))


def mushroom(g):
    """Czerwony muchomor w białe kropki."""
    g.revolve([(0, 0), (.115, .0), (.135, .035), (.118, .09), (.088, .17), (.078, .27), (.082, .36), (.095, .42), (0, .43)],
              16, "stem", wobble=.02)
    g.revolve([(.078, .335), (.125, .285), (.150, .262), (.142, .275), (.10, .325), (.078, .352)], 18, "stem", wobble=.05)
    def cap(a):                             # a = 0 na szczycie
        return .325 * math.sin(a) * (1 + .02 * math.cos(a * 2)), .395 + .30 * max(-.12, math.cos(a))
    outer = [cap(a) for a in np.linspace(0, 1.66, 10)]
    g.revolve(outer + [(.312, .350), (.285, .362), (0, .362)], 26, "cap")
    g.revolve([(0, .375), (.284, .366), (.27, .350), (.17, .372), (.085, .392), (0, .392)][::-1], 22, "stem")
    for a, turn, r in ((.10, .3, .062), (.62, .1, .048), (.66, 1.35, .056), (.60, 2.6, .044), (.68, 3.75, .057), (.62, 5.0, .046),
                       (1.15, .75, .046), (1.10, 1.95, .038), (1.17, 3.1, .048), (1.12, 4.35, .040), (1.16, 5.6, .049),
                       (1.45, .1, .030), (1.46, 1.35, .034), (1.44, 2.5, .029), (1.47, 3.7, .034), (1.45, 4.95, .030)):
        rad, z = cap(a)
        d = V((math.sin(turn), -math.cos(turn), 0))
        p = d * rad + V((0, 0, z))
        nrm = d * math.sin(a) / .325 + V((0, 0, math.cos(a) / .30))
        g.revolve([(r, -.012), (r * .96, .004), (r * .6, .012), (0, .015)], 9, "dot", frame(p, nrm))
    for i in range(9):
        a = TAU * i / 9
        r = g.rng.uniform(.045, .07)
        g.ball((math.cos(a) * .135, math.sin(a) * .135, .012), (r, r, r * .65), "moss", 7, 4, win=(i * .07, 0, i * .07 + .3, .3))


def potion_bomb(g):
    """Rzucana flaszka z zieloną miksturą, skórzaną opaską i palącym się lontem."""
    r = .17
    flask(g, Matrix(), r, 22, 12)
    c = r * .97
    for tilt in (.5, -.5):                  # skórzane paski opinające szkło
        m = Matrix.Translation((0, 0, c)) @ Matrix.Rotation(tilt, 4, "Y")
        g.tube(arc((0, 0, 0), r * 1.025, 24), .012, 5, "leather", m=m, flat=.5, closed=True, side=(0, 0, 1))
    for s in (-1, 1):
        g.ball((0, s * r * 1.05, c), (.02, .012, .02), "gold", 8, 5)
    g.tube(arc((0, 0, c + r * 1.22), r * .37, 14), .013, 5, "rope", closed=True)
    top = c + r * 2.13
    path = curve([(0, 0, top - .02), (.004, 0, top + .035), (.035, 0, top + .065), (.065, 0, top + .06)], 7)
    g.tube(path, .0085, 6, "rope")
    end = path[-1]
    flame(g, end - V((0, 0, .012)), .085)
    for i in range(6):
        a = TAU * i / 6
        d = V((math.cos(a), math.sin(a), .35))
        g.tube([end + d * .012, end + d * .045], [.007, 0], 4, "flame", tip=True)


BOARD = {f.__name__: f for f in (tile_wood, tile_moss, barricade, mushroom, potion_bomb)}


# --- atlas, materiały, eksport -----------------------------------------------

def pack(names):
    """Układa kwadraty materiałów w siatce GRID x GRID, największe najpierw."""
    used, out = np.zeros((GRID, GRID), bool), {}
    for name in sorted(names, key=lambda k: (-MATERIALS[k][1], -MATERIALS[k][0], k)):
        w, h, _ = MATERIALS[name]
        spot = next(((x, y) for y in range(GRID - h + 1) for x in range(GRID - w + 1) if not used[y:y + h, x:x + w].any()), None)
        if spot is None:
            raise RuntimeError(f"atlas pełny, nie mieści się {name}")
        used[spot[1]:spot[1] + h, spot[0]:spot[0] + w] = True
        out[name] = (*spot, w, h)
    return out


def make_atlas(cells, team, size):
    cell = size // GRID
    colour, orm = np.full((size, size, 3), .5), np.ones((size, size, 3))
    orm[..., 2], emit = 0, None
    for name, (x, y, w, h) in cells.items():
        rng = np.random.default_rng(zlib.crc32(name.encode()))
        rgb, rough, metal, glow = MATERIALS[name][2](rng, w * cell, h * cell, TEAMS[team])
        area = np.s_[y * cell:(y + h) * cell, x * cell:(x + w) * cell]
        colour[area] = rgb
        orm[area + (1,)] = np.clip(rough, .05, 1)
        orm[area + (2,)] = metal
        if glow is not None:
            emit = np.zeros((size, size, 3)) if emit is None else emit
            emit[area] = np.clip(glow, 0, 1)
    return colour, orm, emit


def make_image(name, rgb, srgb, shrink=1):
    rgb = rgb[::shrink, ::shrink]
    h, w, _ = rgb.shape
    img = bpy.data.images.new(name, w, h, alpha=False)
    img.colorspace_settings.name = "sRGB" if srgb else "Non-Color"
    img.pixels.foreach_set(np.dstack([rgb, np.ones((h, w))]).astype(np.float32).ravel())
    img.file_format = "PNG"
    img.pack()
    return img


def make_material(name, images, alpha=1.0):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nodes, links = mat.node_tree.nodes, mat.node_tree.links
    bsdf = next(n for n in nodes if n.type == "BSDF_PRINCIPLED")

    def texture(img):
        node = nodes.new("ShaderNodeTexImage")
        node.image = img
        return node.outputs["Color"]
    colour, orm, emit = images
    links.new(texture(colour), bsdf.inputs["Base Color"])
    split = nodes.new("ShaderNodeSeparateColor")
    links.new(texture(orm), split.inputs[0])
    links.new(split.outputs[1], bsdf.inputs["Roughness"])
    links.new(split.outputs[2], bsdf.inputs["Metallic"])
    if emit:
        links.new(texture(emit), bsdf.inputs["Emission Color" if "Emission Color" in bsdf.inputs else "Emission"])
        bsdf.inputs["Emission Strength"].default_value = 1
    mat.use_backface_culling = True
    if alpha < 1:
        bsdf.inputs["Alpha"].default_value = alpha
        if hasattr(mat, "surface_render_method"):       # Blender 4.2 i nowsze
            mat.surface_render_method = "BLENDED"
        else:
            mat.blend_method = "BLEND"
    return mat


def bake_ao(g, normals, rays=48, reach=.40):
    """Zacienienie zakamarków i lekki gradient od góry, zapisane w kolorach wierzchołków."""
    # cienkie naszywki pominięte, bo rzucałyby plamy na duże trójkąty pod spodem
    solid = [f for f, m in zip(g.faces, g.mats) if m not in ("glass", "star", "dot", "rope", "salt")]
    tree = BVHTree.FromPolygons(g.verts, solid)
    dirs = hemisphere(rays)
    glowing = {i for f, m in zip(g.faces, g.mats) if m in ("glass", "flame", "liquid", "bubble") for i in f}
    legs = {i for f, m in zip(g.faces, g.mats) if m == "stripes" for i in f}
    out, buried = [], set()
    for i, (p, n) in enumerate(zip(g.verts, normals)):
        if i in glowing or n.length < .5:
            out.append(1.0)
            continue
        z = n.normalized()
        x = z.orthogonal().normalized()
        y = z.cross(x)
        start, hit, inside = p + z * .004, 0.0, 0
        for a, b, c in dirs:
            d = x * a + y * b + z * c
            _, face_normal, _, dist = tree.ray_cast(start, d, reach)
            if dist is not None:
                hit += 1 - dist / reach
                inside += face_normal.dot(d) > 0
        if inside > rays / 2:
            buried.add(i)
        out.append((1 - (.25 if i in legs else .52) * hit / rays) * (.90 + .10 * z.z))
    # Wierzchołek schowany w innej bryle zaciemniłby całą widoczną część ściany, więc bierze wartość od sąsiadów.
    near = {i: set() for i in buried}
    for f in g.faces:
        for i in buried.intersection(f):
            near[i].update(f)
    while buried:
        ready = {i: [out[j] for j in near[i] - buried] for i in buried if near[i] - buried}
        if not ready:
            break
        for i, values in ready.items():
            out[i] = sum(values) / len(values)
        buried -= ready.keys()
    return out


def build(name, team, make, size, folder):
    g = Model(name, team)
    make(g)
    g.drop_hidden()
    cells = pack(set(g.mats))
    pad = 1.5 / (size / GRID)                           # margines, żeby materiały nie przenikały się na brzegach
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(g.verts, [], g.faces)
    mesh.polygons.foreach_set("use_smooth", g.smooth)
    mesh.polygons.foreach_set("material_index", [int(m == "glass") for m in g.mats])
    coords = []
    for mat, face in zip(g.mats, g.uvs):
        x, y, w, h = cells[mat]
        for u, v in face:
            coords += [(x + pad + (w - 2 * pad) * min(1, max(0, u))) / GRID,
                       (y + pad + (h - 2 * pad) * min(1, max(0, v))) / GRID]
    mesh.uv_layers.new(name="UVMap").data.foreach_set("uv", coords)
    mesh.update()
    shade = bake_ao(g, [v.normal.copy() for v in mesh.vertices])
    attr = mesh.color_attributes.new("Color", "FLOAT_COLOR", "POINT")
    attr.data.foreach_set("color", [c for s in shade for c in (s, s, s, 1)])
    mesh.color_attributes.active_color = attr

    colour, orm, emit = make_atlas(cells, team, size)
    images = (make_image(name + "_color", colour, True), make_image(name + "_orm", orm, False, 2),
              make_image(name + "_emit", emit, True, 4) if emit is not None else None)
    mesh.materials.append(make_material(name, images))
    if "glass" in cells:
        mesh.materials.append(make_material(name + "_glass", images, .30))
    if mesh.validate():
        raise RuntimeError(f"{name}: niepoprawna siatka")
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(obj)

    path = os.path.join(folder, name + ".glb")
    options = dict(filepath=path, export_format="GLB", export_yup=True, export_apply=False, export_animations=False,
                   export_skins=False, export_morph=False, export_image_format="AUTO", export_materials="EXPORT",
                   export_normals=True, export_texcoords=True, export_colors=True,      # do Blendera 4.1
                   export_vertex_color="ACTIVE", export_cameras=False, export_lights=False)
    known = bpy.ops.export_scene.gltf.get_rna_type().properties.keys()
    if "FINISHED" not in bpy.ops.export_scene.gltf(**{k: v for k, v in options.items() if k in known}):
        raise RuntimeError(f"{name}: eksport się nie udał")
    zs = [p.z for p in g.verts]
    return g.triangles(), min(zs), max(zs), os.path.getsize(path)


def clear_scene():
    for group in (bpy.data.objects, bpy.data.meshes, bpy.data.materials, bpy.data.images):
        for item in list(group):
            group.remove(item)


def main():
    parser = argparse.ArgumentParser(prog="generate_3d_models.py")
    parser.add_argument("--out", default=os.path.join(ROOT, "assets", "models"))
    parser.add_argument("--texture", type=int, default=1024, choices=(256, 512, 1024, 2048))
    parser.add_argument("--only", nargs="*", help="nazwy modeli bez .glb")
    args = parser.parse_args(sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else [])

    jobs = {f"gnome_{team}_{kind}": (team, make) for team in TEAMS for kind, make in GNOMES.items()}
    jobs.update({name: (0, make) for name, make in BOARD.items()})
    unknown = set(args.only or ()) - set(jobs)
    if unknown:
        parser.error("nieznane modele: " + ", ".join(sorted(unknown)))
    if not hasattr(bpy.ops.export_scene, "gltf") or "io_scene_gltf2" not in bpy.context.preferences.addons:
        bpy.ops.preferences.addon_enable(module="io_scene_gltf2")
    os.makedirs(args.out, exist_ok=True)

    report, bad = [], []
    for name, (team, make) in jobs.items():
        if args.only and name not in args.only:
            continue
        clear_scene()
        tris, low, high, size = build(name, team, make, args.texture, args.out)
        report.append(f"  {name:<12} {tris:5d} trójkątów   z {low:6.3f} .. {high:5.3f}   {size / 1024:6.0f} KB")
        if not TRIS[0] <= tris <= TRIS[1]:
            bad.append(f"{name}: {tris} trójkątów poza {TRIS[0]}-{TRIS[1]}")
        if name.startswith("gnome") and (abs(low) > .005 or abs(high - HEIGHT) > .03):
            bad.append(f"{name}: wysokość {low:.3f}..{high:.3f}")
    print(f"\nModele w {args.out}:", *report, sep="\n")
    if bad:
        raise RuntimeError("; ".join(bad))


if __name__ == "__main__":
    try:
        main()
    except Exception:       # Blender kończy się kodem 0 także po błędzie w skrypcie
        import traceback
        traceback.print_exc()
        sys.exit(1)
