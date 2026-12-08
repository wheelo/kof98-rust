#!/usr/bin/env python3
"""Check this crate's YM2610 against ymfm, sample for sample.

`scripts/ymfm_ref.cpp` builds against MAME's vendored ymfm and dumps the chip's raw output for a
`w/g` register sequence; `examples/ym_seq.rs` feeds the **same** sequence to `src/ym2610.rs`. This
driver generates the sequences, runs both, and compares the raw i32 streams.

    ./scripts/ymfm-bit-exact.py --rom .roms-local/v1.bin

Exit status is 0 only if every case is 100 % identical (max absolute difference 0), which is the
claim `docs/AUDIO-FIXES.md` makes. The ADPCM cases need a sample ROM (`--rom`); without it they are
skipped and reported as such.

This exists because the comparisons are easy to get subtly wrong: an ad-hoc run once forgot to hand
ymfm the sample ROM, so it happily decoded an all-zero stream and "matched" nothing. Everything here
is explicit about which chip output slot each generator lands in:

  * ymfm's YM2610 puts FM + ADPCM-A + ADPCM-B in `data[0]/data[1]` and the SSG in `data[2]`
    (`ssg_resampler<output_data, 1, false>`: the SSG is *not* mixed). A driver sums it in, so this
    crate's `render` adds it to both channels. The `all-four` case checks that arithmetic too.
"""

import argparse
import os
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
YM_SRC = ROOT.parent / "games" / "mame" / "3rdparty" / "ymfm" / "src"


def build():
    """Build the ymfm reference (MAME's vendored copy) and the Rust example."""
    harness = Path(tempfile.gettempdir()) / "ymfm_ref_bit_exact"
    subprocess.run(
        [
            "c++", "-O2", "-std=c++17", f"-I{YM_SRC}",
            str(ROOT / "scripts" / "ymfm_ref.cpp"),
            str(YM_SRC / "ymfm_opn.cpp"),
            str(YM_SRC / "ymfm_ssg.cpp"),
            str(YM_SRC / "ymfm_adpcm.cpp"),
            "-o", str(harness),
        ],
        check=True,
    )
    subprocess.run(
        ["cargo", "build", "--release", "--offline", "--example", "ym_seq"],
        cwd=ROOT, check=True,
    )
    return harness, ROOT / "target" / "release" / "examples" / "ym_seq"


# ---------------------------------------------------------------- sequences

def low(reg, value):
    return [f"w 0 {reg}", f"w 1 {value}"]


def high(reg, value):
    return [f"w 2 {reg}", f"w 3 {value}"]


def fm_operators(ch, values):
    """The four operators of one low-bank FM channel: `base + op*4 + ch`."""
    lines = []
    for base, value in values:
        for off in (0, 4, 8, 12):
            lines += low(base + off + ch, value)
    return lines


FM_PATCH = [(0x30, 0x01), (0x40, 0x00), (0x50, 0x1F), (0x60, 0x00), (0x70, 0x00), (0x80, 0x0F)]


def fm_single(order):
    """One additive channel. `order` is the `$A0`/`$A4` write order — the OPN latches the pair, so
    `lo-hi` and `hi-lo` are *different* presets, and both must still match ymfm."""
    lines = low(0x22, 0) + low(0x27, 0) + low(0x28, 0)
    lines += fm_operators(0, FM_PATCH)
    if order == "lo-hi":
        lines += low(0xA0, 0x80) + low(0xA4, 0x22)
    else:
        lines += low(0xA4, 0x22) + low(0xA0, 0x80)
    lines += low(0xB0, 0x38) + low(0xB4, 0xC0) + low(0x28, 0xF0)
    return lines + ["g 6000"]


def fm_multi():
    """Four channels, four algorithms, feedback, two pans — the sequence used when the FM core was
    first shown to match."""
    lines = low(0x22, 0) + low(0x27, 0) + low(0x28, 0)

    def channel(ch, mult, tl, ar, dr, sr, sl_rr, fnum, blockhi, fb_alg, pan):
        out = []
        for off in (0, 4, 8, 12):
            out += low(0x30 + off + ch, mult)
            out += low(0x40 + off + ch, tl)
            out += low(0x50 + off + ch, ar)
            out += low(0x60 + off + ch, dr)
            out += low(0x70 + off + ch, sr)
            out += low(0x80 + off + ch, sl_rr)
        # `$A4` before `$A0`: the pair is applied by the low byte.
        return out + low(0xA4 + ch, blockhi) + low(0xA0 + ch, fnum) + low(0xB0 + ch, fb_alg) + low(0xB4 + ch, pan)

    lines += channel(0, 0x01, 0x10, 0x1F, 0x08, 0x00, 0x08, 0xA0, (2 << 3) | 0x01, 0x38, 0xC0)
    lines += channel(1, 0x02, 0x08, 0x1C, 0x0A, 0x01, 0x06, 0xC0, (3 << 3) | 0x02, 0x1C, 0x80)
    lines += channel(2, 0x03, 0x0C, 0x18, 0x06, 0x02, 0x04, 0x23, (5 << 3) | 0x01, 0x02, 0x40)
    lines += channel(4, 0x01, 0x14, 0x1E, 0x04, 0x00, 0x0A, 0xF0, (1 << 3) | 0x03, 0x07, 0xC0)
    lines += low(0x28, 0xF0) + low(0x28, 0xF1) + low(0x28, 0xF2) + low(0x28, 0xF4)
    return lines + ["g 6000"]


