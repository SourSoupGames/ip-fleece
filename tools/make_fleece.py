"""Bake the short brushed polar-fleece pile used by the waveform canvas.

Usage: python tools/make_fleece.py Recorder/Resources/fleece@3x.png preview.png
Requires NumPy and Pillow. The first file is a neutral repeating soft-light texture;
the optional preview shows it over moss and sage. Broad lighting belongs to SwiftUI.
"""
import sys

import numpy as np
from PIL import Image

N = 512
RNG = np.random.default_rng(20261202)
FY = np.fft.fftfreq(N)[:, None]
FX = np.fft.fftfreq(N)[None, :]


def band(x_radius, y_radius, angle, floor):
    """A periodic band of short, loosely aligned polyester fibres."""
    x = FX * np.cos(angle) + FY * np.sin(angle)
    y = -FX * np.sin(angle) + FY * np.cos(angle)
    envelope = np.exp(-(x / x_radius) ** 2 - (y / y_radius) ** 2)
    highpass = 1 - np.exp(-((FX**2 + FY**2) / floor**2))
    field = np.fft.ifft2(np.fft.fft2(RNG.standard_normal((N, N))) * envelope * highpass).real
    return field / field.std()


# Several softly crossing directions; no individual curl outlines, looped yarn, or long strands.
nap = (
    0.55 * band(0.25, 0.48, -0.85, 0.09)
    + 0.31 * band(0.24, 0.49, 0.9, 0.07)
    + 0.24 * band(0.32, 0.38, 0.2, 0.1)
)
clumps = band(0.08, 0.1, 0.25, 0.024)
underlay = band(0.14, 0.17, -0.3, 0.048)
tufts = band(0.15, 0.21, 0.6, 0.043)
# Soft islands of compressed/lifted pile: gently lit on one edge and shadowed on the
# other. The short fibres bunch together here rather than reading as a layer of white noise.
raised = np.tanh(0.9 * tufts + 0.36 * clumps)
edge = raised - np.roll(raised, (2, 1), (0, 1))
microrelief = 0.68 * edge + 0.38 * raised
texture = (0.59 * nap * (1 + 0.26 * np.tanh(clumps))
           + 0.42 * underlay + 0.86 * microrelief + 0.12 * clumps)
texture -= texture.mean()
grey = np.clip(0.5 + 0.091 * texture / texture.std(), 0, 1)
Image.fromarray(np.uint8(np.rint(255 * grey)), 'L').save(sys.argv[1], optimize=True)

if len(sys.argv) > 2:
    previews = []
    for colour in ('6D846E', 'C4CFB9'):
        base = np.array([int(colour[i:i+2], 16) / 255 for i in (0, 2, 4)])
        g = grey[..., None]
        mixed = np.where(g <= 0.5, base - (1 - 2 * g) * base * (1 - base),
                         base + (2 * g - 1) * (np.sqrt(base) - base))
        previews.append(base + (mixed - base) * 0.84)
    Image.fromarray(np.uint8(np.rint(np.concatenate(previews, axis=1) * 255)), 'RGB').save(sys.argv[2])
