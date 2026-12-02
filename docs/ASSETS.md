# Artwork for Fleece

Everything in `Recorder/Resources/` is loaded by name. Anything missing is simply not shown (titles
fall back to rounded text).

| File | What | Made by |
|---|---|---|
| `gnome-01@3x.png` … `gnome-27@3x.png` | The 27 gnome drawings, white ink on transparent, tinted in the app. All cropped to one shared box so they keep the same scale. | `python tools/import_art.py` from `Fleece-design/gnomes/` |
| `title-fleece@3x.png`, `title-your-sounds@3x.png` | The handwritten headings, white ink, tinted in the app. | `python tools/import_art.py` from `Fleece-design/logos/` |
| `fleece@3x.png` | The seamless fleece texture tile (mid-grey, used under soft light). | `python tools/make_fleece.py Recorder/Resources/fleece@3x.png preview.png` |

Re-run the script after changing the source SVGs; the originals are never modified.

Still not wired up:

- **App icon**: 1024 × 1024 PNG, no transparency.

Never bundle anything from `Fleece-design/environment/` or `Fleece-design/references/`: those are
style references (some are stock images). Plants are drawn in code in their line style.

The long-take recorder garden uses two transparent 3× foliage banks
(`recorder-bank-left` and `recorder-bank-right`), based on the approved botanical mockup.
The gnome artwork is unchanged. The shoots are drawn by `GardenView` and reveal with the active-take timer,
so the plants remain still when a take is paused. The neutral, tileable short-pile fleece texture is
regenerated with `tools/make_fleece.py`; the tint and padded contour lighting are applied in the app.