def fm_lfo(lfo_reg, b4, am_enabled, mid=None):
    """One channel with LFO PM and/or AM. `b4` carries the sensitivities; `am_enabled` sets `$60` bit 7
    on every operator. With the LFO off but AM enabled, ymfm still applies the `0x3f` AM value."""
    lines = low(0x22, lfo_reg) + low(0x27, 0) + low(0x28, 0)
    dr = 0x80 if am_enabled else 0x00
    lines += fm_operators(0, [(0x30, 0x01), (0x40, 0x00), (0x50, 0x1F), (0x60, dr), (0x70, 0x00), (0x80, 0x0F)])
    lines += low(0xA4, 0x22) + low(0xA0, 0x80) + low(0xB0, 0x38) + low(0xB4, b4)
    lines += low(0x28, 0xF0) + ["g 8000"]
    if mid:
        lines += mid
    return lines


def fm_lfo_multi():
    """Three channels with different PM/AM depths, mixed per-operator AM enables, an extreme F-number,
    and mid-run LFO rate changes (including off and back on)."""
    lines = low(0x22, 0x08 | 2) + low(0x27, 0) + low(0x28, 0)

    def channel(ch, mult, tl, drs, fnum, blockhi, fb_alg, pan_am_pm):
        out = []
        for i, off in enumerate((0, 4, 8, 12)):
            out += low(0x30 + off + ch, mult)
            out += low(0x40 + off + ch, tl)
            out += low(0x50 + off + ch, 0x1F)
            out += low(0x60 + off + ch, drs[i])
            out += low(0x70 + off + ch, 0)
            out += low(0x80 + off + ch, 0x0F)
        return out + low(0xA4 + ch, blockhi) + low(0xA0 + ch, fnum) + low(0xB0 + ch, fb_alg) + low(0xB4 + ch, pan_am_pm)

    lines += channel(0, 0x01, 0x00, [0x00, 0x80, 0x00, 0x80], 0x80, 0x22, 0x07, 0xC0 | 0x30 | 7)
    lines += channel(1, 0x02, 0x08, [0x00] * 4, 0x40, 0x1C, 0x1C, 0x80 | 0x01)
    lines += channel(2, 0x07, 0x0C, [0x80] * 4, 0xFF, 0x3B, 0x02, 0x40 | (1 << 4))
    lines += low(0x28, 0xF0) + low(0x28, 0xF1) + low(0x28, 0xF2)
    lines += ["g 6000"]
    lines += low(0x22, 0x08 | 6) + ["g 4000"]   # faster
    lines += low(0x22, 0x00) + ["g 4000"]       # off (AM-enabled ops keep the 0x3f value)
    lines += low(0x22, 0x08 | 0) + ["g 4000"]   # slowest
    return lines


def ssg_tones():
    lines = []
    lines += low(0x00, 0xA0) + low(0x01, 0x0A)   # tone A period
    lines += low(0x02, 0x40) + low(0x03, 0x0C)   # tone B
    lines += low(0x04, 0x10) + low(0x05, 0x08)   # tone C
    lines += low(0x07, 0x38)                     # mixer: three tones on, noise off
    lines += low(0x08, 0x0F) + low(0x09, 0x0F) + low(0x0A, 0x0F)
    lines += ["g 4000"]
    lines += low(0x06, 0x10)                     # noise period
    lines += low(0x07, 0x07)                     # tones off, noise on
    lines += low(0x08, 0x10)                     # A follows the envelope
    lines += low(0x0B, 0x20) + low(0x0C, 0x01)   # envelope period
    lines += low(0x0D, 0x0E)                     # envelope shape
    return lines + ["g 4000"]


