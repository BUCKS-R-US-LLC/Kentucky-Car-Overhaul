"""Recolour every SCKCO window to one glass style.

usage: python sc_glassnorm.py <media dir> [--dry] [--only SUBSTR]

Frames, gaskets and meshes are left as authored: each
pane's colour is replaced with the standard ramp (dark blue edge, mid blue body, lighter centre).
Pane outlines are smoothed and antialiased, so stair-stepped edges from the old art or the mask
zones don't show.

A texel is glass when most skins sharing its textureMask paint it glass-blue (paint changes per
skin, glass does not) and it lies in a window zone of the mask or on a window mesh's UVs.
Masks larger than their skins are brought down to the skins' size (most common colour per block),
and window zones are fitted to the glass, since the shader's reflections and removed-window cutout
follow the mask.
Each skin and mask is processed once: what it writes is recorded by hash in .glassnorm_manifest.json
next to this script, and a skin that still matches its record is skipped, because a second pass
would grow the smoothed panes. Restore a skin or mask from git to have it redone.
"""
import os, re, sys, glob
import numpy as np, cv2

# Every zone colour the vehicle shaders know (colZone1..27), 0-255 RGB. Texels outside all of them
# belong to no part.
ALL_ZONES = [(255, 0, 0), (0, 255, 0), (0, 255, 255), (255, 255, 0), (255, 0, 255), (0, 0, 255),
             (0, 128, 128), (128, 128, 0), (128, 0, 128), (0, 0, 128), (128, 0, 0), (0, 128, 0),
             (191, 0, 191), (0, 0, 191), (0, 191, 191), (191, 191, 0), (0, 0, 0), (64, 0, 0),
             (191, 0, 0), (0, 191, 0), (0, 64, 0), (128, 64, 0), (128, 191, 0), (191, 191, 191),
             (64, 64, 64), (255, 0, 128), (0, 255, 128)]
ZONES = [(0, 128, 128), (128, 128, 0), (128, 0, 128), (0, 0, 128), (128, 0, 0), (0, 128, 0), (32, 160, 224)]
EDGE = np.array([40, 62, 88], np.float32)      # RGB at the pane border
BODY = np.array([60, 87, 116], np.float32)     # pane body (K10 reference)
CENTER = np.array([72, 101, 131], np.float32)  # lifted centre
HALO_PX = 6.0        # halo width at 2048, scaled by texture width
CENTER_START = 0.35  # normalised depth where the centre lift begins
BLACK_V = 45         # max channel below which a texel counts as black (dividers, black-outs)
BORDER_DARK = 0.75   # an edge texel this much darker than its pane's interior counts as a border
FEATURE_DARK = 0.5   # anywhere in a pane: dark features (dividers, bars) kept as painted
BORDER_PX = 12.0     # at 1024: band inside a pane's edge where authored borders and fades are kept

# Zones whose fine detail is kept on top of the new colour (heater grids). mask -> zone index.
KEEP_DETAIL = {
    "Vehicles/Taurus86/Vehicle_FordTaurus86_mask": 6,
}

def find_tex(tex_root, rel):
    p = os.path.join(tex_root, rel.replace("\\", "/")) + ".png"
    if os.path.exists(p):
        return p
    d = os.path.dirname(p)
    if os.path.isdir(d):
        lo = p.lower()
        for f in os.listdir(d):
            if os.path.join(d, f).lower() == lo:
                return os.path.join(d, f)
    return None

