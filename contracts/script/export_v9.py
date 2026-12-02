#!/usr/bin/env python3
"""v9 art blob: eye templates, invert map, uint32 mixed-radix catalog,
English labels, and a contract-identical SVG emitter (40×40 viewBox,
per-color scanline patterns, 2D merged rects)."""
from __future__ import annotations

import importlib.util
import json
import sys
from collections import Counter
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("export_v8", HERE / "export_v8.py")
v8 = importlib.util.module_from_spec(spec)
spec.loader.exec_module(v8)

CAN = v8.CAN
CELL = v8.CELL
SOLID_DARK = v8.SOLID_DARK
KIND_EMPTY, KIND_BBOX, KIND_RLE = v8.KIND_EMPTY, v8.KIND_BBOX, v8.KIND_RLE
CATALOG_N = v8.CATALOG_N
CATALOG_SEED = v8.CATALOG_SEED
DATA, FIX, ROOT = v8.DATA, v8.FIX, v8.ROOT

IRIS_A, IRIS_B = 254, 255
YELLOW_A = (245, 212, 49)
YELLOW_B = (251, 214, 12)

RADIX = [
    ("bg", 2),
    ("clothing", 12),
    ("eyes", 37),
    ("hat", 11),
    ("hair", 6),
    ("mouth", 8),
    ("accessory", 4),
    ("collar", 6),
    ("prop", 5),
    ("glasses", 7),
    ("tier", 5),
]

# Label groups in on-chain order.
# 0 bg, 1 clothing, 2 eye shape, 3 eye color, 4 hat, 5 hair, 6 mouth,
# 7 acc, 8 collar, 9 prop, 10 glasses, 11 rarity, 12 sparkle
LABEL_GROUPS = [
    [
        "Background", "Clothing", "Eyes", "Eye Color", "Headwear", "Hair",
        "Mouth", "Accessory", "Collar", "Prop", "Glasses", "Rarity", "Sparkle",
    ],
    [v8.DISPLAY_VALUES["bg"][k] for k in v8.BG_KEYS],
    [v8.DISPLAY_VALUES["clothing"][k] for k in v8.CLOTHING_KEYS],
    [v8.DISPLAY_VALUES["eye_shape"][s] for s in ["closed"] + v8.EYE_SHAPES],
    [v8.DISPLAY_VALUES["eye_color"][c] for c in v8.EYE_COLORS],
    [v8.DISPLAY_VALUES["hat"][k] for k in v8.HAT_KEYS],
    [v8.DISPLAY_VALUES["hair"][k] for k in v8.HAIR_KEYS],
    [v8.DISPLAY_VALUES["mouth"][k] for k in v8.MOUTH_KEYS],
    [v8.DISPLAY_VALUES["accessory"][k] for k in v8.ACC_KEYS],
    [v8.DISPLAY_VALUES["collar"][k] for k in v8.COLLAR_KEYS],
    [v8.DISPLAY_VALUES["prop"][k] for k in v8.PROP_KEYS],
    [v8.DISPLAY_VALUES["glasses"][k] for k in v8.GLASSES_KEYS],
    [v8.DISPLAY_VALUES["rarity"][k] for k in v8.TIER_KEYS],
    [v8.DISPLAY_VALUES["sparkle"][k] for k in ["none", "none", "rare", "epic", "legendary"]],
]


def _ids(spec: dict, rarity: dict | None = None) -> dict:
    r = rarity or v8.rarity_of(spec)
    return {
        "bg": v8.BG_KEYS.index(spec.get("bg", "plain")),
        "clothing": v8.CLOTHING_KEYS.index(spec.get("clothing", "solid")),
        "eyes": v8.EYE_KEYS.index(spec["eyes"]),
        "hat": v8.HAT_KEYS.index(spec.get("hat", "none")),
        "hair": v8.HAIR_KEYS.index(spec.get("hair", "none")),
        "mouth": v8.MOUTH_KEYS.index(spec.get("mouth", "smile")),
        "accessory": v8.ACC_KEYS.index(spec.get("accessory", "none")),
        "collar": v8.COLLAR_KEYS.index(spec.get("collar", "none")),
        "prop": v8.PROP_KEYS.index(spec.get("prop", "none")),
        "glasses": v8.GLASSES_KEYS.index(spec.get("glasses", "none")),
        "tier": v8.TIER_KEYS.index(r["tier"]),
    }


