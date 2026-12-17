"""Repaint every SCKCO skin's glass to one standard: dark blue halo at the pane edge,
flat mid blue body, lighter blue center. Glass = texels painted glass-blue in most skins
sharing a textureMask, inside a window zone (zones 7-12) or the #20A0E0 fixed-glass key; gaskets and frames in the zone are kept.

usage: python sc_glassnorm.py <media dir> [--dry] [--only SUBSTR] [--keepmasks]

Before repainting, each textureMask is corrected from the window meshes' UVs (see fix_zones);
--keepmasks skips that and leaves every mask untouched.

Mask islands with no blue pane are left untouched and reported as NOTGLASS (mask errors).
--only narrows both the skins written and the skins voting on pane location.
Strongly off-glass pixels deeper than the halo (decals/lettering on glass) are preserved;
streaks and wiper marks are not.
Alpha is forced to 255 on glass so the shader's (1 - tex.a) paint-hue mix cannot tint it.
"""
import os, re, sys, glob
import numpy as np, cv2

ZONES = [(0, 128, 128), (128, 128, 0), (128, 0, 128), (0, 0, 128), (128, 0, 0), (0, 128, 0), (32, 160, 224)]
EDGE = np.array([40, 62, 88], np.float32)     # RGB at the pane border
BODY = np.array([60, 87, 116], np.float32)    # K10 reference pane body
CENTER = np.array([72, 101, 131], np.float32) # lifted center
HALO_PX = 6.0      # halo width at 2048, scaled by texture width
CENTER_START = 0.35  # normalised depth where the center lift begins
MIN_BLUE = 0.30

def blue_mask(hsv):
    h, s, v = hsv[:, :, 0], hsv[:, :, 1], hsv[:, :, 2]
    return (h >= 95) & (h <= 120) & (s >= 70) & (v >= 35) & (v <= 150)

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

# Minimal binary FBX reader: enough to rasterise each mesh's first UV layer.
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

NAME_ZONE = [("FrontRight", 1), ("RearRight", 2), ("FrontLeft", 3), ("RearLeft", 4), ("RearWindshield", 6), ("Windshield", 5)]

def fix_zones(media, zones, meshes, skin_imgs):
    """Window-mesh texels painted glass in most skins but left out of every window zone get no
    reflection, keep the old paint and stay visible when the window opens. Give them the zone
    the rest of that window already uses; windows with no shader slot (middle/cargo) get #20A0E0."""
    H, W = zones.shape
    votes = np.zeros((H, W), np.uint16)
    for im in skin_imgs:
        votes += blue_mask(cv2.cvtColor(im, cv2.COLOR_BGR2HSV))
    glass = votes * 2 > len(skin_imgs)
    byfile = {}
    for mesh, sh in meshes:
        f, _, obj = mesh.partition("|")
        p = os.path.join(media, "models_X", f + ".fbx")
        if "Wrecks/" not in f and obj and os.path.exists(p):
            byfile.setdefault(p, []).append((obj, sh))
    windows, other = {}, np.zeros((H, W), bool)
    for p, objs in byfile.items():
        fp = uv_footprints(p, W, {o for o, _ in objs})
        for o, sh in objs:
            if o not in fp:
                continue
            if re.search("Window|Windshield", o) and "Armor" not in o and "glass" in sh:
                windows[o] = fp[o]
            else:
                other |= fp[o]
    fixed = zones.copy()
    log = []
    for o, f in sorted(windows.items()):
        g = f & glass
        h = np.bincount(zones[g & (zones >= 1) & (zones <= 6)], minlength=8)
        k = int(np.argmax(h[1:7])) + 1 if h[1:7].any() else next((z for nm, z in NAME_ZONE if nm in o and "Middle" not in o), 7)
        add = g & (zones == 0) & ~other
        fixed[add] = k
        if add.any():
            log.append((o, int(add.sum()), k))
    return fixed, log

def glass_of(mask_bgr):
    rgb = mask_bgr[:, :, ::-1].astype(np.int16)
    z = np.zeros(mask_bgr.shape[:2], np.uint8)
    for k, c in enumerate(ZONES, 1):
        z[np.abs(rgb - c).max(axis=2) <= 3] = k
    return z

def loose_glass(bgr):
    hsv = cv2.cvtColor(bgr, cv2.COLOR_BGR2HSV)
    return (hsv[:, :, 0] >= 90) & (hsv[:, :, 0] <= 125) & (hsv[:, :, 1] >= 40) & (hsv[:, :, 2] >= 38) & (hsv[:, :, 2] <= 175)

