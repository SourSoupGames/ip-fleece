"""Converts the supplied ink SVGs in Fleece-design/ into transparent @3x PNGs in Recorder/Resources/.

Usage: python tools/import_art.py
Needs numpy and Pillow. The SVGs are left untouched.

Every file is plain filled polygons (M/L/Z, even-odd) in one ink colour, in up to three opacity
layers, so a small rasteriser is enough; no SVG library. Each is drawn 4x oversized and scaled down
for smooth edges. The output is white ink with the drawing's opacity in alpha, so the app tints it
(template rendering) for light or dark backgrounds.

Gnomes are all cropped to the same box (the union of their drawings), so shown at one size they keep
a consistent scale and ground line. Titles are cropped to their own drawing.
"""
import glob
import os
import re

import numpy as np
from PIL import Image, ImageDraw

SUPERSAMPLE = 4
OUT = "Recorder/Resources"


def render(path, scale):
    """Alpha coverage (0..1 float array) of the SVG at `scale` pixels per SVG unit."""
    text = open(path, encoding="utf-8").read()
    _, _, vw, vh = (float(v) for v in re.search(r'viewBox="([^"]*)"', text).group(1).split())
    s = scale * SUPERSAMPLE
    w, h = int(round(vw * s)), int(round(vh * s))
    alpha = np.zeros((h, w), dtype=np.float32)
    for match in re.finditer(r"<path([^>]*)>", text):
        attrs = match.group(1)
        opacity = re.search(r'(?:fill-)?opacity="([\d.]+)"', attrs)
        opacity = float(opacity.group(1)) if opacity else 1.0
        data = re.search(r'\sd="([^"]*)"', attrs).group(1)
        mask = np.zeros((h, w), dtype=bool)
        for sub in re.split(r"[Mm]", data):
            nums = [float(n) for n in re.findall(r"-?\d+(?:\.\d+)?", sub)]
            points = [(nums[i] * s, nums[i + 1] * s) for i in range(0, len(nums) - 1, 2)]
            if len(points) < 3:
                continue
            xs, ys = [p[0] for p in points], [p[1] for p in points]
            x0, y0 = max(int(min(xs)) - 1, 0), max(int(min(ys)) - 1, 0)
            x1, y1 = min(int(max(xs)) + 2, w), min(int(max(ys)) + 2, h)
            if x1 <= x0 or y1 <= y0:
                continue
            layer = Image.new("1", (x1 - x0, y1 - y0), 0)
            ImageDraw.Draw(layer).polygon([(x - x0, y - y0) for x, y in points], fill=1)
            mask[y0:y1, x0:x1] ^= np.asarray(layer, dtype=bool)  # even-odd
        # Layers stack like paint: source-over with the path's opacity.
        alpha = alpha + mask * opacity * (1 - alpha)
    return alpha


def downsample(alpha):
    h, w = alpha.shape
    h, w = h - h % SUPERSAMPLE, w - w % SUPERSAMPLE
    a = alpha[:h, :w].reshape(h // SUPERSAMPLE, SUPERSAMPLE, w // SUPERSAMPLE, SUPERSAMPLE)
    return a.mean(axis=(1, 3))


def bbox(alpha, pad):
    ys, xs = np.nonzero(alpha > 0.02)
    h, w = alpha.shape
    return max(xs.min() - pad, 0), max(ys.min() - pad, 0), min(xs.max() + pad + 1, w), min(ys.max() + pad + 1, h)


def save(alpha, name):
    rgba = np.zeros(alpha.shape + (4,), dtype=np.uint8)
    rgba[..., :3] = 255
    rgba[..., 3] = np.clip(alpha * 255 + 0.5, 0, 255).astype(np.uint8)
    Image.fromarray(rgba, "RGBA").save(os.path.join(OUT, name), optimize=True)


# Gnomes: shown up to about 300 pt tall, so 512 units -> 900 px (300 pt at @3x).
gnomes = sorted(glob.glob("Fleece-design/gnomes/gnome-*.svg"))
assert len(gnomes) == 27, len(gnomes)
rendered = [downsample(render(path, 900 / 512)) for path in gnomes]
boxes = [bbox(a, 6) for a in rendered]
union = (min(b[0] for b in boxes), min(b[1] for b in boxes), max(b[2] for b in boxes), max(b[3] for b in boxes))
for path, alpha in zip(gnomes, rendered):
    name = os.path.basename(path).replace(".svg", "@3x.png")
    save(alpha[union[1]:union[3], union[0]:union[2]], name)
    print(name, union)

# Titles: about 1500 px wide is ample for a ~180 pt heading at @3x.
for source, name in (("Fleece-design/logos/handwritten-title.svg", "title-fleece@3x.png"),
                     ("Fleece-design/logos/your-sounds.svg", "title-your-sounds@3x.png")):
    vw = float(re.search(r'viewBox="[\d.]+ [\d.]+ ([\d.]+)', open(source, encoding="utf-8").read()).group(1))
    alpha = downsample(render(source, 1500 / vw))
    x0, y0, x1, y1 = bbox(alpha, 4)
    save(alpha[y0:y1, x0:x1], name)
    print(name, (x1 - x0, y1 - y0))
