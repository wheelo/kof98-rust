#!/usr/bin/env python3
"""Prepare a patched copy of the independent C reference renderer for cross-checking this crate.

    ./scripts/ref-video-dac.py <neogeorecomp>/src/video.c /tmp/video_dac.c

The reference (`repo_backup/The-King-of-Fighters-97-Recomp/neogeorecomp/src/video.c`) predates two
things this crate has since fixed, and both have to be neutralised before a frame can be compared
pixel-for-pixel:

* its `color_to_argb` uses `((code << 1) | !dark) * 255 / 63`, which is 4-8 levels too bright on every
  channel — this crate now uses MAME's resistor-ladder DAC tables (see `docs/PICTURE-4K.md` §8). This
  script swaps in those two 32-entry tables so the *colour* agrees.
* its `s_fix_use_bios` defaults to 1, i.e. the BIOS font rather than the cartridge's S-ROM. The harness
  calls `video_set_fix_bios(0)`; without it a dump renders as a handful of BIOS glyphs (9 distinct
  colours instead of 138) and looks like a renderer failure.

With both applied, our renderer and this one produce **71,680/71,680 identical pixels** from the same
`KOF98_DUMP_VRAM` file.
"""

import sys

DAC = """static const uint8_t dac_normal[32] = {0,8,14,22,30,38,44,52,65,73,79,86,95,103,109,117,138,146,152,160,169,176,182,190,203,211,217,225,233,241,247,255};
static const uint8_t dac_dark[32]   = {0,8,14,21,30,38,44,51,64,71,77,85,94,101,107,115,136,144,150,158,166,174,180,188,200,208,214,221,230,238,244,251};
static uint32_t color_to_argb(uint16_t w) {
    int dark = (w >> 15) & 1;
    int r = ((w >> 7) & 0x1E) | ((w >> 14) & 1);
    int g = ((w >> 3) & 0x1E) | ((w >> 13) & 1);
    int b = ((w << 1) & 0x1E) | ((w >> 12) & 1);
    const uint8_t *t = dark ? dac_dark : dac_normal;
    return 0xFF000000u | ((uint32_t)t[r] << 16) | ((uint32_t)t[g] << 8) | (uint32_t)t[b];
}
"""


def main():
    if len(sys.argv) != 3:
        sys.exit("usage: ref-video-dac.py <video.c> <patched.c>")
    src = open(sys.argv[1]).read()
    start = src.index("static uint32_t color_to_argb(uint16_t w) {")
    end = src.index("\n}\n", start) + 3
    open(sys.argv[2], "w").write(src[:start] + DAC + src[end:])
    print(f"wrote {sys.argv[2]} (DAC palette tables substituted for the old expansion)")


if __name__ == "__main__":
    main()