def pane_of(votes, count, zones):
    # Glass sits on the same texels in every skin of a mask while paint changes, so a texel is pane
    # only if most skins paint it glass-blue. Keeps blue paint and frames on blue skins out of the pane.
    g = (zones > 0).astype(np.uint8)
    sc = g.shape[1] / 2048.0
    pane = ((votes * 2 > count) & (g > 0)).astype(np.uint8)
    kc = max(3, int(round(3 * sc)) | 1)
    pane = cv2.morphologyEx(pane, cv2.MORPH_CLOSE, np.ones((kc, kc), np.uint8)) & g
    inv = (1 - pane).astype(np.uint8)
    nh, hl, hs, _ = cv2.connectedComponentsWithStats(inv, connectivity=4)
    border = set(np.unique(np.concatenate([hl[0], hl[-1], hl[:, 0], hl[:, -1]])))
    for j in range(1, nh):
        if j not in border and hs[j, cv2.CC_STAT_AREA] < 2000 * sc * sc:
            pane[hl == j] = 1  # enclosed streaks and wiper marks
    return pane & g

def repaint(img, zones, pane):
    g = (zones > 0).astype(np.uint8)
    bgr = img[:, :, :3]
    H, W = g.shape
    sc = W / 2048.0
    halo = max(1.5, HALO_PX * sc)
    hsv = cv2.cvtColor(bgr, cv2.COLOR_BGR2HSV)
    blue = blue_mask(hsv)
    # Label per zone so touching panes of different window parts each get their own halo.
    lab = np.zeros(g.shape, np.int32)
    stats = [np.zeros(5, np.int32)]
    for k in range(1, len(ZONES) + 1):
        nk, lk, sk, _ = cv2.connectedComponentsWithStats((pane & (zones == k)).astype(np.uint8), connectivity=4)
        if nk > 1:
            lab[lk > 0] = lk[lk > 0] + len(stats) - 1
            stats.extend(sk[1:])
    st = np.array(stats)
    n = len(stats)
    out = bgr.astype(np.float32)
    skipped, painted = [], 0
    rng = np.random.default_rng(1993)
    painted_mask = np.zeros(g.shape, np.uint8)
    for i in range(1, n):
        x, y, w, h, area = st[i]
        x0, y0, x1, y1 = max(0, x - 1), max(0, y - 1), min(W, x + w + 1), min(H, y + h + 1)
        m = (lab[y0:y1, x0:x1] == i)
        if area < 30 * sc * sc or blue[y0:y1, x0:x1][m].mean() < MIN_BLUE:
            continue
        dt = cv2.distanceTransform(m.astype(np.uint8), cv2.DIST_L2, 5)
        dmax = float(dt.max())
        t_edge = np.clip((dt - 0.5) / halo, 0.0, 1.0)
        t_edge = t_edge * t_edge * (3.0 - 2.0 * t_edge)
        t_c = np.clip((dt / max(dmax, 1.0) - CENTER_START) / (1.0 - CENTER_START), 0.0, 1.0)
        t_c = t_c * t_c * (3.0 - 2.0 * t_c)
        col = EDGE + (BODY - EDGE) * t_edge[..., None]
        col = col + (CENTER - BODY) * t_c[..., None]
        col = col + rng.uniform(-0.5, 0.5, col.shape[:2])[..., None]  # dither against banding
        hv = hsv[y0:y1, x0:x1]
        decal = (hv[:, :, 2] > 170) | (hv[:, :, 2] < 30) | (((hv[:, :, 0] < 80) | (hv[:, :, 0] > 130)) & (hv[:, :, 1] > 60))
        keep = m & (dt > halo + 1.0) & decal
        write = m & ~keep
        sub = out[y0:y1, x0:x1]
        sub[write] = col[..., ::-1][write]
        painted_mask[y0:y1, x0:x1][write] = 1
        if img.shape[2] == 4:
            img[y0:y1, x0:x1, 3][m] = 255
        painted += int(write.sum())
    # Paint/chrome bled into the zone right at the pane border reads as a bright rim; pull it to the halo colour.
    kr = max(3, int(round(2 * sc)) * 2 + 1)
    rim = (cv2.dilate(painted_mask, np.ones((kr, kr), np.uint8)) > 0) & (painted_mask == 0) & (g > 0)
    rim &= (hsv[:, :, 2] > 120) & ((hsv[:, :, 1] < 60) | (hsv[:, :, 0] < 90) | (hsv[:, :, 0] > 125))
    out[rim] = EDGE[::-1]
    ng, gl, gs, _ = cv2.connectedComponentsWithStats(g, connectivity=4)
    for j in range(1, ng):
        x, y, w, h, area = gs[j]
        if area >= 400 * sc * sc and not pane[y:y + h, x:x + w][gl[y:y + h, x:x + w] == j].any():
            skipped.append((int(x), int(y), int(w), int(h)))
    img[:, :, :3] = np.clip(out + 0.5, 0, 255).astype(np.uint8)
    return painted, skipped

