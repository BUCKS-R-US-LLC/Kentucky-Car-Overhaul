#!/usr/bin/env python3
"""
sc_wreckgen - bulk generator for wrecked PZ vehicle variants (Smashed Front/Rear/Left/Right/Roof).

For each base vehicle:
  - deforms every in-frame FBX its parts use (vertex positions + normals only; bones, bind pose,
    skin weights, UVs and animations are copied untouched) -> models_X/<fbx-dir>/
  - writes one script with the wreck model blocks and the wreck vehicles -> the "Wrecks" folder
    beside the base vehicle's script folder
  - adds IGUI_VehicleName entries for each wreck to every Translate/<LANG>/IG_UI.json that names
    the base vehicle (existing entries are kept unless --overwrite-names)
Wreck behaviour (no start, crash-zone damage, spawn registration) lives in SC_VehicleWrecks.lua,
which discovers SC-marked "<Base>Smashed<Side>" scripts carrying the SCWreck part at boot.

Requires Python 3.9+ and numpy.

  python sc_wreckgen.py --media <mod>/42.0/media --vehicles "SC_*"
  python sc_wreckgen.py --media <mod>/42.0/media --vehicles "SC_*" --exclude "*Trailer*" --dry-run
  python sc_wreckgen.py --config wrecks.json
"""

import argparse
import fnmatch
import json
import re
import struct
import sys
import zlib
from pathlib import Path

import numpy as np

VARIANTS = ("Front", "Rear", "Left", "Right", "Roof")
SIDE_LABEL = {"Front": "Front", "Rear": "Rear", "Left": "Driver Side", "Right": "Passenger Side", "Roof": "Rollover"}
NAME_FORMAT = "{base} - {side} Wreck"


def _side_order(key):
    for i, v in enumerate(VARIANTS):
        if key.endswith("Smashed" + v):
            return i
    return len(VARIANTS)
SKIP_SUFFIX = re.compile(r"(Smashed(Front|Rear|Left|Right|Roof)|Burnt)$")


# =====================================================================================
# Binary FBX (7.x, 32/64-bit offsets). Arrays are held as numpy; everything else verbatim.
# =====================================================================================

ARR_DT = {b"f": np.float32, b"d": np.float64, b"l": np.int64, b"i": np.int32, b"b": np.uint8}
SCALAR_FMT = {b"Y": "<h", b"C": "<B", b"I": "<i", b"F": "<f", b"D": "<d", b"L": "<q"}
FBX_MAGIC = b"Kaydara FBX Binary  \x00\x1a\x00"
FOOT_MAGIC = b"\xf8\x5a\x8c\x6a\xde\xf5\xd9\x7e\xec\xe9\x0c\xe3\x75\x8f\x29\x0b"


class Elem:
    # props: [typecode, value, array_encoding]; sentinel: source had a null record (None = rule).
    # Encoding and null records are reproduced exactly: PZ's loader misreads skinning matrices
    # and animation layers when they differ from the Blender-exported original.
    __slots__ = ("id", "props", "elems", "sentinel")

    def __init__(self, id_, props=None, elems=None):
        self.id = id_
        self.props = props if props is not None else []
        self.elems = elems if elems is not None else []
        self.sentinel = None

    def kids(self, name):
        return [e for e in self.elems if e.id == name]

    def kid(self, name):
        k = self.kids(name)
        return k[0] if k else None


def _read_elem(data, off, wide):
    if wide:
        end, nprops, _ = struct.unpack_from("<QQQ", data, off)
        off += 24
    else:
        end, nprops, _ = struct.unpack_from("<III", data, off)
        off += 12
    nlen = data[off]
    off += 1
    if end == 0:
        return None, off
    e = Elem(bytes(data[off:off + nlen]))
    off += nlen
    for _ in range(nprops):
        t = bytes(data[off:off + 1])
        off += 1
        if t in SCALAR_FMT:
            fmt = SCALAR_FMT[t]
            e.props.append([t, struct.unpack_from(fmt, data, off)[0], None])
            off += struct.calcsize(fmt)
        elif t in (b"S", b"R"):
            n = struct.unpack_from("<I", data, off)[0]
            e.props.append([t, bytes(data[off + 4:off + 4 + n]), None])
            off += 4 + n
        elif t in ARR_DT:
            n, enc, clen = struct.unpack_from("<III", data, off)
            raw = bytes(data[off + 12:off + 12 + clen])
            off += 12 + clen
            if enc:
                raw = zlib.decompress(raw)
            arr = np.frombuffer(raw, dtype=ARR_DT[t]).copy()
            if len(arr) != n:
                raise ValueError("FBX array length mismatch in %r" % e.id)
            e.props.append([t, arr, enc])
        else:
            raise ValueError("unknown FBX property type %r in %r" % (t, e.id))
    e.sentinel = False
    while off < end:
        child, off = _read_elem(data, off, wide)
        if child is None:
            e.sentinel = True
            break
        e.elems.append(child)
    return e, end


def read_fbx(path):
    data = Path(path).read_bytes()
    if not data.startswith(FBX_MAGIC):
        raise ValueError("%s: not a binary FBX (ASCII FBX is not supported)" % path)
    ver = struct.unpack_from("<I", data, 23)[0]
    wide = ver >= 7500
    root = Elem(b"")
    off = 27
    while True:
        e, off = _read_elem(data, off, wide)
        if e is None:
            break
        root.elems.append(e)
    # Footer: <zero prefix> <16-byte id> ... version, 120 zeros, magic. Keep prefix + id verbatim.
    tail = data[off:]
    k = next((i for i, b in enumerate(tail) if b), len(tail))
    return root, ver, tail[:k + 16]