def collect(media):
    pairs, mask_meshes, models, used = {}, {}, {}, []
    for f in glob.glob(os.path.join(media, "scripts", "**", "*.txt"), recursive=True):
        txt = open(f, encoding="utf-8", errors="replace").read()
        for m in re.finditer(r"^\s*model\s+(\w+)\s*\{([^{}]*)\}", txt, re.M):
            mesh = re.search(r"mesh\s*=\s*([^,\n]+)", m.group(2))
            sh = re.search(r"shader\s*=\s*([^,\s]+)", m.group(2))
            if mesh:
                models[m.group(1)] = (mesh.group(1).strip(), sh.group(1) if sh else "")
        for m in re.finditer(r"^\s*vehicle\s+(\w+)\s*\{", txt, re.M):
            i, depth = m.end(), 1
            while depth and i < len(txt):
                depth += {"{": 1, "}": -1}.get(txt[i], 0)
                i += 1
            body = txt[m.end():i]
            mk = re.search(r"textureMask\s*=\s*([^,\s]+)", body)
            if not mk:
                continue
            for s in re.findall(r"skin\s*\{[^}]*?texture\s*=\s*([^,\s]+)", body):
                pairs.setdefault(s, set()).add(mk.group(1))
            used.append((mk.group(1), re.findall(r"file\s*=\s*(\w+)", body)))
    for mk, files in used:
        mask_meshes.setdefault(mk, set()).update(models[f] for f in files if f in models)
    return pairs, mask_meshes

def _fbx_nodes(path):
    import struct, zlib
    d = open(path, "rb").read()
    if not d.startswith(b"Kaydara FBX Binary"):
        return []
    big = struct.unpack_from("<I", d, 23)[0] >= 7500
    hdr, sentinel = ("<QQQ", 24) if big else ("<III", 12), 25 if big else 13
    def node(o):
        end, n, _ = struct.unpack_from(hdr[0], d, o)
        o += hdr[1]
        nl = d[o]
        name = d[o + 1:o + 1 + nl].decode("latin1")
        o += 1 + nl
        props = []
        for _ in range(n):
            t = chr(d[o])
            o += 1
            if t in "YCILFD":
                fmt = {"Y": "<h", "C": "<?", "I": "<i", "L": "<q", "F": "<f", "D": "<d"}[t]
                props.append(struct.unpack_from(fmt, d, o)[0])
                o += struct.calcsize(fmt)
            elif t in "fdlib":
                cnt, enc, cl = struct.unpack_from("<III", d, o)
                o += 12
                raw = zlib.decompress(d[o:o + cl]) if enc else d[o:o + cl]
                o += cl
                props.append(struct.unpack("<%d%s" % (cnt, {"f": "f", "d": "d", "l": "q", "i": "i", "b": "?"}[t]), raw))
            elif t in "SR":
                ln = struct.unpack_from("<I", d, o)[0]
                props.append(d[o + 4:o + 4 + ln])
                o += 4 + ln
        kids = []
        while o < end and not (end - o <= sentinel and not any(d[o:end])):
            k, o = node(o)
            kids.append(k)
        return (name, props, kids), end
    out, o = [], 27
    while o < len(d) - 200:
        k, o = node(o)
        if not k[0]:
            break
        out.append(k)
    return out

def uv_footprints(path, size, names):
    top = _fbx_nodes(path)
    objs = next((k[2] for k in top if k[0] == "Objects"), [])
    conns = next((k[2] for k in top if k[0] == "Connections"), [])
    geo = {g[1][0]: g for g in objs if g[0] == "Geometry"}
    mdl = {m[1][0]: m[1][1].split(b"\x00")[0].decode("latin1") for m in objs if m[0] == "Model"}
    out = {}
    for c in conns:
        if c[1][0] != b"OO" or c[1][1] not in geo or mdl.get(c[1][2]) not in names:
            continue
        g = geo[c[1][1]]
        pvi = next((k[1][0] for k in g[2] if k[0] == "PolygonVertexIndex"), None)
        uvl = next((k for k in g[2] if k[0] == "LayerElementUV"), None)
        if pvi is None or uvl is None:
            continue
        arr = next(k[1][0] for k in uvl[2] if k[0] == "UV")
        idx = next((k[1][0] for k in uvl[2] if k[0] == "UVIndex"), range(len(pvi)))
        m = np.zeros((size, size), np.uint8)
        poly = []
        for i, v in enumerate(pvi):
            poly.append((arr[2 * idx[i]] * size, (1.0 - arr[2 * idx[i] + 1]) * size))
            if v < 0:
                cv2.fillPoly(m, [np.array(poly, np.int32)], 1)
                poly = []
        out[mdl[c[1][2]]] = m > 0
    return out

