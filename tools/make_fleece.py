"""Generates Recorder/Resources/fleece@3x.png, the seamless polar-fleece texture tile.

Usage: python tools/make_fleece.py Recorder/Resources/fleece@3x.png preview.png
Needs numpy and Pillow. The seed is fixed, so the output is reproducible.

Modelled on the material swatch in Fleece-design/new-mockups/2.png: a dense pile of tiny curled fibres,
each a lit curl with a soft shadow under it, gathered into gentle clumps, with fine stray fibres in
between. Blurred a little so it's soft and matte, never felt, carpet or noise. Everything is drawn with
wrap-around so the tile repeats without seams. The tile is mid-grey on average, so under soft light it
adds texture without shifting the panel colour. It's saved at @3x so one texture pixel is one screen
pixel on the iPhone: sharp, never upscaled.
"""
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

out_tile, out_preview = sys.argv[1], sys.argv[2]
N = 512
rng = np.random.default_rng(20261202)


def lowpass(cutoff):
    fy = np.fft.fftfreq(N)[:, None]
    fx = np.fft.fftfreq(N)[None, :]
    F = np.fft.fft2(rng.standard_normal((N, N)))
    out = np.real(np.fft.ifft2(F * np.exp(-((fx ** 2 + fy ** 2) / cutoff ** 2))))
    return out / out.std()


def wrapped_line(draw, points, fill, width):
    for ox in (-N, 0, N):
        for oy in (-N, 0, N):
            draw.line([(x + ox, y + oy) for x, y in points], fill=fill, width=width, joint="curve")


# Where the pile bunches up (brighter, denser curls) and where it parts (darker gaps).
clumps = lowpass(0.035)

layer = Image.new("L", (N, N), 118)
draw = ImageDraw.Draw(layer)
# Fine stray fibres underneath.
for _ in range(9000):
    x, y = rng.uniform(0, N, 2)
    a = rng.uniform(0, np.pi)
    half = rng.uniform(2, 5)
    shade = int(np.clip(118 + rng.normal(0, 22), 0, 255))
    wrapped_line(draw, [(x - np.cos(a) * half, y - np.sin(a) * half), (x + np.cos(a) * half, y + np.sin(a) * half)],
                 shade, 1)
# The curls: a shadow arc, then the lit arc a pixel up and left, so each reads as a raised fibre.
for _ in range(19000):
    x, y = rng.uniform(0, N, 2)
    clump = clumps[int(y) % N, int(x) % N]
    if rng.uniform() > 0.6 + 0.1 * np.tanh(clump):
        continue
    radius = rng.uniform(2.8, 6.5)
    start = rng.uniform(0, 2 * np.pi)
    sweep = rng.uniform(2.0, 4.6) * rng.choice((-1, 1))
    t = np.linspace(0, 1, 9)
    angles = start + sweep * t
    r = radius * (1 - 0.35 * t)  # curls tighten towards the end
    curl = [(x + np.cos(a) * rr, y + np.sin(a) * rr) for a, rr in zip(angles, r)]
    lit = int(np.clip(150 + 10 * clump + rng.normal(0, 16), 0, 255))
    wrapped_line(draw, [(px + 0.9, py + 1.3) for px, py in curl], int(lit * 0.55), 2)
    wrapped_line(draw, curl, lit, 2)

# Soften (wrap-safe: blur a 3x3 tiling, keep the centre).
tiled = Image.new("L", (N * 3, N * 3))
for ix in range(3):
    for iy in range(3):
        tiled.paste(layer, (ix * N, iy * N))
pile = np.asarray(tiled.filter(ImageFilter.GaussianBlur(0.75)).crop((N, N, 2 * N, 2 * N)), dtype=float) / 255
pile = (pile - pile.mean()) / pile.std()

# The pile on top of gentle tonal variation: soft and matte, low contrast.
grey = pile + 0.12 * clumps + 0.12 * lowpass(0.008)
grey = (grey - grey.mean()) / grey.std() * 0.1 + 0.5
grey = np.clip(grey, 0, 1)
Image.fromarray((grey * 255).round().astype(np.uint8), "L").save(out_tile, optimize=True)


def soft_light(b, s):
    return np.where(s <= 0.5, b - (1 - 2 * s) * b * (1 - b), b + (2 * s - 1) * (np.sqrt(b) - b))


# Preview at the app's opacity on the recorder (moss) and player (sage) panels, 2x2 tiles to show seams.
tile2 = np.tile(grey, (2, 2))
rows = []
for colour in ("6E8673", "B7C4AE"):
    b = np.ones(tile2.shape + (3,)) * np.array([int(colour[i:i + 2], 16) / 255 for i in (0, 2, 4)])
    rows.append(b + (soft_light(b, tile2[..., None]) - b) * 0.85)
preview = np.concatenate(rows, axis=1)
Image.fromarray((preview * 255).astype(np.uint8), "RGB").save(out_preview)
Image.fromarray((preview[:200, :420] * 255).astype(np.uint8), "RGB").resize((840, 400), Image.NEAREST).save(
    out_preview.replace(".png", "-crop.png"))
print("ok", round(grey.mean(), 3), round(grey.std(), 3))