def _write_elem(buf, e, wide):
    hdr = len(buf)
    buf += b"\0" * (24 if wide else 12)
    buf += bytes([len(e.id)]) + e.id
    pstart = len(buf)
    for t, v, enc in e.props:
        buf += t
        if t in SCALAR_FMT:
            buf += struct.pack(SCALAR_FMT[t], v)
        elif t in (b"S", b"R"):
            buf += struct.pack("<I", len(v)) + v
        else:
            raw = np.ascontiguousarray(v, dtype=ARR_DT[t]).tobytes()
            if enc if enc is not None else len(raw) > 128:
                comp = zlib.compress(raw, 1)
                buf += struct.pack("<III", len(v), 1, len(comp)) + comp
            else:
                buf += struct.pack("<III", len(v), 0, len(raw)) + raw
    plen = len(buf) - pstart
    for c in e.elems:
        _write_elem(buf, c, wide)
    if e.sentinel if e.sentinel is not None else (e.elems or not e.props):
        buf += b"\0" * (25 if wide else 13)
    fmt = "<QQQ" if wide else "<III"
    struct.pack_into(fmt, buf, hdr, len(buf), len(e.props), plen)


def write_fbx(path, root, ver, foot_id):
    wide = ver >= 7500
    buf = bytearray(FBX_MAGIC + struct.pack("<I", ver))
    for e in root.elems:
        _write_elem(buf, e, wide)
    buf += b"\0" * (25 if wide else 13)
    buf += foot_id + b"\0" * 4  # foot_id = original zero prefix + footer id
    pad = ((len(buf) + 15) & ~15) - len(buf)
    buf += b"\0" * (pad or 16)
    buf += struct.pack("<I", ver) + b"\0" * 120 + FOOT_MAGIC
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    Path(path).write_bytes(bytes(buf))


def fbx_name(e):
    return e.props[1][1].split(b"\x00")[0].decode("utf-8", "replace")


class FbxScene:
    """Geometry nodes keyed by their Model name, with the Model's own Lcl Translation."""

    def __init__(self, path):
        self.path = Path(path)
        self.root, self.ver, self.foot = read_fbx(path)
        objs = self.root.kid(b"Objects")
        conns = self.root.kid(b"Connections")
        byid = {e.props[0][1]: e for e in objs.elems}
        self.geoms = {}
        for c in conns.elems:
            a, b = c.props[1][1], c.props[2][1]
            ea, eb = byid.get(a), byid.get(b)
            if ea is not None and eb is not None and ea.id == b"Geometry" and eb.id == b"Model":
                self.geoms[fbx_name(eb)] = (ea, eb)

    @staticmethod
    def verts(geom):
        return geom.kid(b"Vertices").props[0][1].reshape(-1, 3)

    @staticmethod
    def own_translation(model):
        p70 = model.kid(b"Properties70")
        for p in (p70.elems if p70 else []):
            if p.props[0][1] == b"Lcl Translation":
                return np.array([q[1] for q in p.props[4:7]])
        return np.zeros(3)

    def save(self, path):
        write_fbx(path, self.root, self.ver, self.foot)


# =====================================================================================
# PZ script parsing with source spans (comments blanked so offsets stay valid)
# =====================================================================================

class Node:
    __slots__ = ("kind", "name", "start", "open", "end", "kids", "props", "parent")

    def __init__(self, header, start, open_, parent):
        parts = header.split(None, 1)
        self.kind = parts[0] if parts else ""
        self.name = parts[1].strip() if len(parts) > 1 else ""
        self.start, self.open, self.end = start, open_, None
        self.kids, self.props, self.parent = [], [], parent

    def get(self, key):
        for k, v, _, _ in self.props:
            if k == key:
                return v
        return None

    def all(self, key):
        return [v for k, v, _, _ in self.props if k == key]

    def child(self, kind, name=None):
        for n in self.kids:
            if n.kind == kind and (name is None or n.name == name):
                return n
        return None


def blank_comments(text):
    def rep(m):
        return re.sub(r"[^\n]", " ", m.group(0))
    text = re.sub(r"/\*.*?\*/", rep, text, flags=re.S)
    return re.sub(r"//[^\n]*", rep, text)


def parse_script(text):
    clean = blank_comments(text)
    root = Node("", 0, -1, None)
    stack, seg = [root], 0
    for i, ch in enumerate(clean):
        if ch == "{":
            raw = clean[seg:i]
            line = raw.rstrip().rsplit("\n", 1)[-1]
            hstart = i - len(raw) + raw.rstrip().rfind(line) + (len(line) - len(line.lstrip()))
            n = Node(line.strip(), hstart, i, stack[-1])
            stack[-1].kids.append(n)
            stack.append(n)
            seg = i + 1
        elif ch == "}":
            _stmt(stack[-1], clean, seg, i)
            n = stack.pop()
            n.end = i + 1
            if not stack:
                raise ValueError("unbalanced '}' at offset %d" % i)
            seg = i + 1
        elif ch == ",":
            _stmt(stack[-1], clean, seg, i)
            seg = i + 1
    if len(stack) != 1:
        raise ValueError("unbalanced '{' (unclosed %s %s)" % (stack[-1].kind, stack[-1].name))
    root.end = len(text)
    return root


def _stmt(node, clean, a, b):
    s = clean[a:b]
    if "=" in s:
        k, v = s.split("=", 1)
        node.props.append((k.strip(), v.strip(), a, b))


class ScriptIndex:
    def __init__(self, media_roots):
        self.media = [Path(m) for m in media_roots]
        self.models, self.vehicles, self.templates = {}, {}, {}
        self.files = {}
        for m in self.media:
            for f in sorted((m / "scripts").rglob("*.txt")):
                self._load(f)

    def _load(self, f):
        text = f.read_text(encoding="utf-8", errors="replace")
        try:
            root = parse_script(text)
        except ValueError as ex:
            print("WARN  %s: %s (file skipped)" % (f, ex))
            return
        self.files[f] = text
        for mod in (n for n in root.kids if n.kind == "module"):
            for n in mod.kids:
                rec = (f, mod, n)
                if n.kind == "model":
                    self.models.setdefault(n.name, rec)
                elif n.kind == "vehicle":
                    self.vehicles[n.name] = rec
                elif n.kind == "template" and n.name.startswith("vehicle "):
                    self.templates[n.name.split(None, 1)[1].strip()] = rec

    def text(self, rec):
        f, _, n = rec
        return self.files[f][n.start:n.end]

    def find_fbx(self, mesh_path):
        rel = mesh_path.replace("\\", "/").strip("/")
        for m in self.media:
            base = m / "models_X"
            cand = base / (rel + ".fbx")
            if cand.exists():
                return cand
            hit = _ci_lookup(base, rel.split("/"))
            if hit:
                return hit
        return None


