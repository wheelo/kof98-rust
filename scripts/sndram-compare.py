#!/usr/bin/env python3
"""Compare two 2 KiB dumps of the YM2610 driver's RAM (`$F800-$FFFF`).

    ./scripts/sndram-compare.py /tmp/mame_sndram.bin /tmp/our_sndram.bin

This is the register-*timing* diagnostic. Comparing whole-game audio envelopes says "the two mixes
differ" and cannot say why; comparing the sound driver's own RAM at a matched game state says
exactly which variables differ, and whether a difference is a value drift (same structure) or a
structural divergence.

Dump both sides with `scripts/mame-sndram-dump.lua` and `KOF98_SND_SNAP_AT`/`KOF98_SND_SNAP_PATH`
(see that script's header for the framing: `$10A786` becoming `$18` marks a match starting).
"""

import sys


def clusters(a, b):
    """Group differing offsets into runs of consecutive addresses."""
    diff = [i for i in range(min(len(a), len(b))) if a[i] != b[i]]
    if not diff:
        return []
    runs = []
    start = prev = diff[0]
    for i in diff[1:]:
        if i == prev + 1:
            prev = i
        else:
            runs.append((start, prev))
            start = prev = i
    runs.append((start, prev))
    return runs


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__.strip().splitlines()[2])
    a = open(sys.argv[1], "rb").read()
    b = open(sys.argv[2], "rb").read()
    if len(a) != len(b):
        print(f"note: {sys.argv[1]} is {len(a)} bytes, {sys.argv[2]} is {len(b)}")
    same = sum(1 for i in range(min(len(a), len(b))) if a[i] == b[i])
    total = min(len(a), len(b))
    print(f"identical bytes: {same}/{total} ({100.0 * same / total:.2f} %)")

    runs = clusters(a, b)
    print(f"differing runs: {len(runs)}")
    # The interesting part: long runs are structural, one- and two-byte runs are value drift.
    runs.sort(key=lambda r: r[1] - r[0], reverse=True)
    for lo, hi in runs[:12]:
        print(
            "  $%04x-$%04x (%2d bytes)  mame %s  ours %s"
            % (0xF800 + lo, 0xF800 + hi, hi - lo + 1, a[lo : hi + 1].hex(), b[lo : hi + 1].hex())
        )
    if len(runs) > 12:
        print(f"  ... {len(runs) - 12} more runs")
    return 0


if __name__ == "__main__":
    sys.exit(main())