def window_texels(media, meshes, size, shared=False):
    """Texels on window meshes' UVs that no other mesh uses. Catches glass outside every mask zone
    (inside faces, middle/cargo windows) without touching the mask."""
    byfile = {}
    for mesh, sh in meshes:
        f, _, obj = mesh.partition("|")
        p = os.path.join(media, "models_X", f + ".fbx")
        if "Wrecks/" not in f and obj and os.path.exists(p):
            byfile.setdefault(p, []).append((obj, sh))
    win, other = np.zeros((size, size), bool), np.zeros((size, size), bool)
    for p, objs in byfile.items():
        fp = uv_footprints(p, size, {o for o, _ in objs})
        for o, sh in objs:
            if o in fp:
                if re.search("Window|Windshield|Winshield", o) and "Armor" not in o and "glass" in sh:
                    win |= fp[o]
                else:
                    other |= fp[o]
    return win if shared else win & ~other

def zone_map(mask_bgr):
    rgb = mask_bgr[:, :, ::-1].astype(np.int16)
    z = np.zeros(mask_bgr.shape[:2], np.uint8)
    for k, c in enumerate(ZONES, 1):
        z[np.abs(rgb - c).max(axis=2) <= 3] = k
    return z

def glass_like(bgr, v_min):
    """Glass-blue texels, from dark navy to pale periwinkle. Dark texels need more saturation,
    which keeps near-grey gaskets (e.g. BGR 38,34,31) out."""
    hsv = cv2.cvtColor(bgr, cv2.COLOR_BGR2HSV)
    h, s, v = hsv[:, :, 0], hsv[:, :, 1], hsv[:, :, 2]
    return (h >= 90) & (h <= 125) & (s >= 40) & ((s >= 60) | (v >= 70)) & (v >= v_min) & (v <= 235)

def pane_core(votes, votes_dark, votes_black, count, in_zone, on_window, glass_uv):
    """Glass in most skins, with pinholes filled and specks dropped. In a mask zone only mid/light
    blue counts, since zones also cover dark navy trim, unless the glass mesh itself samples the
    texel. On window-mesh UVs dark navy counts too: it is the inside face of the glass, and a
    threshold through it would leave blotches."""
    allowed = in_zone | on_window
    W = allowed.shape[1]
    s2 = (W / 1024.0) ** 2
    k3 = np.ones((3, 3), np.uint8)
    dark_ok = on_window | (in_zone & glass_uv)
    core = (((votes * 2 > count) & allowed) | ((votes_dark * 2 > count) & dark_ok)).astype(np.uint8)
    core = cv2.morphologyEx(core, cv2.MORPH_CLOSE, k3) & allowed.astype(np.uint8)
    # Holes inside a pane are streaks, wiper marks, pinholes or an old lighter centre: fill them,
    # whatever their size, as long as the whole hole lies in a zone or on window UVs and isn't black.
    n, lab, st, _ = cv2.connectedComponentsWithStats(1 - core, connectivity=4)
    edge = np.zeros(n, bool)
    edge[np.unique(np.concatenate([lab[0], lab[-1], lab[:, 0], lab[:, -1]]))] = True
    outside = np.zeros(n, bool)
    outside[np.unique(lab[~allowed])] = True
    # Black holes are authored detail (dividers, bars, black-out areas): left as painted.
    black = np.bincount(lab.ravel(), weights=(votes_black.ravel() * 2 > count), minlength=n)
    fill = ~edge & ~outside & ~(black * 2 > st[:, cv2.CC_STAT_AREA])
    fill[0] = False
    core[fill[lab] & (lab > 0)] = 1
    # A glass-mesh UV island that is mostly glass takes in the rest of its glass-blue texels (dark
    # navy included), so a window whose old art is half dark, half light can't come out half
    # recoloured. Grey or black border bands on the island are not glass-blue and stay as painted.
    n, lab, st, _ = cv2.connectedComponentsWithStats(glass_uv.astype(np.uint8), connectivity=4)
    hit = np.bincount(lab.ravel(), weights=core.ravel().astype(np.float64), minlength=n)
    whole = hit * 2 > st[:, cv2.CC_STAT_AREA]
    whole[0] = False
    core[whole[lab] & (votes_dark * 2 > count)] = 1
    core = cv2.morphologyEx(core, cv2.MORPH_OPEN, k3)
    n, lab, st, _ = cv2.connectedComponentsWithStats(core, connectivity=4)
    dt = cv2.distanceTransform(core, cv2.DIST_L2, cv2.DIST_MASK_PRECISE)
    thick = np.zeros(n, np.float32)
    np.maximum.at(thick, lab, dt)
    keep = np.zeros(n, bool)
    # Drop specks and hairline strips (blue trim, edge-on glass faces such as the Ranger's side
    # window edges); they keep their authored colour. Panes must be ~6 texels across at 1024.
    keep[1:] = (st[1:, cv2.CC_STAT_AREA] >= 64 * s2) & (thick[1:] >= 3.0 * W / 1024.0)
    return keep[lab]