def _ci_lookup(base, parts):
    cur = base
    for i, p in enumerate(parts):
        if not cur.is_dir():
            return None
        want = (p + ".fbx").lower() if i == len(parts) - 1 else p.lower()
        nxt = [c for c in cur.iterdir() if c.name.lower() == want]
        if not nxt:
            return None
        cur = nxt[0]
    return cur


# =====================================================================================
# Vehicle frame: raw FBX geometry axes -> (u across: -1 left..+1 right, v along: -1 rear..+1 front,
# w up: 0 bottom..1 top). Detected from part names, overridable with --frame.
# =====================================================================================

class Frame:
    def __init__(self, lo, hi, ia, sa, il, sl, iu, su):
        self.lo, self.hi = lo, hi
        self.c = (lo + hi) / 2
        self.ia, self.sa, self.il, self.sl, self.iu, self.su = ia, sa, il, sl, iu, su
        self.hw = (hi[ia] - lo[ia]) / 2
        self.hl = (hi[il] - lo[il]) / 2
        self.h = hi[iu] - lo[iu]
        self.bottom = lo[iu] if su > 0 else hi[iu]
        self.L = 2 * self.hl

    def to_uvw(self, p):
        return np.stack([self.sa * (p[:, self.ia] - self.c[self.ia]) / self.hw,
                         self.sl * (p[:, self.il] - self.c[self.il]) / self.hl,
                         self.su * (p[:, self.iu] - self.bottom) / self.h], axis=1)

    def scale(self):
        return np.array([self.hw, self.hl, self.h])

    def to_raw_disp(self, d):
        out = np.zeros_like(d)
        out[:, self.ia] = self.sa * d[:, 0] * self.hw
        out[:, self.il] = self.sl * d[:, 1] * self.hl
        out[:, self.iu] = self.su * d[:, 2] * self.h
        return out

    def describe(self):
        ax = "xyz"
        sg = lambda s: "+" if s > 0 else "-"
        return "right=%s%s front=%s%s up=%s%s" % (sg(self.sa), ax[self.ia], sg(self.sl), ax[self.il], sg(self.su), ax[self.iu])


def parse_frame(spec):
    out = {}
    for tok in spec.replace(",", " ").split():
        k, v = tok.split("=")
        sign = -1 if v[0] == "-" else 1
        out[k.strip().lower()] = ("xyz".index(v.strip("+-").lower()), sign)
    if set(out) != {"right", "front", "up"}:
        raise ValueError("--frame needs right=, front=, up= (e.g. 'right=+x front=+y up=+z')")
    return out


def detect_frame(geoms, body, override=None):
    bv = geoms[body]
    lo, hi = bv.min(0), bv.max(0)
    if override:
        (ia, sa), (il, sl), (iu, su) = override["right"], override["front"], override["up"]
        return Frame(lo, hi, ia, sa, il, sl, iu, su), "override"
    c, ext = (lo + hi) / 2, hi - lo

    def cen(*keys, exclude=()):
        sel = [g for n, g in geoms.items() if all(k in n.lower() for k in keys) and not any(x in n.lower() for x in exclude)]
        return np.concatenate(sel).mean(0) if sel else None

    notes = []
    ws = cen("windshield", exclude=("rear", "armor"))
    hood = cen("hood", exclude=("armor",))
    trunk = cen("trunk", exclude=("armor",))
    ldoor = cen("left", "door", exclude=("armor",))
    rdoor = cen("right", "door", exclude=("armor",))
    # Length is the longest axis; doors pin the side axis, windshield the up axis.
    il = int(np.argmax(ext))
    rest = [i for i in range(3) if i != il]
    door = ldoor if ldoor is not None else rdoor
    if door is not None:
        rel = np.abs((door - c) / ext)
        ia = max(rest, key=lambda i: rel[i])
        iu = [i for i in rest if i != ia][0]
        notes.append("side axis from doors")
    elif ws is not None:
        rel = np.abs((ws - c) / ext)
        iu = max(rest, key=lambda i: rel[i])
        ia = [i for i in rest if i != iu][0]
        notes.append("up axis from windshield")
    else:
        iu = min(rest, key=lambda i: ext[i])
        ia = [i for i in rest if i != iu][0]
        notes.append("axes GUESSED (longest=length, flattest=up)")
    if ws is not None:
        su = 1 if ws[iu] > c[iu] else -1
    elif hood is not None:
        su = 1 if hood[iu] > c[iu] else -1
    else:
        su = 1 if abs(lo[iu]) <= abs(hi[iu]) else -1
        notes.append("up sign GUESSED (floor nearest origin)")
    if hood is not None:
        sl = 1 if hood[il] > c[il] else -1
    elif trunk is not None:
        sl = -1 if trunk[il] > c[il] else 1
    elif ws is not None:
        sl = 1 if ws[il] > c[il] else -1
    else:
        sl = 1
        notes.append("front GUESSED +")
    if ldoor is not None:
        sa = -1 if ldoor[ia] > c[ia] else 1
    elif rdoor is not None:
        sa = 1 if rdoor[ia] > c[ia] else -1
    else:
        sa = 1
        notes.append("side GUESSED (left = -%s)" % "xyz"[ia])
    return Frame(lo, hi, ia, sa, il, sl, iu, su), ", ".join(notes)


# =====================================================================================
# Crash fields in frame units. Input uvw (N,3); output displacement in (half-width, half-length,
# height) units. Impact fields use proportions of each vehicle's body bounds.
# =====================================================================================

