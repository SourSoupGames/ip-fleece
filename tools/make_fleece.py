"""Generates Recorder/Resources/fleece@3x.png, the seamless polar-fleece texture tile.

Usage: python tools/make_fleece.py Recorder/Resources/fleece@3x.png preview.png
Needs numpy and Pillow. The seed is fixed, so the output is reproducible.

The nap is faint fibre strokes and soft curved fibre clusters (brushed pile), blurred and kept at
low contrast over gentle cloudy tone, so it reads as soft fleece rather than felt or carpet. Everything
is drawn with wrap-around so the tile repeats without seams. The tile is
mid-grey on average, so under soft light it adds texture without shifting the panel colour. It's
saved at @3x so one texture pixel is one screen pixel on the iPhone: sharp, never upscaled.
"""
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

out_tile, out_preview = sys.argv[1], sys.argv[2]
N = 512
rng = np.random.default_rng(20261201)


def fibres(count, length, width, value, alpha):
    """Short strokes on a transparent layer, each drawn 9 times offset by the tile size (wrap-around)."""
    layer = Image.new("LA", (N, N), (0, 0))
    draw = ImageDraw.Draw(layer)
    for _ in range(count):
        x, y = rng.uniform(0, N, 2)
        angle = rng.uniform(0, np.pi)
        half = rng.uniform(*length) / 2
        dx, dy = np.cos(angle) * half, np.sin(angle) * half
        shade = int(np.clip(value + rng.normal(0, 18), 0, 255))
        for ox in (-N, 0, N):
            for oy in (-N, 0, N):
                draw.line([(x - dx + ox, y - dy + oy), (x + dx + ox, y + dy + oy)],
                          fill=(shade, alpha), width=width)
    return layer


def lowpass(cutoff):
    fy = np.fft.fftfreq(N)[:, None]
    fx = np.fft.fftfreq(N)[None, :]
    F = np.fft.fft2(rng.standard_normal((N, N)))
    out = np.real(np.fft.ifft2(F * np.exp(-((fx ** 2 + fy ** 2) / cutoff ** 2))))
    return out / out.std()


def tufts(count, value, alpha):
    """Soft fibre clusters: a few short curved strokes sharing a centre and a lean, like brushed pile."""
    layer = Image.new("LA", (N, N), (0, 0))
    draw = ImageDraw.Draw(layer)
    for _ in range(count):
        cx, cy = rng.uniform(0, N, 2)
        lean = rng.uniform(0, 2 * np.pi)
        shade = int(np.clip(value + rng.normal(0, 14), 0, 255))
        for _ in range(rng.integers(5, 10)):
            x, y = cx + rng.normal(0, 3), cy + rng.normal(0, 3)
            angle, bend, length = lean + rng.normal(0, 0.5), rng.normal(0, 0.35), rng.uniform(4, 11)
            points = []
            for t in np.linspace(0, 1, 5):
                a = angle + bend * t
                points.append((x + np.cos(a) * length * t, y + np.sin(a) * length * t))
            for ox in (-N, 0, N):
                for oy in (-N, 0, N):
                    draw.line([(px + ox, py + oy) for px, py in points], fill=(shade, alpha), width=2)
    return layer


base = Image.new("L", (N, N), 128)
for layer in (fibres(14000, (3, 8), 1, 95, 40),     # faint dark fibres in the nap
              fibres(12000, (3, 8), 1, 170, 40),    # faint light fibre tips
              tufts(900, 100, 45),                  # shaded clusters
              tufts(900, 165, 50)):                 # lit clusters: the soft pile
    base.paste(layer.convert("L"), (0, 0), layer.getchannel("A"))
# Blur so strokes read as fuzz, not pen lines (wrap-safe: blur a 3x3 tiling, keep the centre).
tiled = Image.new("L", (N * 3, N * 3))
for ix in range(3):
    for iy in range(3):
        tiled.paste(base, (ix * N, iy * N))
nap = np.asarray(tiled.filter(ImageFilter.GaussianBlur(1.1)).crop((N, N, 2 * N, 2 * N)), dtype=float) / 255
nap = (nap - nap.mean()) / nap.std()

# Mostly soft cloudy tone with the pile on top, at low contrast: soft fleece, not felt or carpet.
grey = 0.75 * nap + 0.55 * lowpass(0.02) + 0.3 * lowpass(0.006)
grey = (grey - grey.mean()) / grey.std() * 0.075 + 0.5   # mean mid-grey, gentle contrast
grey = np.clip(grey, 0, 1)
Image.fromarray((grey * 255).round().astype(np.uint8), "L").save(out_tile, optimize=True)


def soft_light(b, s):
    return np.where(s <= 0.5, b - (1 - 2 * s) * b * (1 - b), b + (2 * s - 1) * (np.sqrt(b) - b))


# Preview at the app's opacity on the recorder (moss) and player (sage) panels, 2x2 tiles to show seams.
tile2 = np.tile(grey, (2, 2))
rows = []
for colour in ("5E7766", "B7C4AE"):
    b = np.ones(tile2.shape + (3,)) * np.array([int(colour[i:i + 2], 16) / 255 for i in (0, 2, 4)])
    rows.append(b + (soft_light(b, tile2[..., None]) - b) * 0.8)
preview = np.concatenate(rows, axis=1)
Image.fromarray((preview * 255).astype(np.uint8), "RGB").save(out_preview)
Image.fromarray((preview[:200, :420] * 255).astype(np.uint8), "RGB").resize((840, 400), Image.NEAREST).save(
    out_preview.replace(".png", "-crop.png"))
print("ok", round(grey.mean(), 3), round(grey.std(), 3))
