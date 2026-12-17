# sc_glassnorm.py — SCKCO window recolour

Gives every SCKCO window one colour and one style. Only colour changes: pane shapes, frames, gaskets, masks and meshes stay as authored.

## Usage

From the repo root, on the original textures:

```
python -m pip install opencv-python numpy
python tools\sc_glassnorm.py Contents\mods\SCKCO\42.0\media > glassnorm.log
```

| Flag | Effect |
|---|---|
| `--dry` | Report only, write nothing |
| `--only SUBSTR` | Only skins whose path contains `SUBSTR` |

A full run takes about 3 minutes.

## Style

| Part | RGB |
|---|---|
| Pane edge (halo) | 40, 62, 88 |
| Pane body | 60, 87, 116 |
| Pane centre | 72, 101, 131 |

- **Shading.** The halo is 6 px wide at 2048 and scales with texture size. The centre lift starts at 35% of pane depth.
- **Streaks.** Streaks, wiper marks and pinholes inside a pane are painted over.
- **Kept detail.** Masks listed in `KEEP_DETAIL` keep the fine detail of one zone on top of the new colour (the Taurus rear defroster grid).
- **Alpha.** Glass alpha is set to 255, because the glass shader mixes the paint colour into anything below that.

## What counts as glass

A texel is glass when both of these hold:

- Most skins sharing its `textureMask` paint it glass-blue (hue 90–125, saturation ≥ 60). Paint changes from skin to skin but glass doesn't, so blue paint is left alone, and the saturation floor keeps grey gaskets out.
- It lies in a window zone of the mask, or on a window mesh's UVs that no other mesh uses. The UVs are read from the FBX in `models_X`; this catches inside faces and middle/cargo windows that have no zone.

In a mask zone only mid/light blue (value ≥ 45) counts, because zones also cover dark navy trim. On window-mesh UVs dark navy (value ≥ 20) counts too.

The new colour is blended in fully inside the pane. Along the pane border it is blended only as much as the original texel was glass-blue, so the authored antialiased edge carries over and no new stair-steps appear. Any stair-steps already in the original art stay.

## Re-running

- **One pass per skin.** Each skin is recoloured once. A second pass would widen the blended borders.
- **Manifest.** What the tool writes is recorded by hash in `tools/.glassnorm_manifest.json`. Skins that still match their record are skipped (`DONE` in the log).
- **Redoing a skin.** Restore it from git, then run again.
- **Commit the manifest** with the textures, so the check also works on other machines.
