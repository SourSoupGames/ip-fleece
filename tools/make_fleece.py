"""Generates Recorder/Resources/fleece@2x.png, the seamless fleece texture tile.

Usage: python tools/make_fleece.py Recorder/Resources/fleece@2x.png preview.png
Needs numpy and Pillow. The seed is fixed, so the output is reproducible.
"""
import sys
import numpy as np
from PIL import Image

out_tile, out_preview = sys.argv[1], sys.argv[2]
N = 512
rng = np.random.default_rng(20261201)
fy = np.fft.fftfreq(N)[:, None]
fx = np.fft.fftfreq(N)[None, :]

def lowpass(cutoff):
    """Soft cloudy variation with no edges."""
    F = np.fft.fft2(rng.standard_normal((N, N)))
    r = np.sqrt(fx ** 2 + fy ** 2)
    out = np.real(np.fft.ifft2(F * np.exp(-(r / cutoff) ** 2)))
    return out / out.std()

def band(lo, hi, stretch=1.0):
    """Band-limited noise. Filtering in the frequency domain keeps it periodic, so it tiles seamlessly."""
    F = np.fft.fft2(rng.standard_normal((N, N)))
    r = np.sqrt((fx * stretch) ** 2 + fy ** 2)
    centre, width = (lo + hi) / 2, (hi - lo) / 2
    out = np.real(np.fft.ifft2(F * np.exp(-((r - centre) / width) ** 2)))
    return out / out.std()

fuzz = band(0.25, 0.5)            # the fine matte nap
fibres = band(0.12, 0.3, 0.6)     # small fibre clusters, slightly directional
tone = lowpass(0.012)             # soft cloudy tone, no visible blotches
t = 0.7 * fuzz + 0.3 * fibres + 0.22 * tone
t = np.tanh(t / 2.0)
grey = np.clip(0.5 + 0.42 * t, 0, 1)   # mean 0.5: neutral under soft light
Image.fromarray((grey * 255).round().astype(np.uint8), "L").save(out_tile, optimize=True)

def soft_light(base, blend):
    return np.where(blend <= 0.5, base - (1 - 2 * blend) * base * (1 - base),
                    base + (2 * blend - 1) * (np.sqrt(base) - base))

# Preview: 2x2 tiles (to spot seams) on the Daylight and Nightfall panel colours, at the app's opacity.
tiled = np.tile(grey, (2, 2))
rows = []
for hexcolour in ("556D5D", "ADBBA4"):
    base = np.array([int(hexcolour[i:i + 2], 16) / 255 for i in (0, 2, 4)])
    canvas = np.ones(tiled.shape + (3,)) * base
    mixed = soft_light(canvas, tiled[..., None])
    rows.append(canvas + (mixed - canvas) * 0.55)
preview = np.concatenate(rows, axis=1)
Image.fromarray((np.clip(preview, 0, 1) * 255).astype(np.uint8), "RGB").save(out_preview)
# Actual-size crop (one Daylight tile region at 1 px per device pixel).
Image.fromarray((np.clip(preview[:600, :600], 0, 1) * 255).astype(np.uint8), "RGB").save(out_preview.replace(".png", "-crop.png"))
print("ok", grey.mean().round(3), grey.std().round(3))