def pane_shape(core):
    """Antialiased coverage of each pane, 0..1. The voted pane is stair-stepped (texel votes, nearest-
    sampled mask zones), so each pane's signed distance field is blurred and re-cut at one texel of
    softness: steps become smooth lines and corners get a small radius. Panes are done one at a time
    so pillars between neighbouring panes are never filled in."""
    W = core.shape[1]
    sig = 1.0 * W / 1024.0
    pad = int(4 * sig) + 3
    cov = np.zeros(core.shape, np.float32)
    n, lab, st, _ = cv2.connectedComponentsWithStats(core.astype(np.uint8), connectivity=4)
    for i in range(1, n):
        x, y, w, h = st[i, :4]
        x0, y0 = max(0, x - pad), max(0, y - pad)
        x1, y1 = min(W, x + w + pad), min(core.shape[0], y + h + pad)
        m = (lab[y0:y1, x0:x1] == i).astype(np.uint8)
        sdf = (cv2.distanceTransform(m, cv2.DIST_L2, cv2.DIST_MASK_PRECISE)
               - cv2.distanceTransform(1 - m, cv2.DIST_L2, cv2.DIST_MASK_PRECISE))
        sdf = cv2.GaussianBlur(sdf, (0, 0), sig)
        np.maximum(cov[y0:y1, x0:x1], np.clip(sdf + 0.5, 0.0, 1.0), out=cov[y0:y1, x0:x1])
    return cov

def standard_colour(core):
    """Edge->body->centre ramp per pane, from a lightly blurred distance field so the halo is smooth."""
    W = core.shape[1]
    s1 = W / 1024.0
    dt = cv2.distanceTransform(core.astype(np.uint8), cv2.DIST_L2, cv2.DIST_MASK_PRECISE)
    dt = cv2.GaussianBlur(dt, (0, 0), 1.5 * s1)
    n, lab = cv2.connectedComponents(core.astype(np.uint8), connectivity=4)
    dmax = np.zeros(n, np.float32)
    np.maximum.at(dmax, lab[core], dt[core])
    depth = dt / np.maximum(dmax[lab], 1.0)
    halo = max(1.5, HALO_PX * W / 2048.0)
    t = np.clip(dt / halo, 0.0, 1.0)
    t = t * t * (3.0 - 2.0 * t)
    c = np.clip((depth - CENTER_START) / (1.0 - CENTER_START), 0.0, 1.0)
    c = c * c * (3.0 - 2.0 * c)
    col = EDGE + (BODY - EDGE) * t[..., None] + (CENTER - BODY) * c[..., None]
    return col[..., ::-1]  # BGR

