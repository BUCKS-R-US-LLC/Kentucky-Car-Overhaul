# sc_glassnorm.py — SCKCO window glass normalizer

Repaints the glass in every SCKCO vehicle skin to a single standard and corrects each
`textureMask` so all of a window's glass is covered by that window's zone.

## Usage

Run from the repo root:

```
python -m pip install opencv-python numpy
python tools\sc_glassnorm.py Contents\mods\SCKCO\42.0\media > glassnorm.log
```

| Flag | Effect |
|---|---|
| `--dry` | Report only, write nothing |
| `--only SUBSTR` | Only skins whose path contains `SUBSTR` (also narrows the skins that vote on pane location) |
| `--keepmasks` | Skip the mask correction, leave every mask untouched |

A full run takes about 4 minutes. It is safe to re-run on already processed textures and masks.

## Glass standard

| Part | RGB |
|---|---|
| Pane edge (halo) | 40, 62, 88 |
| Pane body (K10 reference) | 60, 87, 116 |
| Pane centre | 72, 101, 131 |

- Halo width is 6 px at 2048 and scales with texture size; the centre lift starts at 35% of pane depth.
- No baked streaks or wiper marks. Decals and lettering on glass are kept.
- Glass alpha is forced to 255. `sckco_vehicle_glass` mixes the paint hue in by `1 - tex.a`, so glass below 255 picked up each skin's paint colour.

## Defroster grids

`DEFROSTERS` in the script maps a mask to a greyscale multiplier PNG in `tools/`:

```python
DEFROSTERS = {
    "Vehicles/Taurus86/Vehicle_FordTaurus86_mask": "defrost_Taurus86.png",
}
```

- In the PNG, 255 leaves the texel untouched and darker values darken it.
- The PNG is laid out at the skin's UV layout and is applied only on detected pane.
- It is applied after the repaint, so a re-run redraws the grid.
- `defrost_Taurus86.png` was lifted from the original Taurus skins: the median, across all 7 skins, of each texel's luminance against a horizontal 11 px blur of the rear windshield.

## How it works

1. **Mask correction** (skipped with `--keepmasks`).
   - Reads each window mesh's UVs from its FBX in `models_X`. Wreck meshes are skipped; they share the intact UVs.
   - Window texels painted glass-blue in most of that mask's skins, used by no other mesh and outside every window zone, get the zone the rest of that window already uses.
   - Windows with no shader slot (middle/cargo windows, e.g. Cherokee, Suburban, Explorer, Voyager, Country Squire) get `#20A0E0` fixed glass. Some of these were previously black, which the glass shader reads as the roof zone.
2. **Pane detection.** A texel counts as pane only where most skins sharing the mask paint it glass-blue. Glass sits on the same texels in every skin while paint changes, so blue paint, frames and gaskets inside a window zone are left alone.
3. **Repaint.**
   - Each pane is repainted per mask zone, so touching panes each get their own halo.
   - Bright paint or chrome bled into the zone right at the pane border is pulled to the halo colour.
4. **Defrosters.** Grids from `DEFROSTERS` are multiplied onto the repainted pane.

## Log lines

| Line | Meaning |
|---|---|
| `MASKFIX <mask> <mesh> +Npx -> zone (r,g,b)` | Texels added to a window zone in that mask |
| `NOTGLASS <skin> mask island x,y,w,h=(...)` | A window zone that isn't glass in the skin; left untouched, see below |
| `OK <skin> px=N` | Glass texels repainted |
| `MISSING <mask>` | Vehicle has no usable mask (trailers, `nil`) |

## Shader facts this relies on

- Window zones in the mask: `00 80 80` WinRH, `80 80 00` WinRT, `80 00 80` WinLH, `00 00 80` WinLT, `80 00 00` WinT, `00 80 00` WinH. `#20A0E0` is fixed glass (reflection, never discarded).
- The glass shaders discard window-zone texels when the engine flags that zone uninstalled: `if (t4en > 0.5 && windowAlpha > 0.5) discard;`. Texels outside the zone stay visible.
- Body and matte shaders give glass no reflection.
- `sckco_vehicle_quarterglass` and `sckco_vehicle_pane_multiuv` are not used by any script.

## Known issues not fixed by the tool

- **Mask islands that aren't glass** (reported as `NOTGLASS`, same on every skin of the model). These should be set to white or the surrounding zone in the mask:
  - BMW 520i: underside and interior marked as rear windshield
  - GMC Jim: interior and seat parts
  - Caprice, Crown Vic 92, G30 vans, M880: small dark trim pieces
- **Possibly swapped zones.** On the M880 and Power Wagon masks, `FrontLeftWindow` uses WinRH and `FrontRightWindow` uses WinLH. The tool keeps the existing mapping. If the engine ties WindowFrontLeft to WinLH, opening one side hides glass on the other.
- **Window animation.** All 1290 window parts use `anim ClosedToOpen { animate = FALSE }`, though the meshes contain roll-down animations (e.g. `FrontLeftWindowClosing`). Untested whether `animate = TRUE` makes them slide instead of vanishing.
- **Rims outside the zone.** A paint rim outside the window zone (Power Wagon white dotted rim) is not cleaned.