def adpcm_a_six():
    """Six channels, different start/end/pan/level, then a key-off and a re-key-on."""
    lines = high(0x01, 0x20)                     # total level (attenuated)
    for ch, (start, end, level_pan) in enumerate(
        [
            (0x0000, 0x0010, 0xC0),
            (0x0040, 0x0060, 0x80),
            (0x0100, 0x0110, 0x40),
            (0x0200, 0x0210, 0xD0),
            (0x0300, 0x0304, 0xC0),
            (0x0400, 0x0408, 0xB0),
        ]
    ):
        lines += high(0x10 + ch, start & 0xFF) + high(0x18 + ch, (start >> 8) & 0xFF)
        lines += high(0x20 + ch, end & 0xFF) + high(0x28 + ch, (end >> 8) & 0xFF)
        lines += high(0x08 + ch, level_pan)
    lines += high(0x00, 0x3F)                    # key on all six
    lines += ["g 3000"]
    lines += high(0x00, 0x83)                    # key off ch0/ch1 (bit7 = off)
    lines += ["g 5000"]
    lines += high(0x00, 0x01)                    # key ch0 on again
    return lines + ["g 5000"]


def adpcm_b(delta_lo, delta_hi, control=0x80, start=0x0000, end=0x0020,
            level=0xFF, pan=0xC0, mid=None):
    """One ADPCM-B segment. `delta-n` is the 16.16 pitch: a nibble is consumed per 0x10000."""
    lines = []
    lines += low(0x12, start & 0xFF) + low(0x13, (start >> 8) & 0xFF)
    lines += low(0x14, end & 0xFF) + low(0x15, (end >> 8) & 0xFF)
    lines += low(0x19, delta_lo) + low(0x1A, delta_hi)
    lines += low(0x1B, level) + low(0x11, pan) + low(0x10, control)
    lines += ["g 6000"]
    if mid:
        lines += mid
    return lines


def adpcm_b_dummy_read(writes, repeat):
    """Exercise ADPCM-B's `$18` data register, whose side effect is a `read_ram()` cycle (ymfm). A
    write to it does nothing while the channel is playing, so the sequence keys on, plays, then
    *stops* (`$10 = $01` clears the execute bit) and writes `$18` — that is the branch that consumes
    nibbles and refills from the sample ROM."""
    lines = []
    lines += low(0x12, 0x00) + low(0x13, 0x00)
    lines += low(0x14, 0x20) + low(0x15, 0x00)
    lines += low(0x19, 0x00) + low(0x1A, 0x30)
    lines += low(0x1B, 0xC0) + low(0x11, 0xC0)
    lines += low(0x10, 0x80)                      # execute
    lines += ["g 3000"]
    lines += low(0x10, 0x01)                      # reset: execute cleared
    for v in writes:
        lines += low(0x18, v)
    lines += ["g 6000"]
    if repeat:
        lines += low(0x10, 0x01)
        for v in writes:
            lines += low(0x18, v)
        lines += ["g 6000"]
    return lines