def pack32(spec: dict, rarity: dict | None = None) -> int:
    ids = _ids(spec, rarity)
    t = 0
    for k, r in RADIX:
        t = t * r + ids[k]
    return t


def unpack32(packed: int) -> dict:
    t = int(packed)
    out = {}
    for k, r in reversed(RADIX):
        out[k] = t % r
        t //= r
    if t != 0:
        raise ValueError("packed overflow")
    return out


def pack_u32s(values: list[int]) -> bytes:
    return b"".join(v.to_bytes(4, "big") for v in values)


def encode_labels(groups: list[list[str]]) -> bytes:
    # u16 offsets (relative to start of this blob) for each group, then bodies
    bodies = []
    for vals in groups:
        b = bytearray([len(vals)])
        for s in vals:
            raw = s.encode("ascii")
            if len(raw) > 255:
                raise SystemExit(f"label too long: {s}")
            b.append(len(raw))
            b.extend(raw)
        bodies.append(bytes(b))
    header_len = 2 * len(groups)
    out = bytearray(header_len)
    cur = header_len
    for i, body in enumerate(bodies):
        out[i * 2] = (cur >> 8) & 0xFF
        out[i * 2 + 1] = cur & 0xFF
        out.extend(body)
        cur += len(body)
    return bytes(out)


def collect_palette(arrays: list[np.ndarray | None]) -> list[tuple[int, int, int]]:
    seen: dict[tuple[int, int, int], int] = {}
    for a in arrays:
        if a is None:
            continue
        ys, xs = np.where(a[:, :, 3] > 0)
        for y, x in zip(ys, xs):
            c = (int(a[y, x, 0]), int(a[y, x, 1]), int(a[y, x, 2]))
            seen.setdefault(c, 0)
            seen[c] += 1
    colors = list(seen.keys())
    # add exact inverses so negative glasses stay in-palette
    extras = []
    have = set(colors)
    for r, g, b in colors:
        inv = (255 - r, 255 - g, 255 - b)
        if inv not in have:
            extras.append(inv)
            have.add(inv)
    return colors + extras


def eye_template(shape: str, packs: dict) -> np.ndarray:
    """Yellow-based template. Iris A/B are tagged later, not in the RGBA."""
    return packs["eyes"][f"{shape}-yellow"].copy()


def index_layer_custom(a: np.ndarray | None, pal: dict, iris: bool) -> list[int]:
    pix = [0] * (CAN * CAN)
    if a is None:
        return pix
    ys, xs = np.where(a[:, :, 3] > 0)
    for y, x in zip(ys, xs):
        c = (int(a[y, x, 0]), int(a[y, x, 1]), int(a[y, x, 2]))
        if iris and c == YELLOW_A:
            pix[y * CAN + x] = IRIS_A
        elif iris and c == YELLOW_B:
            pix[y * CAN + x] = IRIS_B
        else:
            pix[y * CAN + x] = pal[c]
    return pix