# Rear-window defroster grids, keyed by mask: a greyscale multiplier PNG in this folder, lifted
# from the original skins (255 = untouched, darker = line). Applied on top of the repaint so a
# re-run redraws the grid instead of wiping it.
DEFROSTERS = {
    "Vehicles/Taurus86/Vehicle_FordTaurus86_mask": "defrost_Taurus86.png",
}

def draw_defroster(img, pane, name):
    ov = cv2.imread(os.path.join(os.path.dirname(os.path.abspath(__file__)), name), cv2.IMREAD_GRAYSCALE)
    if ov is None:
        raise FileNotFoundError(name)
    if ov.shape != pane.shape:
        ov = cv2.resize(ov, (pane.shape[1], pane.shape[0]), interpolation=cv2.INTER_LINEAR)
    sel = (ov < 255) & (pane > 0)
    img[sel, :3] = np.clip(img[sel, :3].astype(np.float32) * (ov[sel, None] / 255.0) + 0.5, 0, 255).astype(np.uint8)
    return int(sel.sum())

def main():
    args = sys.argv[1:]
    if not args:
        sys.exit(__doc__)
    media = args[0]
    dry = "--dry" in args
    only = args[args.index("--only") + 1] if "--only" in args else None
    fixmasks = "--keepmasks" not in args
    tex = os.path.join(media, "textures")
    pairs, mask_meshes = collect(media)
    rel_of = {}
    for mk in mask_meshes:
        p = find_tex(tex, mk)
        if p:
            rel_of[p] = mk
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
        img = cv2.imread(sp, cv2.IMREAD_UNCHANGED)
        if img.ndim == 2 or img.dtype != np.uint8:
            print(f"SKIP {skin}: unsupported format {img.dtype} {img.shape}")
            continue
        groups.setdefault((mp, img.shape[1], img.shape[0]), []).append((skin, sp))
    done = 0
    for (mp, W, H), skins in groups.items():
        mk = cv2.imread(mp, cv2.IMREAD_COLOR)
        if mk.shape[:2] != (H, W):
            mk = cv2.resize(mk, (W, H), interpolation=cv2.INTER_NEAREST)
        zones = glass_of(mk)
        added = np.zeros(zones.shape, bool)
        if fixmasks and mp in rel_of:
            fixed, log = fix_zones(media, zones, mask_meshes[rel_of[mp]], [cv2.imread(sp, cv2.IMREAD_COLOR) for _, sp in skins])
            for o, n, k in log:
                print(f"MASKFIX {rel_of[mp]} {o} +{n}px -> zone {ZONES[k - 1]}")
            if log and not dry:
                full = cv2.imread(mp, cv2.IMREAD_UNCHANGED)
                chg = fixed != zones
                if full.shape[:2] != (H, W):
                    chg = cv2.resize(chg.astype(np.uint8), (full.shape[1], full.shape[0]), interpolation=cv2.INTER_NEAREST) > 0
                    fz = cv2.resize(fixed, (full.shape[1], full.shape[0]), interpolation=cv2.INTER_NEAREST)
                else:
                    fz = fixed
                for k, c in enumerate(ZONES, 1):
                    sel = chg & (fz == k)
                    full[sel, 0], full[sel, 1], full[sel, 2] = c[2], c[1], c[0]
                cv2.imwrite(mp, full, [cv2.IMWRITE_PNG_COMPRESSION, 6])
            added = fixed != zones
            zones = fixed
        votes = np.zeros((H, W), np.uint16)
        for _, sp in skins:
            votes += loose_glass(cv2.imread(sp, cv2.IMREAD_COLOR))
        pane = pane_of(votes, len(skins), zones) | added.astype(np.uint8)
        for skin, sp in skins:
            img = cv2.imread(sp, cv2.IMREAD_UNCHANGED)
            painted, skipped = repaint(img, zones, pane)
            if mp in rel_of and rel_of[mp] in DEFROSTERS:
                painted += draw_defroster(img, pane, DEFROSTERS[rel_of[mp]])
            for b in skipped:
                print(f"NOTGLASS {skin} mask island x,y,w,h={b}")
            if painted and not dry:
                cv2.imwrite(sp, img, [cv2.IMWRITE_PNG_COMPRESSION, 6])
            done += 1
            print(f"OK {skin} px={painted}")
    print(f"{done} skins processed{' (dry run)' if dry else ''}")

if __name__ == "__main__":
    main()