def downsize_mask(mask, size):
    """Bring a mask down to its skins' size by the most common colour in each block. Blending
    would make colours that match no zone; ties go to window zones."""
    f = mask.shape[0] // size
    ch = mask.shape[2]
    b = mask.reshape(size, f, size, f, ch).transpose(0, 2, 1, 3, 4).reshape(size, size, f * f, ch)
    code = np.zeros(b.shape[:3], np.int64)
    for c in range(ch):
        code = code * 256 + b[..., c]
    rgb = b[..., 2::-1].astype(np.int16)
    win = np.zeros(b.shape[:3], bool)
    for zc in ZONES:
        win |= np.abs(rgb - zc).max(axis=-1) <= 3
    del rgb
    best = np.zeros((size, size), np.int32)
    pick = np.zeros((size, size), np.int64)
    for k in range(f * f):
        cnt = (code == code[..., k:k + 1]).sum(axis=-1) * 2 + win[..., k]
        better = cnt > best
        best[better] = cnt[better]
        pick[better] = k
    return np.take_along_axis(b, pick[..., None, None].repeat(ch, -1), axis=2)[:, :, 0].copy()

def smooth_zones(mask, cov, glass_uv, glass_only, painted):
    """Re-cut window zone edges along the smoothed pane outline. The shader matches zone colours
    exactly and uses them for reflections, cracks and hiding a removed window, so a stepped zone
    edge shows in-game however smooth the glass colour is. Pane texels that belong to no part join
    the pane's zone, and the zone is pushed up to two texels past the glass edge. A sliver of zone
    outside the pane is cut back only off the glass and only if it lies wholly within BAND texels of
    the pane edge, so zones that deliberately run onto the frame are left alone."""
    H, W = mask.shape[:2]
    mask = mask.copy()
    # Near-miss window zone colours (e.g. 130,0,130 for 128,0,128, from soft brushes or resampling)
    # fail the shader's exact match, which only allows ~2.5 levels: the texel loses reflection and
    # shows as a dark speck. Snap them to the exact colour when that zone is the nearest of all.
    rgb0 = mask[:, :, 2::-1].astype(np.int16)
    best = np.full((H, W), 255, np.int16)
    nearest = np.zeros((H, W), np.uint8)
    for i, zc in enumerate(ALL_ZONES + [ZONES[-1]]):  # the 27 shader zones plus fixed glass
        d = np.abs(rgb0 - zc).max(axis=2)
        closer = d < best
        best[closer] = d[closer]
        nearest[closer] = i
        del d, closer
    near_miss = (best <= 12) & (best > 1)
    snapped = 0
    for zc in ZONES:
        i = ALL_ZONES.index(zc) if zc in ALL_ZONES else len(ALL_ZONES)
        sel = near_miss & (nearest == i)
        mask[:, :, :3][sel] = zc[::-1]
        snapped += int(sel.sum())
    del rgb0, best, nearest, near_miss
    c = cv2.resize(cov, (W, H), interpolation=cv2.INTER_LINEAR) if cov.shape[:2] != (H, W) else cov
    inside = (c > 0.5).astype(np.uint8)
    band = 2 * max(1, W // 1024)
    k = np.ones((2 * band + 1, 2 * band + 1), np.uint8)
    in_band = (cv2.dilate(inside, k) > 0) & ~(cv2.erode(inside, k) > 0)
    z = zone_map(mask[:, :, :3])
    n, lab = cv2.connectedComponents(inside, connectivity=4)
    # Each texel near a pane belongs to its nearest pane.
    _, near = cv2.distanceTransformWithLabels(1 - inside, cv2.DIST_L2, 5, labelType=cv2.DIST_LABEL_PIXEL)
    ys, xs = np.nonzero(inside)
    seed = np.zeros(near.max() + 1, np.int32)
    seed[near[ys, xs]] = lab[ys, xs]
    pane = np.where(inside > 0, lab, seed[near])
    # Each pane's window zone is the window zone that covers most of it (at least 10%).
    zid = np.zeros(n, np.int32)
    for i in range(1, n):
        hist = np.bincount(z[lab == i], minlength=len(ZONES) + 1)
        hist[0] = 0
        if hist.max() * 10 >= (lab == i).sum():  # a pane partly zoned in steps still counts
            zid[i] = hist.argmax()
    want = zid[pane] > 0
    zk = zid[pane]
    out = mask.copy()
    changed = snapped
    def slivers(sel):
        m, sl = cv2.connectedComponents(sel.astype(np.uint8), connectivity=4)
        whole = np.ones(m, bool)
        whole[np.unique(sl[sel & ~in_band])] = False
        whole[0] = False
        return whole[sl]
    def to_mask(a):
        return cv2.resize(a.astype(np.uint8), (W, H), interpolation=cv2.INTER_NEAREST)
    on_glass = cv2.dilate(to_mask(glass_uv), np.ones((3, 3), np.uint8)) > 0  # partly covered texels
    # Zone texels outside the pane: take the colour of the nearest texel that stays. Never on
    # texels the glass mesh samples: the pane outline has slightly rounded corners and must not
    # cut notches into the zone of square glass.
    drop = slivers(want & (inside == 0) & (z == zk) & (z > 0)) & ~on_glass
    if drop.any():
        _, src = cv2.distanceTransformWithLabels(drop.astype(np.uint8), cv2.DIST_L2, 5, labelType=cv2.DIST_LABEL_PIXEL)
        sy, sx = np.nonzero(~drop)
        lut = np.zeros((src.max() + 1, 2), np.int32)
        lut[src[sy, sx]] = np.stack([sy, sx], 1)
        dy, dx = np.nonzero(drop)
        yx = lut[src[dy, dx]]
        out[dy, dx, :3] = mask[yx[:, 0], yx[:, 1], :3]
        changed += len(dy)
    # Pane texels in no part at all: give them the pane's window zone colour, however far from the
    # edge. They are glass, so they should reflect and go with the window when it is removed.
    rgb_m = mask[:, :, 2::-1].astype(np.int16)
    no_part = np.ones((H, W), bool)
    for c in ALL_ZONES:
        no_part &= np.abs(rgb_m - c).max(axis=2) > 3
    add = want & (inside > 0) & (z == 0) & no_part
    # Each window zone grows up to two texels near its pane, onto no-part texels the glass mesh samples:
    # a filtered mask lookup blends the zone colour with its neighbour along the edge, and that
    # half-texel band fails the shader's exact match (no reflection, a stepped line on the glass).
    # Pushing the edge out keeps the band off the visible glass.
    win_m = on_glass.copy()
    # A texel the frame also samples may only join if it is already painted as glass, so the frame
    # shows nothing new there.
    win_m &= (to_mask(glass_only) > 0) | (to_mask(painted) > 0)
    near_pane = cv2.dilate(inside, np.ones((2 * band + 3, 2 * band + 3), np.uint8)) > 0
    pane_zone = zk
    zk = np.where(add, zk, z)
    for ring_no in range(3):  # the polygon edge, the filter footprint, then glass-only stragglers
        if ring_no == 2:
            win_m &= to_mask(glass_only) > 0
        for zone in range(1, len(ZONES) + 1):
            own = (zk == zone) & ((z == zone) | add)
            if not own.any():
                continue
            ring = (cv2.dilate(own.astype(np.uint8), np.ones((3, 3), np.uint8)) > 0) & ~own
            grow = ring & near_pane & win_m & (pane_zone == zone) & (z == 0) & no_part & ~add
            zk[grow] = zone
            add |= grow
    if add.any():
        rgb = np.array(ZONES, np.uint8)[zk[add] - 1]
        out[:, :, :3][add] = rgb[:, ::-1]
        changed += int(add.sum())
    return out, changed

def recolour(img, cov, col, detail):
    """Blend the standard colour over each pane by its antialiased coverage. Texels clearly darker
    than their pane's interior are left exactly as painted: near the edge (black borders, frit
    bands) and anywhere in the pane (dividers, bars, black-out areas)."""
    W = cov.shape[1]
    bgr = img[:, :, :3].astype(np.float32)
    inner = cov >= 0.999
    w = cov
    out_col = col.copy()
    s1 = W / 1024.0
    ins = (cov > 0.5).astype(np.uint8)
    dt = cv2.distanceTransform(ins, cv2.DIST_L2, 5)
    edge = (dt <= BORDER_PX * s1) & (cov > 0)
    luma = np.array([0.114, 0.587, 0.299], np.float32)
    lum_new = out_col @ luma
    lum_old = bgr @ luma
    # A border is darkness relative to the pane's own interior: a pane that is dark all over
    # (old dark-navy glass) has no border and is evened out like the rest.
    n, lab, st, _ = cv2.connectedComponentsWithStats(ins, connectivity=8)
    interior = (dt > BORDER_PX * s1)
    med = np.zeros(n, np.float32)
    for i in range(1, n):
        x, y, w_, h_ = st[i, :4]
        sl = (slice(y, y + h_), slice(x, x + w_))
        sel = interior[sl] & (lab[sl] == i)
        med[i] = np.median(lum_old[sl][sel]) if sel.any() else 0.0
    _, near = cv2.distanceTransformWithLabels(1 - ins, cv2.DIST_L2, 5, labelType=cv2.DIST_LABEL_PIXEL)
    ys, xs = np.nonzero(ins)
    seed = np.zeros(near.max() + 1, np.int32)
    seed[near[ys, xs]] = lab[ys, xs]
    pane = np.where(ins > 0, lab, seed[near])
    # Dark texels keep their original pixel exactly, fading to the new colour over 15 levels: near
    # the edge (borders) under 75% of the pane's interior, anywhere in it (dividers, bars) under 50%.
    thresh = med[pane] * np.where(edge, BORDER_DARK, FEATURE_DARK).astype(np.float32)
    keep = np.zeros(lum_old.shape, np.float32)
    sel = (cov > 0) & (lum_old < lum_new) & (lum_old < thresh)
    keep[sel] = np.clip((thresh[sel] - lum_old[sel]) / 15.0, 0.0, 1.0)
    # Near the edge, recolour only as far as the original is as blue as its pane's interior: where
    # the painted glass fades into a grey or black border, the new colour fades out with it, so
    # border lines and their gradients stay as painted.
    sat = cv2.GaussianBlur(cv2.cvtColor(img[:, :, :3], cv2.COLOR_BGR2HSV)[:, :, 1].astype(np.float32),
                           (0, 0), 1.0 * s1)
    smed = np.zeros(n, np.float32)
    for i in range(1, n):
        x, y, w_, h_ = st[i, :4]
        sl = (slice(y, y + h_), slice(x, x + w_))
        selp = interior[sl] & (lab[sl] == i)
        smed[i] = np.median(sat[sl][selp]) if selp.any() else 0.0
    sref = smed[pane]
    fade = np.clip((sat - 0.4 * sref) / np.maximum(0.4 * sref, 1.0), 0.0, 1.0)
    keep = np.maximum(keep, np.where(edge & (sref > 0), 1.0 - fade, 0.0).astype(np.float32))
    # Soften the keep map a little so its edge follows the painted gradient, not texel noise.
    keep = np.maximum(keep, cv2.GaussianBlur(keep, (0, 0), 1.0 * s1)) * (cov > 0)
    w = w * (1.0 - keep)
    if detail is not None:
        lum = bgr.mean(axis=2)
        ratio = np.clip(lum / np.maximum(cv2.blur(lum, (11, 11)), 1.0), 0.6, 1.0)
        dz = detail & inner
        out_col[dz] *= ratio[dz][:, None]
    res = bgr * (1.0 - w[..., None]) + out_col * w[..., None]
    img[:, :, :3] = np.clip(res + 0.5, 0, 255).astype(np.uint8)
    if img.shape[2] == 4:
        img[:, :, 3][w > 0.5] = 255  # the glass shader mixes paint in by (1 - alpha)
    return int((w > 0.5).sum())

MANIFEST = os.path.join(os.path.dirname(os.path.abspath(__file__)), ".glassnorm_manifest.json")

def sha1(path):
    import hashlib
    with open(path, "rb") as f:
        return hashlib.sha1(f.read()).hexdigest()

def main():
    args = sys.argv[1:]
    if not args:
        sys.exit(__doc__)
    media = args[0]
    dry = "--dry" in args
    only = args[args.index("--only") + 1] if "--only" in args else None
    tex = os.path.join(media, "textures")
    import json
    manifest = json.load(open(MANIFEST)) if os.path.exists(MANIFEST) else {}
    pairs, mask_meshes = collect(media)
    groups = {}
    for skin, mset in sorted(pairs.items()):
        if only and only.lower() not in skin.lower():
            continue
        if len(mset) > 1:
            print(f"SKIP {skin}: used with several masks {sorted(mset)}")
            continue
        mrel = next(iter(mset))
        sp, mp = find_tex(tex, skin), find_tex(tex, mrel)
        if not sp or not mp:
            print(f"MISSING {skin if not sp else mrel}")
            continue
        im = cv2.imread(sp, cv2.IMREAD_UNCHANGED)
        if im is None or im.ndim == 2 or im.dtype != np.uint8 or im.shape[0] != im.shape[1]:
            print(f"SKIP {skin}: unsupported image")
            continue
        groups.setdefault((mrel, mp, im.shape[1]), []).append((skin, sp))
    done = 0
    for (mrel, mp, W), skins in groups.items():
        mk_native = cv2.imread(mp, cv2.IMREAD_UNCHANGED)
        resized = ""
        # A mask larger than its skins can't be matched texel for texel by the painted glass, so it
        # is brought down to the skins' size (only whole multiples, only on a mask's first pass).
        H0 = mk_native.shape[0]
        if (H0 > W and H0 % W == 0 and mk_native.shape[1] == H0
                and manifest.get(mrel) != sha1(mp)):
            mk_native = downsize_mask(mk_native, W)
            resized = f" (resized {H0} -> {W})"
        mk = mk_native[:, :, :3].copy()
        if mk.shape[:2] != (W, W):
            mk = cv2.resize(mk, (W, W), interpolation=cv2.INTER_NEAREST)
        zones = zone_map(mk)
        on_window = window_texels(media, mask_meshes.get(mrel, ()), W)
        votes = np.zeros((W, W), np.uint16)
        votes_dark = np.zeros((W, W), np.uint16)
        votes_black = np.zeros((W, W), np.uint16)
        for _, sp in skins:
            sk = cv2.imread(sp, cv2.IMREAD_COLOR)
            votes += glass_like(sk, 45)
            votes_dark += glass_like(sk, 20)
            votes_black += sk.max(axis=2) < BLACK_V
        glass_uv = window_texels(media, mask_meshes.get(mrel, ()), W, shared=True)
        core = pane_core(votes, votes_dark, votes_black, len(skins), zones > 0, on_window, glass_uv)
        cov = pane_shape(core)
        col = standard_colour(cov > 0.5)
        detail = (zones == KEEP_DETAIL[mrel]) if mrel in KEEP_DETAIL else None
        if manifest.get(mrel) == sha1(mp):
            print(f"DONE {mrel}: zones already smoothed")
        else:
            painted = votes * 2 > len(skins)  # mid/light glass blue; dark navy is often frame
            new_mask, nz = smooth_zones(mk_native, cov, glass_uv, on_window, painted)
            if (nz or resized) and not dry:
                cv2.imwrite(mp, new_mask, [cv2.IMWRITE_PNG_COMPRESSION, 6])
                manifest[mrel] = sha1(mp)
            print(f"MASK {mrel} px={nz}{resized}")
        for skin, sp in skins:
            if manifest.get(skin) == sha1(sp):
                print(f"DONE {skin}: already recoloured")
                continue
            img = cv2.imread(sp, cv2.IMREAD_UNCHANGED)
            n = recolour(img, cov, col, detail)
            if n and not dry:
                cv2.imwrite(sp, img, [cv2.IMWRITE_PNG_COMPRESSION, 6])
                manifest[skin] = sha1(sp)
            done += 1
            print(f"OK {skin} px={n}")
    if not dry:
        with open(MANIFEST, "w", newline="\r\n") as f:
            json.dump(manifest, f, indent=1, sort_keys=True)
    print(f"{done} skins processed{' (dry run)' if dry else ''}")

if __name__ == "__main__":
    main()