def layer_table_v9(packs: dict) -> list[tuple[str, np.ndarray | None, bool]]:
    """(name, rgba or None, iris_template?)."""
    rows: list[tuple[str, np.ndarray | None, bool]] = []
    rows.append(("base", packs["base"], False))
    rows.append(("hat-knockout", packs["hat_ko"], False))
    rows.append(("bg-frame", packs["bgs"]["frame"], False))
    for k in v8.CLOTHING_KEYS:
        rows.append((f"clothing-{k}", packs["clothing"][k], False))
    for k in v8.HAT_KEYS:
        if k == "none":
            continue
        rows.append((f"hat-{k}", packs["hats"][k], False))
    for k in v8.HAIR_KEYS:
        if k == "none":
            continue
        rows.append((f"hair-{k}", packs["hairs"][k], False))
    for k in v8.MOUTH_KEYS:
        rows.append((f"mouth-{k}", packs["mouths"][k], False))
    rows.append(("accessory-peace", packs["accessories"]["peace"], False))
    rows.append(("accessory-tail", packs["accessories"]["tail"], False))
    for k in v8.COLLAR_KEYS:
        if k == "none":
            continue
        rows.append((f"collar-{k}", packs["collars"][k], False))
    for k in v8.PROP_KEYS:
        if k == "none":
            continue
        rows.append((f"prop-{k}", packs["props"][k], False))
    for k in v8.GLASSES_KEYS:
        if k == "none":
            continue
        frame, lens, inv = packs["glasses"][k]
        rows.append((f"glasses-{k}", frame, False))
    # shared lens mask from any neg style
    _, lens, _ = packs["glasses"]["shades-neg"]
    rows.append(("glasses-lens-mask", lens, False))
    rows.append(("eyes-closed", packs["eyes"]["closed"], False))
    for shape in v8.EYE_SHAPES:
        rows.append((f"eyes-{shape}", eye_template(shape, packs), True))
    for fx in ("rare", "epic", "legendary"):
        rows.append((f"fx-{fx}", packs["fx"][fx], False))
    return rows


def _hex(rgb) -> str:
    return "#{:02x}{:02x}{:02x}".format(*rgb)