def all_four(with_ssg):
    """FM (two low-bank channels + one high-bank) + ADPCM-A (two) + ADPCM-B, with mid-run changes.

    `with_ssg=False` is the case that can be compared against ymfm's `data[0]/data[1]`: ymfm keeps
    the SSG in its own slot, so every SSG register write must be omitted too.
    """
    lines = low(0x22, 0) + low(0x27, 0) + low(0x28, 0)
    # FM ch0 (alg 7) and ch1 (alg 4), low bank.
    lines += fm_operators(0, [(0x30, 0x01), (0x40, 0x08), (0x50, 0x1F), (0x60, 0x08), (0x70, 0x00), (0x80, 0x08)])
    lines += low(0xA4, 0x14) + low(0xA0, 0x69) + low(0xB0, 0x38) + low(0xB4, 0xC0)
    lines += fm_operators(1, [(0x30, 0x02), (0x40, 0x10), (0x50, 0x1C), (0x60, 0x0A), (0x70, 0x01), (0x80, 0x06)])
    lines += low(0xA5, 0x1A) + low(0xA1, 0xC0) + low(0xB1, 0x1C) + low(0xB5, 0x80)
    # FM ch4: the *upper* bank reuses the same low-byte registers ($A0/$A4/$B0/$B4).
    for base, value in [(0x30, 0x03), (0x40, 0x14), (0x50, 0x1E), (0x60, 0x04), (0x70, 0x00), (0x80, 0x0A)]:
        for off in (0, 4, 8, 12):
            lines += high(base + off, value)
    lines += high(0xA4, 0x0B) + high(0xA0, 0xF0) + high(0xB0, 0x02) + high(0xB4, 0xC0)
    if with_ssg:
        lines += low(0x00, 0xA0) + low(0x01, 0x0A) + low(0x02, 0x40) + low(0x03, 0x0C)
        lines += low(0x04, 0x10) + low(0x05, 0x08) + low(0x07, 0x38)
        lines += low(0x08, 0x0C) + low(0x09, 0x0D) + low(0x0A, 0x0E)
    # ADPCM-A ch0 and ch2.
    lines += high(0x01, 0x30)
    for ch, (start, end) in [(0, (0x0000, 0x0010)), (2, (0x0200, 0x0210))]:
        lines += high(0x10 + ch, start & 0xFF) + high(0x18 + ch, (start >> 8) & 0xFF)
        lines += high(0x20 + ch, end & 0xFF) + high(0x28 + ch, (end >> 8) & 0xFF)
        lines += high(0x08 + ch, 0xC0)
    # ADPCM-B.
    lines += low(0x12, 0x00) + low(0x13, 0x00) + low(0x14, 0x20) + low(0x15, 0x00)
    lines += low(0x19, 0x00) + low(0x1A, 0x30) + low(0x1B, 0xC0) + low(0x11, 0xC0)
    # Start everything.
    lines += low(0x28, 0xF0) + low(0x28, 0xF1) + low(0x28, 0xF5)  # ch0, ch1, ch4 (bit2 = bank)
    lines += high(0x00, 0x05) + low(0x10, 0x80)
    lines += ["g 4000"]
    # Mid-run: FM ch0 pitch, ADPCM-A ch1 on, ADPCM-B repeat, SSG volume.
    lines += low(0xA4, 0x16) + low(0xA0, 0x20)
    lines += high(0x11, 0x04) + high(0x19, 0x00) + high(0x21, 0x04) + high(0x29, 0x00)
    lines += high(0x09, 0xC0) + high(0x00, 0x02)
    lines += low(0x10, 0x90)
    if with_ssg:
        lines += low(0x09, 0x07)
    lines += ["g 4000"]
    # Shut everything down: FM ch1, ADPCM-A all, ADPCM-B reset.
    lines += low(0x28, 0x01) + high(0x00, 0xBF) + low(0x10, 0x01)
    return lines + ["g 4000"]


# ---------------------------------------------------------------- comparison

