"""Generates Recorder/Resources/fleece@3x.png, the seamless polar-fleece texture tile.

Usage: python tools/make_fleece.py Recorder/Resources/fleece@3x.png preview.png
Needs numpy and Pillow. The seed is fixed, so the output is reproducible.

The nap is built from thousands of short light and dark fibre strokes at random angles (a heathered
fleece), drawn with wrap-around so the tile repeats without seams, over soft cloudy tone. The tile is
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


base = Image.new("L", (N, N), 128)
for layer in (fibres(26000, (3, 9), 1, 70, 70),     # dark fibres in the nap
              fibres(22000, (3, 10), 1, 205, 75),   # light fibre tips: the heathered sparkle
              fibres(5000, (5, 14), 2, 150, 35)):   # a few softer, longer clumps
    base.paste(layer.convert("L"), (0, 0), layer.getchannel("A"))
# A breath of blur so strokes read as fuzz, not pen lines (wrap-safe: blur a 3x3 tiling, keep the centre).
tiled = Image.new("L", (N * 3, N * 3))
for ix in range(3):
    for iy in range(3):
        tiled.paste(base, (ix * N, iy * N))
nap = np.asarray(tiled.filter(ImageFilter.GaussianBlur(0.55)).crop((N, N, 2 * N, 2 * N)), dtype=float) / 255

grey = nap + 0.008 * lowpass(0.012)
grey = (grey - grey.mean()) / grey.std() * 0.17 + 0.5   # mean mid-grey, firm contrast
grey = np.clip(grey, 0, 1)
Image.fromarray((grey * 255).round().astype(np.uint8), "L").save(out_tile, optimize=True)


def soft_light(b, s):
    return np.where(s <= 0.5, b - (1 - 2 * s) * b * (1 - b), b + (2 * s - 1) * (np.sqrt(b) - b))


# Preview at the app's opacity on the recorder (moss) and player (sage) panels, 2x2 tiles to show seams.
tile2 = np.tile(grey, (2, 2))
rows = []
for colour in ("5E7766", "B7C4AE"):
    b = np.ones(tile2.shape + (3,)) * np.array([int(colour[i:i + 2], 16) / 255 for i in (0, 2, 4)])
    rows.append(b + (soft_light(b, tile2[..., None]) - b) * 0.9)
preview = np.concatenate(rows, axis=1)
Image.fromarray((preview * 255).astype(np.uint8), "RGB").save(out_preview)
Image.fromarray((preview[:200, :420] * 255).astype(np.uint8), "RGB").resize((840, 400), Image.NEAREST).save(
    out_preview.replace(".png", "-crop.png"))
print("ok", round(grey.mean(), 3), round(grey.std(), 3))