def sstep(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


class Field:
    def __init__(self, frame, variant, seed, intensity=1.0):
        self.f, self.variant, self.k = frame, variant, intensity
        rng = np.random.default_rng(seed)
        n = 7
        d = rng.normal(size=(n, 3))
        self.wdir = d / np.linalg.norm(d, axis=1, keepdims=True)
        self.wfreq = 2 * np.pi / (0.068 * rng.uniform(0.7, 1.4, n))
        self.wphase = rng.uniform(0, 2 * np.pi, (n, 3))

    def metric(self, q):
        # Isotropic position in body-length units.
        return q * self.f.scale()[None, :] / self.f.L

    def wrinkle(self, q):
        p = self.metric(q)
        out = np.zeros_like(q)
        for k in range(len(self.wfreq)):
            arg = (p @ self.wdir[k]) * self.wfreq[k]
            out += np.sin(arg[:, None] + self.wphase[k][None, :])
        return out / np.sqrt(len(self.wfreq))

    def metric_to_frame(self, dm):
        return dm * self.f.L / self.f.scale()[None, :]

    def __call__(self, raw):
        q = self.f.to_uvw(raw)
        d = getattr(self, "_" + self.variant.lower())(q)
        return self.f.to_raw_disp(d * self.k)

    def frame_disp(self, q):
        return getattr(self, "_" + self.variant.lower())(q) * self.k

    def _end(self, q, rear):
        u, v, w = q[:, 0], q[:, 1], q[:, 2]
        if rear:
            v = -v
        s = sstep(0.375 if rear else 0.32, 1.0, v)
        hit = u if rear else -u
        bias = 1.0 + (0.30 if rear else 0.35) * hit
        d = np.zeros_like(q)
        d[:, 1] = -(0.186 if rear else 0.21) * bias * s
        corner = np.clip(hit, 0, 1) ** 2
        lat = -1.0 if rear else 1.0
        d[:, 0] = lat * (0.046 if rear else 0.057) * s * s + lat * (0.057 if rear else 0.069) * s * s * corner
        top = sstep(0.39, 0.58, w)
        c1, c2 = (0.722, 0.896) if rear else (0.665, 0.864)
        tent = 0.116 * np.exp(-((v - c1) / 0.099) ** 2) + 0.053 * np.exp(-((v - c2) / 0.074) ** 2)
        d[:, 2] = tent * top * (0.6 + 0.4 * np.cos(np.pi * u * 0.8)) - 0.053 * s ** 3
        wr = self.wrinkle(q)
        d += (s[:, None] * wr) * np.array([0.0143, 0.002, 0.0132])
        if rear:
            d[:, 1] = -d[:, 1]
        return d

    def _front(self, q):
        return self._end(q, False)

    def _rear(self, q):
        return self._end(q, True)

    def _flank(self, q, right):
        q = q.copy()
        if right:
            q[:, 0] = -q[:, 0]
        u, v, w = q[:, 0], q[:, 1], q[:, 2]
        vc = -0.12 if right else 0.095
        gy = np.exp(-((v - vc) / 0.248) ** 2)
        gz = 0.35 + 0.65 * np.exp(-((w - 0.42) / 0.30) ** 2)
        m = np.clip(-u, 0, 1) ** 1.6
        d = np.zeros_like(q)
        d[:, 0] = 0.24 * gy * gz * m + 0.051 * np.exp(-((v - vc) / 0.74) ** 2)
        d[:, 2] = -0.037 * gy * sstep(0.79, 1.0, w) * np.clip(-u + 0.3, 0, 1)
        d += ((gy * m)[:, None] * self.wrinkle(q)) * np.array([0.0114, 0.002, 0.0105])
        if right:
            d[:, 0] = -d[:, 0]
        return d

    def _left(self, q):
        return self._flank(q, False)

    def _right(self, q):
        return self._flank(q, True)

    def _roof(self, q):
        u, v, w = q[:, 0], q[:, 1], q[:, 2]
        s = sstep(0.526, 1.0, w)
        cabin = sstep(-0.673, -0.475, v) * (1.0 - sstep(0.318, 0.517, v))
        d = np.zeros_like(q)
        d[:, 2] = -0.168 * (1.0 + 0.35 * u) * s * cabin
        d[:, 0] = 0.069 * s * cabin
        d += ((s * cabin)[:, None] * self.wrinkle(q)) * np.array([0.0114, 0.005, 0.0105])
        # Rollover dents: (u, v, w, radius, depth) radius/depth in body lengths.
        spots = [(-0.91, 0.76, 0.47, 0.05, 0.015), (0.91, -0.72, 0.53, 0.05, 0.012),
                 (0.23, 0.62, 0.63, 0.06, 0.015), (-0.34, -0.77, 0.68, 0.05, 0.012),
                 (0.97, 0.27, 0.42, 0.05, 0.011), (-0.97, -0.28, 0.47, 0.05, 0.010)]
        p = self.metric(q)
        dm = np.zeros_like(q)
        for su, sv, sw, r, a in spots:
            c = self.metric(np.array([[su, sv, sw]]))[0]
            inward = -np.array([c[0], 0.0, c[2] - self.metric(np.array([[0, 0, 0.45]]))[0][2]])
            inward /= np.linalg.norm(inward)
            g = np.exp(-np.sum((p - c) ** 2, axis=1) / (r * r))
            dm += a * g[:, None] * inward[None, :]
        return d + self.metric_to_frame(dm)


# =====================================================================================
# Geometry deformation
# =====================================================================================

def jacobian(fn, verts, scale):
    h = scale * 2.5e-4
    J = np.zeros((len(verts), 3, 3))
    for i in range(3):
        e = np.zeros(3)
        e[i] = h
        J[:, :, i] = (fn(verts + e) - fn(verts - e)) / (2 * h)
    return J + np.eye(3)[None]


def _layer_direct(le, key, pvi):
    """Return per-polygon-vertex (N,3) data, expanding ByVertice/IndexToDirect to Direct."""
    mapping = bytes(le.kid(b"MappingInformationType").props[0][1])
    ref = bytes(le.kid(b"ReferenceInformationType").props[0][1])
    data = le.kid(key).props[0][1].reshape(-1, 3).astype(np.float64)
    if ref == b"IndexToDirect":
        idx = le.kid(key + b"Index") or le.kid(key[:-1] + b"Index")
        data = data[idx.props[0][1]]
    vid = np.where(pvi < 0, ~pvi, pvi)
    if mapping in (b"ByVertice", b"ByVertex"):
        data = data[vid]
    elif mapping != b"ByPolygonVertex":
        raise ValueError("unsupported %s mapping %r" % (key.decode(), mapping))
    return data, vid


def _layer_store(le, key, data):
    le.kid(b"MappingInformationType").props[0][1] = b"ByPolygonVertex"
    le.kid(b"ReferenceInformationType").props[0][1] = b"Direct"
    le.elems = [e for e in le.elems if not e.id.endswith(b"Index") and e.id != key + b"W"]
    le.kid(key).props[0][1] = data.reshape(-1).astype(np.float64)


def deform_geometry(geom, fn, scale):
    ve = geom.kid(b"Vertices")
    verts = ve.props[0][1].reshape(-1, 3).astype(np.float64)
    J = jacobian(fn, verts, scale)
    det = np.linalg.det(J)
    pvi = geom.kid(b"PolygonVertexIndex").props[0][1].astype(np.int64)
    JinvT = np.transpose(np.linalg.inv(J), (0, 2, 1))
    for le in geom.kids(b"LayerElementNormal"):
        n, vid = _layer_direct(le, b"Normals", pvi)
        n = np.einsum("kij,kj->ki", JinvT[vid], n)
        _layer_store(le, b"Normals", n / np.linalg.norm(n, axis=1, keepdims=True))
    for tag, key in ((b"LayerElementTangent", b"Tangents"), (b"LayerElementBinormal", b"Binormals")):
        for le in geom.kids(tag):
            t, vid = _layer_direct(le, key, pvi)
            t = np.einsum("kij,kj->ki", J[vid], t)
            _layer_store(le, key, t / np.linalg.norm(t, axis=1, keepdims=True))
    ve.props[0][1] = (verts + fn(verts)).reshape(-1)
    return det.min()


def min_det(fn, verts, scale):
    return np.linalg.det(jacobian(fn, verts, scale)).min()


# =====================================================================================
# Script generation helpers
# =====================================================================================

NUM = r"-?\d+(?:\.\d+)?f?"


def edit_vec(text, node, key, fn):
    """Rewrite 'key = n n n,' among node's direct props in text; returns new text."""
    for k, v, a, b in node.props:
        if k == key:
            vals = [float(t.rstrip("f")) for t in v.split()]
            new = " ".join("%.4f" % x for x in fn(vals))
            seg = text[a:b]
            i = seg.index("=") + 1
            return text[:a] + seg[:i] + " " + new + text[b:]
    raise KeyError(key)


def try_vec(node, key):
    v = node.get(key)
    return [float(t.rstrip("f")) for t in v.split()] if v else None


class Mapper:
    """Script units <-> frame uvw using the vehicle's extents (length) and centre of mass."""

    def __init__(self, veh, frame):
        ext = try_vec(veh, "extents") or try_vec(veh, "physicsChassisShape")
        if not ext:
            raise ValueError("vehicle has no extents")
        self.k = ext[2] / frame.L
        com = try_vec(veh, "centerOfMassOffset") or [0.0, 0.0, 0.0]
        self.cx, self.cz = com[0], com[2]
        self.f = frame
        self.halfL = ext[2] / 2
        self.height = ext[1]

    def uv(self, x, z):
        return (-(x - self.cx) / (self.f.hw * self.k), (z - self.cz) / (self.f.hl * self.k))

    def disp_xz(self, field, x, z, w=0.3):
        u, v = self.uv(x, z)
        q = np.array([[np.clip(u, -1, 1), np.clip(v, -1, 1), w]])
        d = field.frame_disp(q)[0]
        return -d[0] * self.f.hw * self.k, d[1] * self.f.hl * self.k, d[2] * self.f.h * self.k


# =====================================================================================
# Generator
# =====================================================================================

WRECK_PART = "\n\t\tpart SCWreck\n\t\t{\n\t\t\tcategory = nodisplay,\n\n\t\t\tlua\n\t\t\t{\n" \
             "\t\t\t\tcreate = SCWrecks.Create,\n\t\t\t\tcheckEngine = SCWrecks.CheckEngine,\n\t\t\t}\n\t\t}\n"


class Generator:
    def __init__(self, index, out_media, dry=False, fbx_dir="vehicles/Wrecks", name_format=None,
                 overwrite_names=False):
        self.ix, self.out, self.dry = index, Path(out_media), dry
        self.fbx_dir = fbx_dir.strip("/\\")
        self.name_format = name_format or NAME_FORMAT
        self.overwrite_names = overwrite_names
        self.names = {}         # wreck vehicle name -> {lang: display}
        self.scenes = {}
        self.fbx_done = {}      # (fbx, variant) -> intensity used
        self.frames = {}
        self.strength = {}

    def scene(self, path):
        if path not in self.scenes:
            self.scenes[path] = FbxScene(path)
        return self.scenes[path]

    def model_info(self, name):
        rec = self.ix.models.get(name)
        if not rec:
            return None
        mesh = rec[2].get("mesh")
        if not mesh:
            return None
        path, _, sub = mesh.partition("|")
        return {"rec": rec, "mesh": mesh, "path": path.strip(), "sub": sub.strip()}

    def collect_refs(self, veh):
        """[(partName, modelId, modelFile, offset, fromTemplate)] for every part model in vehicle + templates."""
        refs = []

        def scan_parts(container, from_tpl, only_part=None):
            for p in container.kids:
                if p.kind != "part" or (only_part and p.name != only_part):
                    continue
                for m in p.kids:
                    if m.kind == "model" and m.get("file"):
                        refs.append((p.name, m.name, m.get("file"), try_vec(m, "offset") or [0, 0, 0], from_tpl))
        scan_parts(veh, False)
        for t in veh.all("template"):
            tname, _, rest = t.partition("/")
            rec = self.ix.templates.get(tname)
            if not rec:
                continue
            part = rest.split("/", 1)[1] if rest.startswith("part/") else None
            scan_parts(rec[2], True, part)
        return refs

    def run(self, vname, variants, intensity=1.0, frame_override=None):
        if "SC" not in vname:
            raise ValueError("%s: wreck generation requires SC in the vehicle name" % vname)
        rec = self.ix.vehicles[vname]
        f, mod, veh = rec
        main = veh.child("model")
        if not main or not main.get("file"):
            raise ValueError("%s: no main model" % vname)
        body = self.model_info(main.get("file"))
        if not body:
            raise ValueError("%s: main model '%s' not defined" % (vname, main.get("file")))
        body_fbx = self.ix.find_fbx(body["path"])
        if not body_fbx:
            raise ValueError("%s: FBX for '%s' not found under models_X" % (vname, body["path"]))
        bsc = self.scene(body_fbx)
        geoms = {n: FbxScene.verts(g) for n, (g, _) in bsc.geoms.items() if len(FbxScene.verts(g))}
        body_geom = body["sub"] or max(geoms, key=lambda n: len(geoms[n]))
        if body_geom not in geoms:
            raise ValueError("%s: sub-mesh '%s' not in %s" % (vname, body_geom, body_fbx.name))
        ckey = (body_fbx, repr(frame_override))
        if ckey not in self.frames:
            self.frames[ckey] = detect_frame(geoms, body_geom, frame_override)
        frame, how = self.frames[ckey]
        lo, hi = frame.lo, frame.hi
        pad = (hi - lo) * 0.15
        log = ["%s: %s  [%s; %s]" % (vname, body_fbx.name, frame.describe(), how)]

        # Which models get wreck copies: body FBX models + in-frame FBXs; never tires/wheels.
        deform_models = {main.get("file"): body}
        fbx_set = {body_fbx: body["path"]}
        for part, mid, mfile, off, tpl in self.collect_refs(veh):
            if part.lower().startswith("tire") or mfile in deform_models:
                continue
            info = self.model_info(mfile)
            if not info:
                log.append("  WARN model '%s' (part %s) not defined; left as-is" % (mfile, part))
                continue
            fx = self.ix.find_fbx(info["path"])
            if not fx:
                log.append("  WARN FBX '%s' missing; part %s left undamaged" % (info["path"], part))
                continue
            if fx != body_fbx:
                if any(abs(o) > 1e-6 for o in off):
                    continue
                sc = self.scene(fx)
                vs = [FbxScene.verts(g) for g, _ in sc.geoms.values() if len(FbxScene.verts(g))]
                if not vs:
                    continue
                allv = np.concatenate(vs)
                if (allv.min(0) < lo - pad).any() or (allv.max(0) > hi + pad).any():
                    continue
                fbx_set[fx] = info["path"]
            deform_models[mfile] = info

        # Deform FBXs. Frame and strength are fixed per body FBX so shared meshes (police/civ) match.
        fields = {}
        incl = [v for n, v in geoms.items()
                if not (np.abs(FbxScene.own_translation(bsc.geoms[n][1])).max() > 1e-9 and n != body_geom)]
        allv = np.concatenate(incl).astype(np.float64)
        for var in variants:
            seed = sum(body_fbx.name.lower().encode()) * 31 + VARIANTS.index(var)
            skey = (body_fbx, var, intensity, repr(frame_override))
            if skey not in self.strength:
                k = intensity
                field = Field(frame, var, seed, k)
                while min_det(field, allv, frame.L) < 0.15:
                    k *= 0.8
                    if k < 0.2:
                        raise RuntimeError("%s: geometry folds even at low intensity (check --frame)" % var)
                    field = Field(frame, var, seed, k)
                self.strength[skey] = k
            k = self.strength[skey]
            field = Field(frame, var, seed, k)
            if k != intensity:
                log.append("  %s: intensity reduced to %.2f to avoid folding" % (var, k))
            fields[var] = field
            for fx in fbx_set:
                key = (fx, body_fbx, var)
                if key in self.fbx_done:
                    continue
                self.fbx_done[key] = k
                sc = FbxScene(fx)
                dets = []
                for gname, (g, model) in sc.geoms.items():
                    if np.abs(FbxScene.own_translation(model)).max() > 1e-9 and fx == body_fbx and gname != body_geom:
                        continue
                    v = FbxScene.verts(g)
                    if not len(v):
                        continue
                    if fx != body_fbx and ((v.min(0) < lo - pad).any() or (v.max(0) > hi + pad).any()):
                        continue
                    dets.append(deform_geometry(g, field, frame.L))
                dst, _ = self.out_fbx(fx, body_fbx, var)
                if not self.dry:
                    sc.save(dst)
                log.append("  %-5s %s  min det %.2f" % (var, dst.name, min(dets) if dets else 1.0))

        for info in deform_models.values():
            info["fbx"] = self.ix.find_fbx(info["path"])
        script = self.build_script(rec, variants, deform_models, fields, frame, body_fbx)
        dst = self.out_script(f, vname)
        if not self.dry:
            dst.parent.mkdir(parents=True, exist_ok=True)
            with open(dst, "w", encoding="utf-8", newline="\r\n") as fh:
                fh.write(script)
        log.append("  script %s" % dst)
        self.names.update({vname + "Smashed" + v: vname for v in variants})
        return log

    def out_fbx(self, fx, body, var):
        """(output path, mesh reference) for fx deformed in body's frame."""
        stem = fx.stem + ("" if fx == body else "_" + body.stem) + "_Smashed" + var
        if self.fbx_dir:
            reldir = Path(self.fbx_dir)
        else:
            reldir = None
            for m in self.ix.media:
                try:
                    reldir = fx.parent.relative_to(m / "models_X")
                    break
                except ValueError:
                    continue
            if reldir is None:
                raise ValueError("%s is outside every --media models_X" % fx)
        return self.out / "models_X" / reldir / (stem + fx.suffix), (reldir / stem).as_posix()

    def out_script(self, src_file, vname):
        """Wreck script goes in a 'Wrecks' folder beside the base script's folder (or inside it)."""
        for m in self.ix.media:
            try:
                rel = src_file.relative_to(m / "scripts")
                break
            except ValueError:
                continue
        else:
            rel = Path("vehicles") / src_file.name
        src_root = [m for m in self.ix.media if (m / "scripts" / rel).exists()]
        sib = rel.parent.parent / "Wrecks"
        use = sib if src_root and (src_root[0] / "scripts" / sib).is_dir() else rel.parent / "Wrecks"
        return self.out / "scripts" / use / ("%sSmashed.txt" % vname)

    def write_translations(self, log):
        """Insert IGUI_VehicleName<Wreck> after its base entry in every IG_UI.json naming the base."""
        roots = [self.out] + [m for m in self.ix.media if m != self.out]
        langs = {}
        for r in roots:
            for j in sorted((r / "lua" / "shared" / "Translate").glob("*/IG_UI.json")):
                langs.setdefault(j.parent.name, j)
        if not langs:
            log.append("WARN  no lua/shared/Translate/*/IG_UI.json found; names not written")
            return
        for lang, src in langs.items():
            raw = src.read_bytes()
            data = json.loads(raw.decode("utf-8-sig"))
            out, added, missing = {}, 0, set()
            pending = {}
            for wreck, base in self.names.items():
                bkey = "IGUI_VehicleName" + base
                if bkey not in data:
                    missing.add(base)
                    continue
                wkey = "IGUI_VehicleName" + wreck
                if wkey in data and not self.overwrite_names:
                    continue
                side = SIDE_LABEL[wreck[len(base) + len("Smashed"):]]
                pending.setdefault(bkey, []).append((wkey, self.name_format.format(base=data[bkey], side=side)))
            redo = {w for lst in pending.values() for w, _ in lst}
            for k, v in data.items():
                if k in redo:
                    continue
                out[k] = v
                for wkey, val in sorted(pending.get(k, []), key=lambda t: _side_order(t[0])):
                    out[wkey] = val
                    added += 1
            for base in sorted(missing):
                log.append("WARN  %s: no IGUI_VehicleName%s in %s/IG_UI.json; wreck names skipped" % (base, base, lang))
            dst = self.out / "lua" / "shared" / "Translate" / lang / "IG_UI.json"
            text = json.dumps(out, indent=2, ensure_ascii=False) + ("\n" if raw.rstrip(b"\r\n") != raw else "")
            if b"\r\n" in raw:
                text = text.replace("\n", "\r\n")
            if not self.dry and added:
                dst.parent.mkdir(parents=True, exist_ok=True)
                dst.write_bytes(text.encode("utf-8"))
            log.append("  %s/IG_UI.json: %d name(s) %s" % (lang, added, "added" if not self.dry else "would be added"))

    def build_script(self, rec, variants, deform_models, fields, frame, body_fbx):
        f, mod, veh = rec
        vname = veh.name
        src = self.ix.files[f]
        vtext = src[veh.start:veh.end]
        imports = mod.child("imports")
        out = ["module %s\n{\n" % mod.name]
        if imports:
            out.append("\t" + src[imports.start:imports.end] + "\n\n")
        for var in variants:
            tag = "Smashed" + var
            rename = {m: "%s_%s_%s" % (vname, m, tag) for m in deform_models}
            for m, info in deform_models.items():
                mtext = self.ix.text(info["rec"])
                _, ref = self.out_fbx(info["fbx"], body_fbx, var)
                mesh_new = ref + ("|" + info["sub"] if info["sub"] else "")
                mtext = re.sub(r"^model\s+%s" % re.escape(m), "model " + rename[m], mtext, count=1)
                mtext = re.sub(r"(mesh\s*=\s*)[^,\n]+", lambda mm: mm.group(1) + mesh_new, mtext, count=1)
                out.append("\t" + mtext + "\n\n")
            out.append("\t" + self.wreck_vehicle(vtext, vname, var, rename, fields[var], frame) + "\n\n")
        out.append("}\n")
        return "".join(out)

    def wreck_vehicle(self, vtext, vname, var, rename, field, frame):
        tag = "Smashed" + var
        node = parse_script("module M {\n" + vtext + "\n}").kids[0].kids[0]
        base = len("module M {\n")
        text = "module M {\n" + vtext + "\n}"
        mp = Mapper(node, frame)
        edits = []   # (node, key, fn) applied back-to-front

        def ed(n, key, fn):
            if n is not None and n.get(key) is not None:
                edits.append((n, key, fn))

        main = node.child("model")
        ed(main, "file", None)
        for p in node.kids:
            if p.kind == "part":
                for m in p.kids:
                    if m.kind == "model" and m.get("file") in rename:
                        edits.append((m, "file", None))
            elif p.kind == "wheel" or (p.kind == "attachment"):
                def wheel(o, _f=field):
                    dx, dz, _ = mp.disp_xz(_f, o[0], o[2])
                    return [o[0] + dx, o[1], o[2] + dz]
                ed(p, "offset", wheel)
            elif p.kind == "area":
                def area(a, _f=field):
                    dx, dz, _ = mp.disp_xz(_f, a[0], a[1])
                    return [a[0] + dx, a[1] + dz] + a[2:]
                ed(p, "xywh", area)

        if var in ("Front", "Rear"):
            _, tip, _ = mp.disp_xz(field, 0.0, mp.cz + (mp.halfL if var == "Front" else -mp.halfL))
            short, shift = abs(tip), tip / 2.0
            ed(node, "extents", lambda e: [e[0], e[1], e[2] - short])
            ed(node, "physicsChassisShape", lambda e: [e[0], e[1], e[2] - short])
            ed(node, "centerOfMassOffset", lambda e: [e[0], e[1], e[2] + shift])
            ed(node, "shadowExtents", lambda e: [e[0], e[1] - short])
            ed(node, "shadowOffset", lambda e: [e[0], e[1] + shift])
            for b in (k for k in node.kids if k.kind == "physics" and k.name == "box"):
                o, e = try_vec(b, "offset"), try_vec(b, "extents")
                if not o or not e:
                    continue
                end = o[2] + e[2] / 2 if var == "Front" else o[2] - e[2] / 2
                limit = mp.cz + (0.6 if var == "Front" else -0.6) * mp.halfL
                if (var == "Front" and end > limit) or (var == "Rear" and end < limit):
                    ed(b, "extents", lambda v: [v[0], v[1], max(v[2] - short, 0.1)])
                    ed(b, "offset", lambda v: [v[0], v[1], v[2] + shift])
        if var == "Roof":
            q = np.array([[0.0, 0.0, 1.0]])
            drop = -field.frame_disp(q)[0][2] * frame.h * mp.k
            ed(node, "extents", lambda e: [e[0], e[1] - drop, e[2]])
            ed(node, "physicsChassisShape", lambda e: [e[0], e[1] - drop, e[2]])
            for b in (k for k in node.kids if k.kind == "physics" and k.name == "box"):
                o, e = try_vec(b, "offset"), try_vec(b, "extents")
                if o and e and o[1] + e[1] / 2 > 0.6 * mp.height:
                    ed(b, "extents", lambda v: [v[0], v[1] - drop, v[2]])
                    ed(b, "offset", lambda v: [v[0], v[1] - drop / 2.0, v[2]])

        # Apply back-to-front so spans stay valid.
        flat = []
        for n, key, fn in edits:
            for k, v, a, b in n.props:
                if k == key:
                    flat.append((a, b, n, key, fn))
                    break
        for a, b, n, key, fn in sorted(flat, key=lambda t: -t[0]):
            if fn is None:
                newv = rename.get(n.get(key), n.get(key))
                seg = text[a:b]
                i = seg.index("=") + 1
                text = text[:a] + seg[:i] + " " + newv + text[b:]
            else:
                text = edit_vec(text, n, key, fn)

        # Template-sourced part models that use deformed meshes: override by part/model id.
        overrides = []
        for part, mid, mfile, off, tpl in self.collect_refs(self.ix.vehicles[vname][2]):
            if tpl and mfile in rename and "*" not in part:
                overrides.append("\n\t\tpart %s\n\t\t{\n\t\t\tmodel %s\n\t\t\t{\n\t\t\t\tfile = %s,\n\t\t\t}\n\t\t}\n"
                                 % (part, mid, rename[mfile]))
        vt = text[base:len(text) - 2]
        close = vt.rindex("}")
        vt = vt[:close].rstrip("\t") + "".join(overrides) + WRECK_PART + "\t}"
        vt = re.sub(r"^vehicle\s+%s" % re.escape(vname), "vehicle %s%s" % (vname, tag), vt, count=1)
        return vt


# =====================================================================================
# CLI
# =====================================================================================

def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--media", action="append", default=[], help="media root to index (repeatable; first = default output)")
    ap.add_argument("--vehicles", nargs="*", default=[], help="vehicle names or globs (e.g. 'SC_*')")
    ap.add_argument("--variants", default=",".join(VARIANTS), help="comma list of %s" % ",".join(VARIANTS))
    ap.add_argument("--intensity", type=float, default=1.0, help="damage scale (auto-reduced if geometry would fold)")
    ap.add_argument("--frame", help="force axes, e.g. 'right=+x front=+y up=+z' (raw FBX geometry axes)")
    ap.add_argument("--out", help="output media root (default: first --media)")
    ap.add_argument("--config", help="JSON: {media:[], out:'', variants:[], exclude:[], fbx_dir:'', name_format:'', "
                                     "vehicles:{name|glob: {intensity, variants, frame}}}")
    ap.add_argument("--exclude", nargs="*", default=[], help="globs to skip (e.g. '*Trailer*')")
    ap.add_argument("--fbx-dir", default="vehicles/Wrecks", help="wreck FBX folder under models_X ('' = beside source FBX)")
    ap.add_argument("--name-format", default=NAME_FORMAT, help="display name; {base}, {side} (default %(default)r)")
    ap.add_argument("--no-names", action="store_true", help="don't touch IG_UI.json")
    ap.add_argument("--overwrite-names", action="store_true", help="replace existing wreck names in IG_UI.json")
    ap.add_argument("--dry-run", action="store_true", help="report only, write nothing")
    ap.add_argument("--list", action="store_true", help="list indexed vehicles and exit")
    a = ap.parse_args(argv)

    cfg = json.loads(Path(a.config).read_text()) if a.config else {}
    media = a.media or cfg.get("media", [])
    if not media:
        ap.error("no --media given")
    ix = ScriptIndex(media)
    if a.list:
        for n in sorted(ix.vehicles):
            print(n)
        return 0
    base_variants = [v.strip() for v in (cfg.get("variants") or a.variants.split(","))]
    for v in base_variants:
        if v not in VARIANTS:
            ap.error("unknown variant %s" % v)

    jobs = {}
    patterns = {p: {} for p in a.vehicles}
    patterns.update(cfg.get("vehicles", {}))
    for pat, opts in patterns.items():
        matched = [n for n in ix.vehicles if fnmatch.fnmatchcase(n, pat) and not SKIP_SUFFIX.search(n)
                   and not any(fnmatch.fnmatchcase(n, x) for x in a.exclude + cfg.get("exclude", []))]
        hits = [n for n in matched if "SC" in n]
        for n in matched:
            if "SC" not in n:
                print("SKIP  %s: wreck generation requires SC in the vehicle name" % n)
        if not hits:
            print("WARN  '%s' matched no vehicle" % pat)
        for n in hits:
            jobs.setdefault(n, {}).update(opts)
    if not jobs:
        ap.error("nothing to do (use --vehicles or --config)")

    gen = Generator(ix, a.out or cfg.get("out") or media[0], a.dry_run,
                    cfg.get("fbx_dir", a.fbx_dir), cfg.get("name_format", a.name_format), a.overwrite_names)
    failed = 0
    for name in sorted(jobs):
        o = jobs[name]
        try:
            fr = o.get("frame") or a.frame
            log = gen.run(name, o.get("variants", base_variants),
                          float(o.get("intensity", a.intensity)), parse_frame(fr) if fr else None)
            print("\n".join(log))
        except Exception as ex:
            failed += 1
            print("ERROR %s: %s" % (name, ex))
    if not a.no_names and gen.names:
        tlog = []
        gen.write_translations(tlog)
        print("\n".join(tlog))
    print("\n%d vehicle(s) processed, %d failed%s" % (len(jobs) - failed, failed, " (dry run)" if a.dry_run else ""))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
