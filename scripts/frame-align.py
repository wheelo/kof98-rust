#!/usr/bin/env python3
"""Find which frames of two dumps show the *same* moment, then say how well they match.

    ./scripts/frame-align.py /tmp/mame_frames /tmp/ours_frames [--top 5] [--exact]

Frame *N* is not the same moment in two different emulators (they boot in a different number of
frames and their attract sequences drift apart non-linearly), so picking pairs by frame number is
wrong — and so is a constant offset. This matches on *content*: each frame is reduced to a small
averaged thumbnail, and every cross pair is scored by Euclidean distance. The best pairs are the
candidates; `--exact` then runs the pixel comparison on them.

This is how the title-screen and `BATTLE IN` comparisons in `docs/PICTURE-4K.md` were found to be
like-for-like. A pair that reaches ~99 % identical is the renderer agreeing; a low score with a small
thumbnail distance means the same screen at a different phase (same layout, animated content differs).

No third-party dependencies; PNG decoding is shared with `frame-compare.py`.
"""

import argparse
import glob
import importlib.util
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location("frame_compare", os.path.join(HERE, "frame-compare.py"))
fc = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(fc)


def thumb(path, n=12):
    w, h, px = fc.read_png(path)
    out = []
    for ty in range(n):
        for tx in range(n):
            total = 0
            count = 0
            for y in range(ty * h // n, (ty + 1) * h // n, 4):
                for x in range(tx * w // n, (tx + 1) * w // n, 4):
                    i = (y * w + x) * 4
                    total += px[i] + px[i + 1] + px[i + 2]
                    count += 1
            out.append(total / max(1, count))
    return out


def lit_fraction(path, threshold=24):
    """Fraction of pixels that are not (nearly) black.

    Needed because two black frames are a perfect thumbnail match: a fade-to-black would otherwise
    win every comparison and report ~95 % "identical" while saying nothing about the renderer.
    """
    w, h, px = fc.read_png(path)
    lit = 0
    for i in range(0, w * h * 4, 4):
        if px[i] > threshold or px[i + 1] > threshold or px[i + 2] > threshold:
            lit += 1
    return lit / float(w * h)


def frames(directory):
    return sorted(glob.glob(os.path.join(directory, "*.png")))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("reference", help="directory of PNGs (MAME)")
    ap.add_argument("candidate", help="directory of PNGs (this crate)")
    ap.add_argument("--top", type=int, default=5, help="how many candidate pairs to report")
    ap.add_argument("--exact", action="store_true", help="also run the pixel comparison")
    ap.add_argument("--min-lit", type=float, default=0.05,
                    help="skip frames whose lit-pixel fraction is below this (default 0.05); two black "
                         "frames are a perfect thumbnail match and would win every comparison")
    args = ap.parse_args()

    ref = frames(args.reference)
    cand = frames(args.candidate)
    if not ref or not cand:
        sys.exit("need PNGs in both directories (see scripts/mame-frame-dump.lua)")

    ref_lit = {p: lit_fraction(p) for p in ref}
    cand_lit = {p: lit_fraction(p) for p in cand}
    ref = [p for p in ref if ref_lit[p] >= args.min_lit]
    cand = [p for p in cand if cand_lit[p] >= args.min_lit]
    if not ref or not cand:
        sys.exit(f"every frame is below --min-lit {args.min_lit}; nothing meaningful to compare")

    rt = {p: thumb(p) for p in ref}
    ct = {p: thumb(p) for p in cand}
    scored = []
    for rp, rv in rt.items():
        for cp, cv in ct.items():
            d = sum((a - b) ** 2 for a, b in zip(rv, cv)) ** 0.5
            scored.append((d, rp, cp))
    scored.sort()

    print(f"{len(ref)} reference frames x {len(cand)} candidate frames (lit >= {args.min_lit})")
    print(f"{'thumb dist':>10}  {'reference':<14} {'candidate':<14} {'lit':>6}")
    for d, rp, cp in scored[: args.top]:
        line = (f"{d:>10.1f}  {os.path.basename(rp):<14} {os.path.basename(cp):<14} "
                f"{min(ref_lit[rp], cand_lit[cp]):6.2f}")
        if args.exact:
            w, h, a = fc.read_png(rp)
            _, _, b = fc.read_png(cp)
            ident, total, _ = fc.diff(a, b, min(w, fc.read_png(cp)[0]), min(h, fc.read_png(cp)[1]))
            line += f"  {100.0 * ident / total:6.2f} % identical"
        print(line)
    return 0


if __name__ == "__main__":
    sys.exit(main())
