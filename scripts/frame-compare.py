#!/usr/bin/env python3
"""Compare two PNG frames pixel by pixel (the "frame-by-frame picture comparison" the README lists).

    ./scripts/frame-compare.py mame.png ours.png [--diff out.png] [--search-shift N]

Prints sizes, the fraction of identical pixels, the mean absolute channel difference, and — with
`--search-shift` — the x/y offset in +-N pixels that minimises the difference, which distinguishes
"the renderer draws something else" from "the same picture, shifted".

No third-party dependencies: PNG decoding is ~40 lines of `zlib` and the five filter types. It
handles 8-bit greyscale/RGB/RGBA, which is what MAME's `screen:snapshot` and this crate's
`Png::encode` emit.

Why this exists: MAME and this crate count frames the same way (VBlanks since reset) but do not
execute identically, so a *moving* scene differs by animation phase. Use a static frame (title
screen) to judge the renderer; the shift search is what tells you whether a difference is content or
alignment.
"""

import argparse
import struct
import sys
import zlib


def read_png(path):
    """Return (width, height, rgba bytes) for an 8-bit PNG."""
    data = open(path, "rb").read()
    assert data[:8] == b"\x89PNG\r\n\x1a\n", f"{path}: not a PNG"
    pos = 8
    idat = bytearray()
    w = h = depth = ctype = None
    palette = None
    trns = None
    while pos < len(data):
        length = struct.unpack(">I", data[pos : pos + 4])[0]
        kind = data[pos + 4 : pos + 8]
        payload = data[pos + 8 : pos + 8 + length]
        pos += 12 + length
        if kind == b"IHDR":
            w, h, depth, ctype, comp, filt, inter = struct.unpack(">IIBBBBB", payload)
            assert depth == 8, f"{path}: only 8-bit PNGs"
            assert inter == 0, f"{path}: interlaced PNGs are not supported"
        elif kind == b"PLTE":
            palette = payload
        elif kind == b"tRNS":
            trns = payload
        elif kind == b"IDAT":
            idat += payload
        elif kind == b"IEND":
            break

    channels = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[ctype]
    raw = zlib.decompress(bytes(idat))
    stride = w * channels
    out = bytearray(h * stride)
    prev = bytearray(stride)
    p = 0
    for y in range(h):
        f = raw[p]
        p += 1
        line = bytearray(raw[p : p + stride])
        p += stride
        bpp = channels
        if f == 1:  # Sub
            for i in range(bpp, stride):
                line[i] = (line[i] + line[i - bpp]) & 0xFF
        elif f == 2:  # Up
            for i in range(stride):
                line[i] = (line[i] + prev[i]) & 0xFF
        elif f == 3:  # Average
            for i in range(stride):
                a = line[i - bpp] if i >= bpp else 0
                line[i] = (line[i] + ((a + prev[i]) >> 1)) & 0xFF
        elif f == 4:  # Paeth
            for i in range(stride):
                a = line[i - bpp] if i >= bpp else 0
                b = prev[i]
                c = prev[i - bpp] if i >= bpp else 0
                pa, pb, pc = abs(b - c), abs(a - c), abs(a + b - 2 * c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                line[i] = (line[i] + pr) & 0xFF
        out[y * stride : (y + 1) * stride] = line
        prev = line

    # Normalise to RGBA.
    rgba = bytearray(w * h * 4)
    for i in range(w * h):
        if ctype == 6:
            rgba[i * 4 : i * 4 + 4] = out[i * 4 : i * 4 + 4]
        elif ctype == 2:
            rgba[i * 4 : i * 4 + 3] = out[i * 3 : i * 3 + 3]
            rgba[i * 4 + 3] = 255
        elif ctype == 0:
            g = out[i]
            rgba[i * 4 : i * 4 + 4] = bytes((g, g, g, 255))
        elif ctype == 4:
            g, a = out[i * 2], out[i * 2 + 1]
            rgba[i * 4 : i * 4 + 4] = bytes((g, g, g, a))
        elif ctype == 3:
            idx = out[i]
            r, g, b = palette[idx * 3 : idx * 3 + 3]
            a = trns[idx] if trns and idx < len(trns) else 255
            rgba[i * 4 : i * 4 + 4] = bytes((r, g, b, a))
    return w, h, bytes(rgba)


def diff(a, b, w, h, dx=0, dy=0):
    """Compare `a` against `b` shifted by (dx, dy); returns (identical, total, sum_abs)."""
    ident = total = sabs = 0
    for y in range(max(0, -dy), min(h, h - dy)):
        for x in range(max(0, -dx), min(w, w - dx)):
            i = (y * w + x) * 4
            j = ((y + dy) * w + (x + dx)) * 4
            total += 1
            if a[i : i + 3] == b[j : j + 3]:
                ident += 1
            else:
                sabs += sum(abs(a[i + c] - b[j + c]) for c in range(3))
    return ident, total, sabs


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("a", help="reference PNG (MAME)")
    ap.add_argument("b", help="PNG to check (this crate)")
    ap.add_argument("--diff", help="write a PNG that marks differing pixels")
    ap.add_argument("--search-shift", type=int, default=0, metavar="N",
                    help="also try every offset in +-N pixels and report the best")
    args = ap.parse_args()

    aw, ah, a = read_png(args.a)
    bw, bh, b = read_png(args.b)
    print(f"{args.a}: {aw}x{ah}   {args.b}: {bw}x{bh}")
    if (aw, ah) != (bw, bh):
        print("  size differs; comparing the overlapping area")

    w, h = min(aw, bw), min(ah, bh)
    ident, total, sabs = diff(a, b, w, h)
    print(f"  identical pixels: {ident}/{total} ({100.0 * ident / total:.2f} %)")
    print(f"  mean |dRGB| over differing pixels: {sabs / max(1, total - ident):.1f}")

    if args.search_shift:
        best = None
        for dy in range(-args.search_shift, args.search_shift + 1):
            for dx in range(-args.search_shift, args.search_shift + 1):
                i2, t2, s2 = diff(a, b, w, h, dx, dy)
                if best is None or s2 < best[0]:
                    best = (s2, dx, dy, i2, t2)
        s2, dx, dy, i2, t2 = best
        print(f"  best shift: dx={dx} dy={dy} -> identical {i2}/{t2} "
              f"({100.0 * i2 / t2:.2f} %), mean |dRGB| {s2 / max(1, t2 - i2):.1f}")

    if args.diff:
        out = bytearray(w * h * 4)
        for y in range(h):
            for x in range(w):
                i = (y * w + x) * 4
                same = a[i : i + 3] == b[i : i + 3]
                out[i : i + 4] = bytes((0, 0, 0, 255)) if same else bytes((255, 0, 0, 255))
        write_png(args.diff, w, h, out)
        print(f"  wrote {args.diff}")
    return 0


def write_png(path, w, h, rgba):
    raw = bytearray()
    for y in range(h):
        raw.append(0)
        raw += rgba[y * w * 4 : (y + 1) * w * 4]

    def chunk(kind, payload):
        return (struct.pack(">I", len(payload)) + kind + payload
                + struct.pack(">I", zlib.crc32(kind + payload) & 0xFFFFFFFF))

    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n")
        f.write(chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)))
        f.write(chunk(b"IDAT", zlib.compress(bytes(raw), 6)))
        f.write(chunk(b"IEND", b""))


if __name__ == "__main__":
    sys.exit(main())
