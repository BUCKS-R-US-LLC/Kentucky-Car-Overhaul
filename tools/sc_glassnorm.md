# sc_glassnorm.py — SCKCO window recolour

Gives every SCKCO window one colour and one style, with smooth antialiased pane edges. Frames, gaskets and meshes stay as authored; masks only get their window zones fitted to the glass.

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
- **Edges.** Pane outlines are smoothed and antialiased over one texel, so stair-steps from the old art or the mask zones don't show. Corners get a radius of about 2 px at 2048. Each pane is smoothed on its own, so pillars between neighbouring panes stay.
- **Borders and dark areas.** Original border lines are never changed. Within 12 texels (at 1024) of a pane's edge, the new colour is applied only as far as the original is as blue as the pane's interior, so where the painted glass fades into a grey or black border the new colour fades out with it. Texels clearly darker than the pane's interior are left exactly as painted: near the edge under 75% of its median brightness, anywhere in the pane under 50% (dividers, bars, black-out areas). Holes in a pane that are black in most skins are never filled. A pane that is dark all over (old dark-navy glass) has no dark areas of its own and is recoloured.
- **Streaks.** Streaks, wiper marks, pinholes and old lighter centres inside a pane are painted over, whatever their size, as long as they lie wholly in a window zone or on window UVs.
- **Kept detail.** Masks listed in `KEEP_DETAIL` keep the fine detail of one zone on top of the new colour (the Taurus rear defroster grid).
- **Alpha.** Glass alpha is set to 255, because the glass shader mixes the paint colour into anything below that.

## What counts as glass

A texel is glass when both of these hold:

- Most skins sharing its `textureMask` paint it glass-blue: hue 90–125, from dark navy to pale periwinkle. Saturation must be ≥ 40, and ≥ 60 for dark texels (value < 70). Paint changes from skin to skin but glass doesn't, so blue paint is left alone, and the saturation floor keeps grey gaskets out. Specks under 64 texels (at 1024) and strips under about 6 texels across are dropped and keep their authored colour, e.g. the Ranger's edge-on side window faces.
- It lies in a window zone of the mask, or on a window mesh's UVs that no other mesh uses (meshes named Window, Windshield or the misspelt Winshield). The UVs are read from the FBX in `models_X`; this catches inside faces and middle/cargo windows that have no zone.

In a mask zone only mid/light blue (value ≥ 45) counts, because zones also cover dark navy trim, unless the glass mesh samples the texel. On window-mesh UVs dark navy (value ≥ 20) counts too. A glass-mesh UV island that is mostly glass takes in the rest of its glass-blue texels, so a window with half-dark old art comes out whole; grey or black borders on it are not glass-blue and stay as painted.

The new colour is blended in by each pane's smoothed coverage: fully inside, fading to nothing over one texel at the edge.

## Mask size

A mask larger than its skins (e.g. 4096 for 1024 skins) is brought down to the skins' size on its first pass, taking the most common colour in each block. A normal resize would blend zone colours into ones the shader doesn't recognise. At matching sizes the zone edge and the painted glass edge line up texel for texel, and the mask takes 16× less memory.

## Mask zone edges

The glass shaders pick out window zones by exact mask colour (within about 2.5 levels) and use them for reflections, cracks and hiding a removed window, so a stepped or off-colour zone shows in-game even over smooth glass. Body and matte shaders ignore window zones for reflection. For each pane that is at least 10% one window zone:

- **Off colours.** Near-miss window zone colours (e.g. 130,0,130 for 128,0,128) are snapped to the exact colour. They used to fail the shader's match and show as dark specks.
- **Pane texels in no part** (none of the 27 shader zone colours) join the pane's zone, however far from the edge.
- **Edge growth.** The zone grows up to three texels past the glass edge onto texels the glass mesh samples, so the half-texel band a filtered lookup blends at the edge stays off the visible glass. Texels the frame also samples join only if they are already painted mid/light glass blue; the third ring only takes glass-only texels.
- **Trimming.** A sliver of zone outside the pane is cut back only off the glass and only within 2 texels (at 1024) of it. Zones that deliberately run onto the frame, and every non-window zone, are left alone.

A mask is binary, so a slanted edge is still a line of whole texels.

## Re-running

- **One pass per skin and mask.** Each is processed once. A second pass would grow the smoothed panes.
- **Manifest.** What the tool writes is recorded by hash in `tools/.glassnorm_manifest.json`. Skins and masks that still match their record are skipped (`DONE` in the log).
- **Redoing a skin or mask.** Restore it from git, then run again. Restore a mask together with all its skins.
- **Commit the manifest** with the textures, so the check also works on other machines.
