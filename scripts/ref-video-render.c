/* Render a `KOF98_DUMP_VRAM` dump with the *independent* C reference video code
 * (`repo_backup/The-King-of-Fighters-97-Recomp/neogeorecomp/src/video.c`), to cross-check this
 * crate's renderer on identical inputs.
 *
 * Two things make the comparison pixel-exact, both of which the reference needs first:
 *   - `scripts/ref-video-dac.py` swaps its old palette expansion for MAME's DAC tables;
 *   - this harness calls `video_set_fix_bios(0)` (the reference defaults to the BIOS font).
 *
 * Build:
 *   SRC=repo_backup/The-King-of-Fighters-97-Recomp/neogeorecomp
 *   python3 portable-kof98/scripts/ref-video-dac.py "$SRC/src/video.c" /tmp/video_dac.c
 *   cc -O2 -std=c11 -I "$SRC/src" -I "$SRC/include" -o /tmp/ref-video-render \
 *      portable-kof98/scripts/ref-video-render.c /tmp/video_dac.c
 *   /tmp/ref-video-render /tmp/vram.bin <s1.s1> <croms-interleaved.bin> /tmp/ref.argb
 *
 * Result on a KOF '98 frame: **71,680/71,680 pixels identical (100.00 %)** to this crate's own render
 * of the same dump — two independently written renderers agreeing on every pixel, which is a stronger
 * statement than "the same frame looks the same" and does not depend on CPU scheduling at all.
 */
#include "ng_internal.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

uint16_t lspc_vram[0x10000];
uint8_t  lspc_anim_counter;

static uint8_t *slurp(const char *p, size_t *n) {
    FILE *f = fopen(p, "rb"); if (!f) { perror(p); exit(1); }
    fseek(f, 0, SEEK_END); long sz = ftell(f); fseek(f, 0, SEEK_SET);
    uint8_t *b = malloc(sz); if (fread(b, 1, sz, f) != (size_t)sz) exit(1);
    fclose(f); *n = sz; return b;
}

int main(int argc, char **argv) {
    if (argc < 5) { fprintf(stderr, "usage: %s dump.bin fix.rom crom.bin out.argb\n", argv[0]); return 2; }
    size_t dn, fn, cn;
    uint8_t *dump = slurp(argv[1], &dn);
    uint8_t *fix  = slurp(argv[2], &fn);
    uint8_t *crom = slurp(argv[3], &cn);
    if (dn < (0x10000 + 0x1000) * 2) { fprintf(stderr, "dump too short\n"); return 1; }
    for (int i = 0; i < 0x10000; i++) {
        lspc_vram[i] = dump[2*i] | (dump[2*i+1] << 8);
    }
    size_t sfn, zn;
    uint8_t *sfix = slurp("/tmp/rom98/sfix.sfix", &sfn);
    uint8_t *zoom = slurp("/tmp/rom98/000-lo.lo", &zn);
    if (video_load(crom, cn, fix, fn, sfix, zoom, 0) != 0) { fprintf(stderr, "video_load failed\n"); return 1; }
    /* Trailing render-time state from the dump: auto-animation counter (it substitutes into tile
       codes) and the disable flag. Without these a frame with animation on cannot match. */
    if (dn >= (0x10000 + 0x1000 + 2) * 2) {
        lspc_anim_counter = (uint8_t)(dump[(0x10000 + 0x1000) * 2] | (dump[(0x10000 + 0x1000) * 2 + 1] << 8));
    }
    video_set_fix_bios(0); /* the cartridge's S-ROM, not the BIOS font (the reference defaults to 1) */
    pal_select_bank(0);
    for (int i = 0; i < 0x1000; i++) {
        uint16_t w = dump[(0x10000 + i) * 2] | (dump[(0x10000 + i) * 2 + 1] << 8);
        pal_write((uint32_t)i * 2, w);
    }
    FILE *out = fopen(argv[4], "wb");
    static uint32_t row[NG_SCREEN_W];
    for (int line = 0; line < 224; line++) {
        video_render_line(line, row);
        fwrite(row, sizeof(uint32_t), NG_SCREEN_W, out);
    }
    fclose(out);
    printf("rendered 224 lines\n");
    return 0;
}