def load(path):
    raw = Path(path).read_bytes()
    return list(struct.unpack("<%di" % (len(raw) // 4), raw))


def compare(name, ymfm_path, ours_path, count, note=""):
    ymfm = load(ymfm_path)
    ours = load(ours_path)
    n = min(len(ymfm), len(ours), count)
    exact = sum(1 for i in range(n) if ymfm[i] == ours[i])
    peak_y = max((abs(v) for v in ymfm[:n]), default=0)
    peak_o = max((abs(v) for v in ours[:n]), default=0)
    ok = exact == n and n == count and len(ymfm) >= count and len(ours) >= count
    where = ""
    if not ok:
        first = next((i for i in range(n) if ymfm[i] != ours[i]), None)
        if first is None:
            where = f" length mismatch: ymfm {len(ymfm)} ours {len(ours)} expected {count}"
        else:
            where = f" first diff #{first}: ymfm {ymfm[first]} ours {ours[first]}"
    status = "OK  " if ok else "FAIL"
    print(f"  {status} {name:<34} {exact:>6}/{n} identical  peak {peak_y}/{peak_o}{where}{note}")
    return ok


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--rom", help="sample ROM (v1.bin) for the ADPCM-A/B cases")
    ap.add_argument("--keep", help="keep the generated sequences in this directory")
    args = ap.parse_args()

    rom = Path(args.rom).resolve() if args.rom else None
    if rom and not rom.is_file():
        sys.exit(f"no such sample ROM: {rom}")
    harness, ours = build()
    outdir = Path(args.keep) if args.keep else Path(tempfile.mkdtemp(prefix="ymfm-bitexact-"))
    outdir.mkdir(parents=True, exist_ok=True)

    def run(name, lines, ssg_only=False):
        # The expected length is whatever the sequence asked for: `g n` is n chip-rate samples.
        count = sum(int(line.split()[1]) for line in lines if line.startswith("g "))
        seq = outdir / f"{name}.txt"
        seq.write_text("\n".join(lines) + "\n")
        ym, me = outdir / f"{name}.ymfm.raw", outdir / f"{name}.ours.raw"
        cmd = [str(harness), str(seq), str(ym), str(outdir / f"{name}.ssg.raw")]
        if rom:
            cmd += [str(rom)]
        subprocess.run(cmd, check=True, stderr=subprocess.DEVNULL)
        src = outdir / f"{name}.ssg.raw" if ssg_only else ym
        env = {"KOF98_SSG_ONLY": "1"} if ssg_only else {}
        if rom and not ssg_only:
            env["KOF98_ADPCM_ROM"] = str(rom)
        subprocess.run([str(ours), str(seq), str(me)],
                       check=True, stderr=subprocess.DEVNULL, env={**os.environ, **env})
        return compare(name, src, me, count * (2 if not ssg_only else 1))

    ok = True
    print("FM (ymfm data[0]/data[1])")
    ok &= run("fm-single-lo-hi", fm_single("lo-hi"))
    ok &= run("fm-single-hi-lo", fm_single("hi-lo"))
    ok &= run("fm-multi-4ch", fm_multi())

    print("FM with LFO (ymfm data[0]/data[1])")
    ok &= run("lfo-pm3", fm_lfo(0x08 | 3, 0xC0 | 0x03, False))
    ok &= run("lfo-am3", fm_lfo(0x08 | 3, 0xC0 | 0x30, True))
    ok &= run("lfo-pm5-am2", fm_lfo(0x08 | 5, 0xC0 | 0x25, True))
    ok &= run("lfo-off-am-enabled", fm_lfo(0x00, 0xC0 | 0x30, True))
    ok &= run("lfo-fastest-pm7-am3", fm_lfo(0x08 | 7, 0xC0 | 0x27, True))
    ok &= run("lfo-multi-and-rate-changes", fm_lfo_multi())

    print("SSG (ymfm data[2], ours `ssg_trace`)")
    ok &= run("ssg-tones-noise-env", ssg_tones(), ssg_only=True)

    if rom:
        print("ADPCM-A (ymfm data[0]/data[1])")
        ok &= run("adpcm-a-six-keyoff", adpcm_a_six())
        print("ADPCM-B (ymfm data[0]/data[1])")
        ok &= run("adpcm-b-dn-ffff", adpcm_b(0xFF, 0xFF))
        ok &= run("adpcm-b-dn-0800", adpcm_b(0x00, 0x08))
        ok &= run("adpcm-b-dn-4000", adpcm_b(0x00, 0x40))
        ok &= run("adpcm-b-repeat", adpcm_b(0x00, 0x20, control=0x90, end=0x0004))
        ok &= run("adpcm-b-pan-left-then-stop",
                  adpcm_b(0xFF, 0x7F, pan=0x80, mid=low(0x10, 0x01) + ["g 2000"]))
        ok &= run("adpcm-b-level-0", adpcm_b(0x00, 0x10, level=0x00))
        ok &= run("adpcm-b-dollar-18-dummy-read", adpcm_b_dummy_read([0x00, 0x55, 0xAA], False))
        ok &= run("adpcm-b-dollar-18-repeat", adpcm_b_dummy_read([0xFF, 0x11], True))
        ok &= run("adpcm-b-restart",
                  adpcm_b(0x00, 0x40, end=0x0002)
                  + low(0x12, 0x08) + low(0x13, 0x00) + low(0x14, 0x0A) + low(0x15, 0x00)
                  + low(0x10, 0x80) + ["g 6000"])

        print("All four generators at once")
        ok &= run("all-four-nossg", all_four(False))
        # ymfm keeps the SSG in its own slot; a driver sums it in. Check that arithmetic directly.
        seq = outdir / "all-four-ssg.txt"
        lines = all_four(True)
        seq.write_text("\n".join(lines) + "\n")
        subprocess.run([str(harness), str(seq), str(outdir / "af.ym.raw"), str(outdir / "af.ssg.raw"), str(rom)],
                       check=True, stderr=subprocess.DEVNULL)
        subprocess.run([str(ours), str(seq), str(outdir / "af.ours.raw")],
                       check=True, stderr=subprocess.DEVNULL,
                       env={**os.environ, "KOF98_ADPCM_ROM": str(rom)})
        base = load(outdir / "all-four-nossg.ours.raw")
        ssg = load(outdir / "af.ssg.raw")
        both = load(outdir / "af.ours.raw")
        n = min(len(base), len(ssg) * 2, len(both))
        bad = sum(1 for i in range(n)
                  if max(-32768, min(32767, base[i] + ssg[i // 2])) != both[i])
        print(f"  {'OK  ' if bad == 0 else 'FAIL'} {'ours(all) == ours(noSSG)+ymfm SSG':<34} "
              f"{n - bad:>6}/{n} identical")
        ok &= bad == 0
    else:
        print("ADPCM-A / ADPCM-B: skipped (pass --rom to include them)")

    print()
    print("all generators bit-exact against ymfm" if ok else "MISMATCH")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
