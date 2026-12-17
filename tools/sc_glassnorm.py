"""Recolour every SCKCO window to one glass style.

usage: python sc_glassnorm.py <media dir> [--dry] [--only SUBSTR]

Only colour changes. Pane shapes, frames, gaskets, masks and meshes are left as authored: each
pane's colour is replaced with the standard ramp (dark blue edge, mid blue body, lighter centre)
and blended back in along the pane's own antialiased border, so no new stair-steps appear.

A texel is glass when most skins sharing its textureMask paint it glass-blue (paint changes per
skin, glass does not) and it lies in a window zone of the mask or on a window mesh's UVs.
Each skin is recoloured once: what it writes is recorded by hash in .glassnorm_manifest.json
next to this script, and a skin that still matches its record is skipped, because a second pass
would widen the blended pane borders. Restore a skin from git to have it redone.
"""
import os, re, sys, glob
import numpy as np, cv2

ZONES = [(0, 128, 128), (128, 128, 0), (128, 0, 128), (0, 0, 128), (128, 0, 0), (0, 128, 0), (32, 160, 224)]
EDGE = np.array([40, 62, 88], np.float32)      # RGB at the pane border
BODY = np.array([60, 87, 116], np.float32)     # pane body (K10 reference)
CENTER = np.array([72, 101, 131], np.float32)  # lifted centre
HALO_PX = 6.0        # halo width at 2048, scaled by texture width
CENTER_START = 0.35  # normalised depth where the centre lift begins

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

def window_texels(media, meshes, size):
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
                if re.search("Window|Windshield", o) and "Armor" not in o and "glass" in sh:
                    win |= fp[o]
                else:
                    other |= fp[o]
    return win & ~other

def zone_map(mask_bgr):
    rgb = mask_bgr[:, :, ::-1].astype(np.int16)
    z = np.zeros(mask_bgr.shape[:2], np.uint8)
    for k, c in enumerate(ZONES, 1):
        z[np.abs(rgb - c).max(axis=2) <= 3] = k
    return z

def glass_like(bgr, v_min):
    """Glass-blue texels. The saturation floor keeps near-grey gaskets out."""
    hsv = cv2.cvtColor(bgr, cv2.COLOR_BGR2HSV)
    h, s, v = hsv[:, :, 0], hsv[:, :, 1], hsv[:, :, 2]
    return (h >= 90) & (h <= 125) & (s >= 60) & (v >= v_min) & (v <= 175)

def pane_core(votes, votes_dark, count, in_zone, on_window):
    """Glass in most skins, with pinholes filled and specks dropped. In a mask zone only mid/light
    blue counts, since zones also cover dark navy trim. On window-mesh UVs dark navy counts too:
    it is the inside face of the glass, and a threshold through it would leave blotches."""
    allowed = in_zone | on_window
    W = allowed.shape[1]
    s2 = (W / 1024.0) ** 2
    k3 = np.ones((3, 3), np.uint8)
    core = (((votes * 2 > count) & allowed) | ((votes_dark * 2 > count) & on_window)).astype(np.uint8)
    core = cv2.morphologyEx(core, cv2.MORPH_CLOSE, k3) & allowed.astype(np.uint8)
    n, lab, st, _ = cv2.connectedComponentsWithStats(1 - core, connectivity=4)
    edge = set(np.unique(np.concatenate([lab[0], lab[-1], lab[:, 0], lab[:, -1]])))
    small = np.zeros(n, bool)
    small[1:] = st[1:, cv2.CC_STAT_AREA] < 64 * s2
    small[list(edge)] = False
    core[small[lab]] = 1  # streaks, wiper marks and pinholes inside a pane
    core = cv2.morphologyEx(core, cv2.MORPH_OPEN, k3)
    n, lab, st, _ = cv2.connectedComponentsWithStats(core, connectivity=4)
    keep = np.zeros(n, bool)
    keep[1:] = st[1:, cv2.CC_STAT_AREA] >= 30 * s2
    return keep[lab]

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

def recolour(img, core, col, detail):
    """Blend the standard colour over the pane: fully inside, and along the border only as far as
    the original texel was glass-blue, so the authored antialiased edge carries over."""
    W = core.shape[1]
    bgr = img[:, :, :3].astype(np.float32)
    hsv = cv2.cvtColor(img[:, :, :3], cv2.COLOR_BGR2HSV).astype(np.float32)
    inner = cv2.erode(core.astype(np.uint8), np.ones((3, 3), np.uint8)) > 0
    near = cv2.dilate(core.astype(np.uint8), np.ones((5, 5), np.uint8)) > 0
    hue_w = np.clip(1.0 - np.abs(hsv[:, :, 0] - 107.0) / 25.0, 0.0, 1.0)
    sat_w = np.clip((hsv[:, :, 1] - 30.0) / 50.0, 0.0, 1.0)
    w = np.where(inner, 1.0, np.where(near, hue_w * sat_w, 0.0)).astype(np.float32)
    w = np.maximum(w, core * 0.5)  # border texels of the pane itself are at least half glass
    out_col = col.copy()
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
        mk = cv2.imread(mp, cv2.IMREAD_COLOR)
        if mk.shape[:2] != (W, W):
            mk = cv2.resize(mk, (W, W), interpolation=cv2.INTER_NEAREST)
        zones = zone_map(mk)
        on_window = window_texels(media, mask_meshes.get(mrel, ()), W)
        votes = np.zeros((W, W), np.uint16)
        votes_dark = np.zeros((W, W), np.uint16)
        for _, sp in skins:
            sk = cv2.imread(sp, cv2.IMREAD_COLOR)
            votes += glass_like(sk, 45)
            votes_dark += glass_like(sk, 20)
        core = pane_core(votes, votes_dark, len(skins), zones > 0, on_window)
        col = standard_colour(core)
        detail = (zones == KEEP_DETAIL[mrel]) if mrel in KEEP_DETAIL else None
        for skin, sp in skins:
            if manifest.get(skin) == sha1(sp):
                print(f"DONE {skin}: already recoloured")
                continue
            img = cv2.imread(sp, cv2.IMREAD_UNCHANGED)
            n = recolour(img, core, col, detail)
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