def svg_from_indices(canvas: list[int], pal: list[tuple[int, int, int]]) -> str:
    """Contract-identical SVG: 40×40 viewBox, pattern scanlines, 2D merged rects."""
    used = sorted({i for i in canvas if i})
    # drop pure black (equals page background)
    used = [i for i in used if pal[i - 1] != (0, 0, 0)]
    lines = [
        '<svg xmlns="http://www.w3.org/2000/svg" width="400" height="400" viewBox="0 0 40 40" shape-rendering="crispEdges">',
        "  <defs>",
    ]
    for i in used:
        col = pal[i - 1]
        body = [f'    <pattern id="p{i}" width="1" height="1" patternUnits="userSpaceOnUse">']
        body.append(f'      <rect width="1" height="1" fill="{_hex(col)}"/>')
        if col not in SOLID_DARK:
            dim = (col[0] * 78 // 100, col[1] * 78 // 100, col[2] * 78 // 100)
            body.append(f'      <rect y="0.9" width="1" height="0.1" fill="{_hex(dim)}"/>')
        body.append("    </pattern>")
        lines.extend(body)
    lines.append("  </defs>")
    lines.append('  <rect width="40" height="40" fill="#000000"/>')

    c = list(canvas)
    for y in range(CAN):
        x = 0
        while x < CAN:
            idx = c[y * CAN + x]
            if idx == 0 or pal[idx - 1] == (0, 0, 0):
                x += 1
                continue
            w = 1
            while x + w < CAN and c[y * CAN + x + w] == idx:
                w += 1
            h = 1
            done = False
            while y + h < CAN and not done:
                for dx in range(w):
                    if c[(y + h) * CAN + x + dx] != idx:
                        done = True
                        break
                else:
                    h += 1
            for dy in range(h):
                for dx in range(w):
                    c[(y + dy) * CAN + x + dx] = 0
            lines.append(f'  <rect x="{x}" y="{y}" width="{w}" height="{h}" fill="url(#p{idx})"/>')
            x += w
    lines.append("</svg>")
    return "\n".join(lines) + "\n"


def raster_svg(text: str, size: int, pal_lookup: dict[str, tuple[int, int, int]] | None = None) -> np.ndarray:
    """Rasterize our pattern SVG to an integer scale of the 40×40 grid."""
    import re
    from PIL import Image, ImageDraw

    if size % 40 != 0:
        raise ValueError("size must be a multiple of 40")
    scale = size // 40
    # parse patterns
    pats = {}
    for m in re.finditer(
        r'<pattern id="p(\d+)" width="1" height="1" patternUnits="userSpaceOnUse">(.*?)</pattern>',
        text,
        re.S,
    ):
        pid = int(m.group(1))
        body = m.group(2)
        fills = re.findall(r'fill="#([0-9a-fA-F]{6})"', body)
        # first fill is the cell color; optional second is the dim line
        cell = tuple(int(fills[0][i : i + 2], 16) for i in (0, 2, 4))
        dim = None
        if len(fills) > 1:
            dim = tuple(int(fills[1][i : i + 2], 16) for i in (0, 2, 4))
        pats[pid] = (cell, dim)

    img = np.zeros((size, size, 3), dtype=np.uint8)
    bg = re.search(r'<rect width="40" height="40" fill="#([0-9a-fA-F]{6})"/>', text)
    if bg:
        img[:, :] = tuple(int(bg.group(1)[i : i + 2], 16) for i in (0, 2, 4))
    for m in re.finditer(
        r'<rect x="(\d+)" y="(\d+)" width="(\d+)" height="(\d+)" fill="url\(#p(\d+)\)"/>',
        text,
    ):
        x, y, w, h, pid = (int(v) for v in m.groups())
        cell, dim = pats[pid]
        for dy in range(h):
            for dx in range(w):
                y0 = (y + dy) * scale
                x0 = (x + dx) * scale
                img[y0 : y0 + scale, x0 : x0 + scale] = cell
                if dim is not None and scale >= 10:
                    # bottom 1/10 of the cell, at least 1 px when scale>=10
                    sl = max(1, scale // 10)
                    img[y0 + scale - sl : y0 + scale, x0 : x0 + scale] = dim
                elif dim is not None and scale > 1:
                    sl = max(1, int(round(scale * 0.1)))
                    img[y0 + scale - sl : y0 + scale, x0 : x0 + scale] = dim
    return img


def decode_layer(blob: bytes, off: int, pal: list[tuple[int, int, int]], iris_a=0, iris_b=0) -> list[int]:
    pix = [0] * (CAN * CAN)
    kind = blob[off]
    if kind == KIND_EMPTY:
        return pix

    def store(i, v):
        if v == IRIS_A:
            v = iris_a
        elif v == IRIS_B:
            v = iris_b
        pix[i] = v

    if kind == KIND_BBOX:
        x, y, w, h = blob[off + 1 : off + 5]
        i = 0
        data = blob[off + 5 :]
        for dy in range(h):
            for dx in range(w):
                v = data[i]
                i += 1
                if v:
                    store((y + dy) * CAN + (x + dx), v)
        return pix
    if kind == KIND_RLE:
        i = off + 1
        p = 0
        while p < CAN * CAN:
            cnt = blob[i]
            v = blob[i + 1]
            i += 2
            if v:
                for k in range(cnt):
                    store(p + k, v)
            p += cnt
        return pix
    raise ValueError(kind)


def compose_indices(packed: int, blob: bytes, meta: dict) -> list[int]:
    ids = unpack32(packed)
    pal = meta["palette"]
    n_pal = len(pal)
    invert = meta["invert"]
    iris = meta["iris"]  # list of (a,b) 1-based
    offs = meta["offsets"]

    def layer_pix(idx, iris_a=0, iris_b=0):
        return decode_layer(blob, offs[idx], pal, iris_a, iris_b)

    def blit(dest, src, character, mark, mode="blit"):
        # mode: blit, knockout, invert, fx
        for i, v in enumerate(src):
            if v == 0:
                continue
            if mode == "knockout":
                dest[i] = 0
                character[i] = 0
            elif mode == "invert":
                if dest[i] == 0:
                    continue
                dest[i] = invert[dest[i] - 1]
            elif mode == "fx":
                if character[i]:
                    continue
                dest[i] = v
            else:
                dest[i] = v
                if mark:
                    character[i] = 1

    dest = [0] * (CAN * CAN)
    ch = [0] * (CAN * CAN)
    bg, clothing, eyes, hat, hair, mouth, acc, collar, prop, glasses, tier = (
        ids["bg"], ids["clothing"], ids["eyes"], ids["hat"], ids["hair"],
        ids["mouth"], ids["accessory"], ids["collar"], ids["prop"],
        ids["glasses"], ids["tier"],
    )
    covering = hat in (1, 2, 3, 4, 5, 6, 10)
    if bg == 1:
        blit(dest, layer_pix(2), ch, False)
    blit(dest, layer_pix(0), ch, True)
    if covering:
        blit(dest, layer_pix(1), ch, False, "knockout")
    elif hair > 0:
        blit(dest, layer_pix(24 + hair), ch, True)
    blit(dest, layer_pix(3 + clothing), ch, True)
    if collar > 0:
        blit(dest, layer_pix(39 + collar), ch, True)
    if acc in (1, 3):
        blit(dest, layer_pix(38), ch, True)
    if acc in (2, 3):
        blit(dest, layer_pix(39), ch, True)
    if eyes == 0:
        blit(dest, layer_pix(56), ch, True)
    else:
        shape = (eyes - 1) // 9
        color = (eyes - 1) % 9
        ia, ib = iris[color]
        blit(dest, layer_pix(57 + shape, ia, ib), ch, True)
    if glasses >= 4:
        blit(dest, layer_pix(55), ch, False, "invert")
    if glasses > 0:
        blit(dest, layer_pix(48 + glasses), ch, True)
    blit(dest, layer_pix(30 + mouth), ch, True)
    if prop > 0:
        blit(dest, layer_pix(44 + prop), ch, True)
    if hat > 0:
        blit(dest, layer_pix(14 + hat), ch, True)
    if tier >= 2:
        blit(dest, layer_pix(91 + tier - 30, 0, 0) if False else layer_pix(58 + 3 + (tier - 2)), ch, False, "fx")
        # closed=56, shapes 57-60, fx 61-63 → 61+(tier-2) = 59+tier
    return dest


# Wait, I need to fix fx layer index: 
# 0 base, 1 ko, 2 frame, 3-14 clothing (12), 15-24 hats (10), 25-29 hair (5),
# 30-37 mouths (8), 38 peace, 39 tail, 40-44 collar (5), 45-48 prop (4),
# 49-54 glasses (6), 55 mask, 56 closed, 57-60 shapes, 61-63 fx
# fx = 61 + (tier-2) = 59+tier


def compose_indices_fixed(packed: int, blob: bytes, meta: dict) -> list[int]:
    ids = unpack32(packed)
    pal = meta["palette"]
    invert = meta["invert"]
    iris = meta["iris"]
    offs = meta["offsets"]

    def layer_pix(idx, iris_a=0, iris_b=0):
        return decode_layer(blob, offs[idx], pal, iris_a, iris_b)

    def apply(dest, src, character, mode):
        for i, v in enumerate(src):
            if v == 0:
                continue
            if mode == 2:  # knockout
                dest[i] = 0
                character[i] = 0
            elif mode == 3:  # invert
                if dest[i]:
                    dest[i] = invert[dest[i] - 1]
            elif mode == 4:  # fx
                if not character[i]:
                    dest[i] = v
            else:  # blit, mark if mode==0
                dest[i] = v
                if mode == 0:
                    character[i] = 1

    dest = [0] * (CAN * CAN)
    ch = [0] * (CAN * CAN)
    bg = ids["bg"]; clothing = ids["clothing"]; eyes = ids["eyes"]
    hat = ids["hat"]; hair = ids["hair"]; mouth = ids["mouth"]
    acc = ids["accessory"]; collar = ids["collar"]; prop = ids["prop"]
    glasses = ids["glasses"]; tier = ids["tier"]
    covering = hat in (1, 2, 3, 4, 5, 6, 10)
    if bg == 1:
        apply(dest, layer_pix(2), ch, 1)
    apply(dest, layer_pix(0), ch, 0)
    if covering:
        apply(dest, layer_pix(1), ch, 2)
    elif hair > 0:
        apply(dest, layer_pix(24 + hair), ch, 0)
    apply(dest, layer_pix(3 + clothing), ch, 0)
    if collar > 0:
        apply(dest, layer_pix(39 + collar), ch, 0)
    if acc in (1, 3):
        apply(dest, layer_pix(38), ch, 0)
    if acc in (2, 3):
        apply(dest, layer_pix(39), ch, 0)
    if eyes == 0:
        apply(dest, layer_pix(56), ch, 0)
    else:
        shape = (eyes - 1) // 9
        color = (eyes - 1) % 9
        ia, ib = iris[color]
        apply(dest, layer_pix(57 + shape, ia, ib), ch, 0)
    if glasses >= 4:
        apply(dest, layer_pix(55), ch, 3)
    if glasses > 0:
        apply(dest, layer_pix(48 + glasses), ch, 0)
    apply(dest, layer_pix(30 + mouth), ch, 0)
    if prop > 0:
        apply(dest, layer_pix(44 + prop), ch, 0)
    if hat > 0:
        apply(dest, layer_pix(14 + hat), ch, 0)
    if tier >= 2:
        apply(dest, layer_pix(59 + tier), ch, 4)
    return dest


def encode_blob(named, pal_colors, invert, iris_pairs, catalog: bytes, labels: bytes):
    pal = {c: i + 1 for i, c in enumerate(pal_colors)}
    encoded = []
    meta_layers = []
    for name, arr, is_iris in named:
        pix = index_layer_custom(arr, pal, is_iris)
        enc = v8.encode_layer(pix)
        # encode_layer treats any nonzero, including 254/255, as occupied. Good.
        encoded.append(enc)
        meta_layers.append({"name": name, "bytes": len(enc), "kind": enc[0], "iris": is_iris})

    n = len(encoded)
    n_pal = len(pal_colors)
    # header: MSH9, n_pal, palette, invert, iris 18, n_layers, catalog_off, labels_off, offsets
    pal_bytes = b"".join(bytes(c) for c in pal_colors)
    inv_bytes = bytes(invert)
    iris_bytes = b"".join(bytes(p) for p in iris_pairs)
    # We need catalog_off / labels_off; compute after offsets+payload
    prefix_wo_offs = 4 + 1 + len(pal_bytes) + len(inv_bytes) + 18 + 2 + 2 + 2
    header_len = prefix_wo_offs + n * 2
    payload = bytearray()
    offsets = []
    for enc in encoded:
        offsets.append(header_len + len(payload))
        payload.extend(enc)
    catalog_off = header_len + len(payload)
    labels_off = catalog_off + len(catalog)
    if catalog_off > 65535 or labels_off > 65535 or any(o > 65535 for o in offsets):
        raise SystemExit("art blob offsets exceed uint16")

    header = bytearray(b"MSH9")
    header.append(n_pal)
    header.extend(pal_bytes)
    header.extend(inv_bytes)
    header.extend(iris_bytes)
    header.append((n >> 8) & 0xFF)
    header.append(n & 0xFF)
    header.append((catalog_off >> 8) & 0xFF)
    header.append(catalog_off & 0xFF)
    header.append((labels_off >> 8) & 0xFF)
    header.append(labels_off & 0xFF)
    for off in offsets:
        header.append((off >> 8) & 0xFF)
        header.append(off & 0xFF)
    blob = bytes(header + payload + catalog + labels)
    return blob, meta_layers, {
        "palette": pal_colors,
        "invert": invert,
        "iris": iris_pairs,
        "offsets": offsets,
        "catalog_off": catalog_off,
        "labels_off": labels_off,
        "n_layers": n,
        "n_pal": n_pal,
    }


def main() -> None:
    packs = v8.build_packs()
    named = layer_table_v9(packs)

    # palette from every original layer (full 37 eyes, not just templates) + invert
    all_rgba = [a for a in [
        packs["base"], packs["hat_ko"], packs["bgs"]["frame"],
    ] if a is not None]
    for d in (packs["clothing"], packs["hairs"], packs["mouths"], packs["collars"], packs["props"], packs["fx"]):
        all_rgba.extend(v for v in d.values() if v is not None)
    for k, hat in packs["hats"].items():
        if hat is not None:
            all_rgba.append(hat)
    all_rgba.append(packs["accessories"]["peace"])
    all_rgba.append(packs["accessories"]["tail"])
    for g in packs["glasses"].values():
        frame, lens, _ = g
        if frame is not None:
            all_rgba.append(frame)
        if lens is not None:
            all_rgba.append(lens)
    for a in packs["eyes"].values():
        all_rgba.append(a)

    colors = collect_palette(all_rgba)
    pal = {c: i + 1 for i, c in enumerate(colors)}
    invert = []
    for r, g, b in colors:
        inv = (255 - r, 255 - g, 255 - b)
        invert.append(pal[inv])

    # iris pairs for 9 colors, using round shape positions
    round_y = packs["eyes"]["round-yellow"]
    ys, xs = np.where(round_y[:, :, 3] > 0)
    # pairs
    iris_pairs = []
    for cname in v8.EYE_COLORS:
        src = packs["eyes"][f"round-{cname}"]
        a_col = None
        b_col = None
        for y, x in zip(ys, xs):
            yc = (int(round_y[y, x, 0]), int(round_y[y, x, 1]), int(round_y[y, x, 2]))
            cc = (int(src[y, x, 0]), int(src[y, x, 1]), int(src[y, x, 2]))
            if yc == YELLOW_A:
                a_col = cc
            elif yc == YELLOW_B:
                b_col = cc
        if a_col is None:
            raise SystemExit(f"no iris A for {cname}")
        if b_col is None:
            b_col = a_col
        iris_pairs.append((pal[a_col], pal[b_col]))

    # verify templates reconstruct every eye
    for shape in v8.EYE_SHAPES:
        tmpl = eye_template(shape, packs)
        for ci, cname in enumerate(v8.EYE_COLORS):
            ia, ib = iris_pairs[ci]
            rec = np.zeros_like(tmpl)
            orig = packs["eyes"][f"{shape}-{cname}"]
            ys, xs = np.where(tmpl[:, :, 3] > 0)
            for y, x in zip(ys, xs):
                c = (int(tmpl[y, x, 0]), int(tmpl[y, x, 1]), int(tmpl[y, x, 2]))
                if c == YELLOW_A:
                    rec[y, x, :3] = colors[ia - 1]
                elif c == YELLOW_B:
                    rec[y, x, :3] = colors[ib - 1]
                else:
                    rec[y, x, :3] = c
                rec[y, x, 3] = 255
            if not np.array_equal(rec, orig):
                mism = int(np.any(rec != orig, axis=2).sum())
                raise SystemExit(f"eye template mismatch {shape}-{cname}: {mism} px")
    print("eye templates reconstruct all 36 colored eyes")

    # catalog (same seed as v8)
    catalog = v8.generate_catalog()
    packs_ids = []
    seen = set()
    tiers = Counter()
    acc_c = Counter()
    glasses_n = 0
    naked_n = 0
    for spec in catalog:
        p = pack32(spec)
        if p in seen:
            raise SystemExit("duplicate packed catalog entry")
        seen.add(p)
        packs_ids.append(p)
        r = spec["_rarity"]
        tiers[r["tier"]] += 1
        acc_c[spec["accessory"]] += 1
        if spec["glasses"] != "none":
            glasses_n += 1
        if v8.is_naked(spec):
            naked_n += 1
        if p != pack32(spec, r):
            raise SystemExit("pack unstable")
        # covering hair
        if spec["hat"] in v8.COVERING_HATS and spec["hair"] != "none":
            raise SystemExit("covering hat with hair")
        if p > 0xFFFFFFFF:
            raise SystemExit("pack exceeds 30 bits")
    catalog_bin = pack_u32s(packs_ids)
    labels = encode_labels(LABEL_GROUPS)

    blob, layer_meta, meta = encode_blob(named, colors, invert, iris_pairs, catalog_bin, labels)
    # rewrite compose to use this blob
    # self-check first fixture-like specs and a few random
    DATA.mkdir(parents=True, exist_ok=True)
    (DATA / "art.bin").write_bytes(blob)
    (DATA / "catalog32.bin").write_bytes(catalog_bin)

    # verify layer decode + a packed compose vs compose_cat for fixtures
    FIX.mkdir(parents=True, exist_ok=True)
    samples = []
    for i, raw in enumerate(v8.FIXTURE_SPECS, 1):
        spec = v8.finalize_spec(dict(raw))
        r = v8.rarity_of(spec)
        spec["_rarity"] = r
        packed = pack32(spec, r)
        canvas = compose_indices_fixed(packed, blob, meta)
        # compare to compose_cat scanline raster at 400
        rgba = v8.compose_spec(spec, packs)
        py = np.array(v8.render_scanlines(rgba, cell=CELL, background=(0, 0, 0)))
        if py.ndim == 3 and py.shape[2] == 4:
            a = py[:, :, 3:4].astype(np.float32) / 255.0
            py = (py[:, :, :3].astype(np.float32) * a).astype(np.uint8)
        svg = svg_from_indices(canvas, colors)
        rast = raster_svg(svg, 400)
        diff = int(np.any(rast != py, axis=2).sum())
        if diff:
            raise SystemExit(f"fixture {i} raster mismatch {diff} px")
        path = FIX / f"sample-{i:02d}.svg"
        path.write_text(svg)
        samples.append({
            "id": i,
            "path": str(path.relative_to(ROOT)),
            "packed": packed,
            "spec": {k: spec[k] for k in (
                "bg", "clothing", "eyes", "hat", "hair", "mouth",
                "accessory", "collar", "prop", "glasses",
            )},
            "tier": r["tier"],
            "score": r["score"],
            "attributes": v8.display_attributes(spec, r),
        })
        print(f"fixture {i:02d} {r['tier']:10s} packed={packed} svg={len(svg)} mismatch=0")

    (FIX / "samples.json").write_text(json.dumps(samples, indent=2))
    manifest = {
        "format": "MSH9",
        "canvas": CAN,
        "cell": CELL,
        "catalog_seed": CATALOG_SEED,
        "catalog_n": CATALOG_N,
        "art_bytes": len(blob),
        "layers_payload_estimate": sum(m["bytes"] for m in layer_meta),
        "catalog_bytes": len(catalog_bin),
        "labels_bytes": len(labels),
        "n_layers": meta["n_layers"],
        "n_pal": meta["n_pal"],
        "layer_index": {m["name"]: i for i, m in enumerate(layer_meta)},
        "layers": layer_meta,
        "iris": iris_pairs,
        "display_names": {"trait_types": v8.DISPLAY_TYPES, "values": v8.DISPLAY_VALUES},
        "tiers": dict(tiers),
        "accessory_counts": dict(acc_c),
        "glasses": glasses_n,
        "naked": naked_n,
        "radix": RADIX,
    }
    (DATA / "manifest-v9.json").write_text(json.dumps(manifest, indent=2, default=int))
    print(
        f"art.bin {len(blob)} bytes, {meta['n_layers']} layers, pal {meta['n_pal']}, "
        f"catalog {len(catalog_bin)}, labels {len(labels)}"
    )
    print("tiers", dict(tiers))
    print(
        "accessory", dict(acc_c),
        f"tail+dual {acc_c['tail']+acc_c['dual']} ({100*(acc_c['tail']+acc_c['dual'])/CATALOG_N:.2f}%)",
    )
    print("glasses", glasses_n, "naked", naked_n)
    print("wrote art.bin, fixtures, manifest-v9.json")


if __name__ == "__main__":
    main()
