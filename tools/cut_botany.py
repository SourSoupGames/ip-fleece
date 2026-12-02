"""Cuts the botanical sprites out of the user's asset sheet into Recorder/Resources/botany-*@3x.png.

Usage: python tools/cut_botany.py fleece-design/new-mockups/assets.png Recorder/Resources preview.png
Needs numpy, scipy and Pillow.

Each sprite is one connected shape on the sheet, picked by a point inside it, so neighbours never leak
in. The faint coloured halo around the drawings (alpha under ~20%) is dropped. Leaves are turned so the
stem is on the left and the tip points right, ready to be placed along a vine. Everything is saved at
@3x: one sheet pixel per screen pixel, and the app draws them at explicit sizes anyway.
"""
import os
import sys

import numpy as np
from PIL import Image
from scipy import ndimage

sheet_path, out_dir, preview_path = sys.argv[1:4]
sheet = Image.open(sheet_path).convert("RGBA")
pixels = np.array(sheet)
pixels[pixels[..., 3] < 48] = 0
labels, _ = ndimage.label(ndimage.binary_dilation(pixels[..., 3] > 40, iterations=6))

# name: (points inside the shape (x, y), leaf base and tip (x, y) or None)
SPRITES = {
    "leaf-sage": ([(150, 880)], ((108, 912), (196, 846))),
    "leaf-round": ([(305, 880)], ((270, 912), (352, 850))),
    "leaf-gold": ([(628, 882)], ((590, 910), (668, 856))),
    "leaf-rust": ([(788, 884)], ((748, 912), (830, 858))),
    "leaf-oak": ([(948, 876)], ((905, 918), (992, 838))),
    "sprout": ([(470, 880)], None),
    "flower-white": ([(185, 758)], None),
    "flower-yellow": ([(341, 761)], None),
    "flower-red": ([(502, 762)], None),
    "flower-tulip": ([(641, 766)], None),
    "berries-yellow": ([(789, 765)], None),
    "berries-red": ([(932, 763)], None),
    "mushroom-big": ([(134, 1006)], None),
    "mushroom-orange": ([(318, 1012)], None),
    "mushroom-pair": ([(473, 1002)], None),
    "mushroom-yellow": ([(650, 1010)], None),
    "mushroom-red": ([(822, 1012)], None),
    "mushroom-tan": ([(990, 1008)], None),
    "grass-small": ([(110, 1149)], None),
    "grass-mid": ([(258, 1146), (206, 1162)], None),
    "grass-wide": ([(415, 1143)], None),
    "grass-tall": ([(567, 1145)], None),
    "sprig": ([(712, 1151)], None),
    "grass-moss": ([(914, 1138)], None),
    "moss-big": ([(130, 1290)], None),
    "moss-small": ([(300, 1302)], None),
    "pebbles": ([(426, 1304), (492, 1320)], None),
}

previews = []
for name, (points, leaf) in SPRITES.items():
    ids = set()
    for x, y in points:
        # The shape under the point, or the nearest one within 25 px (grass has gaps between blades).
        window = labels[y - 25:y + 26, x - 25:x + 26]
        found = window[window > 0]
        assert found.size, f"{name}: no shape near {(x, y)}"
        ids.add(labels[y, x] or np.bincount(found).argmax())
    mask = np.isin(labels, list(ids))
    sprite = pixels.copy()
    sprite[~mask] = 0
    image = Image.fromarray(sprite, "RGBA")
    if leaf:
        (bx, by), (tx, ty) = leaf
        # Turn about the base so base -> tip points along +x (PIL rotates anticlockwise).
        angle = np.degrees(np.arctan2(-(ty - by), tx - bx))
        image = image.rotate(-angle, resample=Image.BICUBIC, center=(bx, by))
    box = image.getbbox()
    image = image.crop(box)
    image.save(os.path.join(out_dir, f"botany-{name}@3x.png"), optimize=True)
    previews.append(image)
    print(name, image.size)

# Preview on the Library forest and the full-bloom butter yellow.
width = sum(p.width + 10 for p in previews)
height = max(p.height for p in previews) + 10
preview = Image.new("RGBA", (width, height * 2), (0, 0, 0, 255))
preview.paste((41, 59, 53, 255), (0, 0, width, height))
preview.paste((231, 213, 141, 255), (0, height, width, height * 2))
x = 5
for p in previews:
    preview.alpha_composite(p, (x, 5))
    preview.alpha_composite(p, (x, height + 5))
    x += p.width + 10
preview.convert("RGB").save(preview_path)
