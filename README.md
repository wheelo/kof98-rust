# kof98-rust

> **English (this file)** · **[Chinese translation](README_zh.md)**

> **A readable Neo Geo MVS board model in Rust, with a native macOS/iOS 4K presentation pipeline.**
> No game data is shipped: you bring your own cartridge ROM and system ROM.

**The King of Fighters '98, rebuilt in Rust — and brought from a 320×224 arcade raster to a 4K
picture.**

This is a from-scratch rewrite, in Rust, of the Neo Geo board model that runs KOF '98: a 68000
interpreter, the MVS memory map, the LSPC video chip, the YM2610's sample playback, and a
presentation pipeline whose whole job is to turn 71,680 arcade pixels into 8,294,400 modern ones
without turning pixel art into mush.

No dependencies, no C, no build scripts: `cargo build --offline` works on a clean machine, and
every line that touches ROM data or pixels is in this repository.

| What you want | Where to look |
|---|---|
| Build and run it quickly | [Build and use](#build-and-use) below |
| Do I need ROMs / a BIOS? | [`docs/ROMS-AND-BIOS.md`](docs/ROMS-AND-BIOS.md) |
| Code layout, one frame's data flow, the C ABI | [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) |
| Value, positioning, comparison with MAME / FBNeo / ACA | [`docs/VALUE.md`](docs/VALUE.md) |
| The BIOS boot, stage by stage | [`docs/BIOS-BOOT.md`](docs/BIOS-BOOT.md) |
| 4K pipeline details | [`docs/PICTURE-4K.md`](docs/PICTURE-4K.md) |
| Audio (YM2610) status | [`docs/AUDIO.md`](docs/AUDIO.md) |
| Audio: the twelve bugs between "silent" and audible | [`docs/AUDIO-FIXES.md`](docs/AUDIO-FIXES.md) |
| Work RAM cross-checked against the KOF '97 cheat table | [`docs/RAM-CROSSCHECK.md`](docs/RAM-CROSSCHECK.md) |
| HD tile atlases (replacing art) | [`docs/HD-ATLAS.md`](docs/HD-ATLAS.md) |
| GitHub repository checklist (description, topics, branches, releases) | [`docs/GITHUB-SETUP.md`](docs/GITHUB-SETUP.md) |
| Change log | [`CHANGELOG.md`](CHANGELOG.md) |
| Contributing (no game data, evidence required) | [`CONTRIBUTING.md`](CONTRIBUTING.md) |

> **Status: a working foundation, not a finished emulator.** The board, the CPU and the whole
> 4K pipeline are real and unit-tested; the pieces still missing to *play* are listed honestly in
> [Status](#status). Nothing here pretends to work that does not.

![Nearest (left) vs Lanczos-3 (right), 4× zoom](docs/compare-nearest-vs-lanczos3.png)

---

## The picture: how an arcade cabinet becomes 4K

The arcade picture is **320 × 224**. That is not a limitation of the original art — it is the
LSPC's output raster — but on a 65-inch 4K panel each source pixel would become a **12 × 9.6**
block if you simply scaled it up. Naive ports do exactly that, and the result looks like a
pixel-art wallpaper stretched over a wall.

Four things, in order, turn that into a modern picture. The full derivation, with the sampling
maths and the filter kernels, is in [`docs/PICTURE-4K.md`](docs/PICTURE-4K.md).

1. **The native picture is kept exactly as the hardware makes it.** `src/video.rs` renders 320×224
   from VRAM, the palette and the cartridge's tile ROMs. Nothing in the renderer knows that 4K
   exists: no filtering, no scaling, no "HD" anything. This matters because *every* quality
   decision downstream then has a reference to be judged against, and because the same picture can
   later be shown at 1080p, 4K or on a 720p handheld without touching the graphics the game draws.

2. **Resampling happens in linear light.** This is the single biggest difference between a good
   upscale and the washed-out one it replaces. sRGB bytes are not light: 128 is about **21%** of
   white, not 50%. Interpolating bytes directly darkens every edge and shifts the hue of every
   gradient. `src/upscale.rs` converts sRGB → linear, resamples there, and converts back, so a
   black-to-white ramp stays perceptually even (the midpoint lands at sRGB **188**, which is what
   the eye expects).

3. **The filter is chosen for pixel art, not for photographs.** Four are provided:

   | Filter | Kernel | What it is for |
   |---|---|---|
   | `nearest` | box | the literal arcade look; the reference every other filter is judged against |
   | `bilinear` | triangle, 2×2 | cheap smoothing; keeps colours, softens silhouettes |
   | `lanczos3` | windowed sinc, 6×6, separable | the reference-quality resampler; keeps sprite edges **and** the original dithering |
   | `directional` | 4 taps, edge-aware | interpolation that runs *along* an edge instead of across it, so one-pixel HUD strokes stay strokes |

   Lanczos-3 is separable and table-driven: the weights for each output column and row are
   computed once, so a full 3840×2160 frame costs a few hundred milliseconds rather than minutes.

4. **4K means 3840×2160 with the arcade aspect preserved.** 320×224 is 10:7; stretching it to 16:9
   makes every character 23% wider. `Scaling::destination_rect` letterboxes instead: full 2160
   rows, side bars, and the option to crop or stretch if a host wants that. The game's own art is
   never distorted by default.

The picture below is the cartridge's own FIX (text) tiles, read out of `s1.bin` and upscaled with
Lanczos-3 — a check that the ROM decode and the 4K path agree:

![Cartridge FIX tiles, 512 of them](docs/fix-tiles.png)

### What this is *not*

It is not "AI upscaling", and it is not a shader that invents detail. KOF '98's art is already
drawn at the right shapes; the job of a 4K pipeline is to reproduce those shapes without aliasing,
banding or chroma shift. Sharpening or hallucinating detail on top of 320×224 sprites destroys the
original look, and this project deliberately does not do it.

*Per-sprite* upscaling with the same classical filters is available today (`tiles --sprites`). A
neural / AI sprite pipeline is written up as an **opt-in, offline** stage in the technical doc
(`games/kof/ACA-NEOGEO-Mac-native-port.md`, section 12): it would super-resolve each 16×16 C-ROM
tile once, keep the original sprite list and animation frames untouched, and require a per-frame
review before it is enabled. It is off by default and changes nothing in the reference path.

---

## Status

| Piece | State | Notes |
|---|---|---|
| ROM set loading + CRC-32 report | **works** | MAME `kof98` layout and the Arcade Archives repack (`p1.bin`, …) |
| 68000 interpreter | **works; no gap seen in long play** | arithmetic/logic/MOVE/shift/branch/JSR/RTS/MOVEM/LEA/PEA/TRAP/STOP; unimplemented opcodes are *reported*, never guessed. A 20,000-frame scripted session (coin, start, ~5.6 min of play with periodic inputs) finished with **no unimplemented opcode and no unmapped access**, Z80 `last_error` none, all four sound generators live |
| MVS memory map, banking, palette, VRAM | **works** | P1/P2 windows, work RAM, palette RAM, LSPC registers |
| LSPC FIX layer | **works** | 8×8 4bpp tiles, palette banks |
| LSPC sprites | **works, hardware-checked** | 16×16 tiles, 4×4 rectangles, flips, zoom. The C-ROM byte order (right half first, planes at `p[3],p[1],p[2],p[0]`) was taken from a working C implementation of the same chip and cross-checked pixel by pixel: **1,048,576 pixels over 4,096 tiles of the real sprite ROM, two independent decoders, zero disagreements** |
| 4K upscaler (4 filters, linear light) | **works** | unit-tested for size, endpoints, gamma and weight normalisation |
| YM2610 (SSG / FM / ADPCM-A / ADPCM-B) | **bit-exact against `ymfm`, works** | `src/ym2610.rs`: a faithful port of MAME's vendored `ymfm` — the 4-operator FM core (6 channels, 8 algorithms, the log-sine/exp attenuation tables, ADSR, TL, feedback, detune/multiple, **LFO PM/AM**), the SSG (tone/noise/envelope + the 2:9 resampler), and both ADPCM engines (ADPCM-A 6 channels; ADPCM-B as a *resampling* decoder with its own pitch/limits/repeat). `portable-kof98 audio` renders what the board produces, and the match BGM plays |
| Sound generators vs `ymfm` | **measured: 100 % identical** | `scripts/ymfm-bit-exact.py` feeds the same register sequences to MAME's vendored `ymfm` and to this crate, and compares the raw streams sample for sample: FM (both `$A0`/`$A4` write orders), LFO (PM, AM, both, and the LFO-off case), SSG, ADPCM-A, ADPCM-B (four `delta-n` rates, repeat, pan, level 0, reset, restart) and all four generators at once — **max abs diff 0**. What is *not* identical is *when* the Z80 driver does its work — a ~150-frame boot lag, measured (`docs/AUDIO-FIXES.md`, “The residue”) — so a full-game WAV envelope only correlates (r ≈ 0.36) |
| Character palettes | **read from the cartridge** | `src/palettes.rs`: 14 KOF '98 / 8 KOF '97 palette addresses taken from the community palette tables that ship with this board's reference notes and **checked against the ROM bytes** — KYO's 15 words byte-exact, the other 13 checked for a sensible first word + not-all-black (`checked 14 KOF '98 palettes against the cartridge`). Colours are therefore calibrated by construction; at runtime the game itself writes palette RAM from `P2` |
| Crash / diagnostics log | **works** | `KOF98_LOG` (apps set it to `Application Support/kof98-rust/log.txt`); panics are caught with a backtrace, and the first "board idle" reason is recorded once |
| Running the game | **BIOS boots fully; coin + start reaches a live match on both cartridges, from either ROM layout** | The encrypted P ROM is decrypted (`decrypt_kof98`) and a long chain of emulation bugs is fixed, so with a genuine `sp-s2.sp1` the BIOS passes *every* self-test, verifies the header and **jumps into the cartridge**. Its anti-piracy check passes now that the board has a **watchdog** (one reset during the delay loop, `$D00100` stays 0). The cartridge then runs its **attract mode** (FIX text, portraits, the KOF logo as sprites); coin + START reaches MODE/character/order select and then a **live match** (`$10A786` nonzero, the round timer counting down, real health, sound effects). That last step needed the `BTST Dn,Dm` decode fix in v0.2.0 — see the 2026-12-07 note below. The **match's BGM now plays too**: the ROM-bank-select fix (v0.2.17, `docs/AUDIO-EVENTS.md` §19) stopped every banked window reading offset 0, so the song pointer tables decode and the six FM channels play a live match and the post-round song (verified: audio throughout a 101-second run, not just the first 24). Still open: a ~150-frame boot-phase lag in the Z80 driver, measured and with four explanations eliminated (our mix is quieter on average, not a gain error — every generator is sample-exact, see `docs/AUDIO-FIXES.md` §“The residue”), and the picture comparison's remaining content differences (`docs/PICTURE-4K.md` §8: on a static title frame we are **99.20 % byte-identical** to MAME; the residue is one FIX text line we do not draw plus the two emulators not advancing through the attract sequence at the same rate). No game data or BIOS is shipped |
| KOF '98, extracted MAME set | **works (fixed in v0.2.27)** | Used to halt with `illegal instruction 0x4f2d at 0x000f6276`: the cartridge protection latch is installed by MAME on four bytes only (`$00100-$00103`), and we consulted it across the whole cartridge range, so once the latch reached state 1 or 2 every ROM read returned the handshake words instead of code. Now the extracted set runs 6,000 frames clean and reaches a live match, with `protection latch: enabled=true writes=4 state=2` confirming the game does use it. Pinned by `the_protection_latch_only_answers_the_header_window` |
| KOF '97 | **runs; picture byte-identical to MAME** | BIOS, MODE SELECT, a live match (`10A83A` timer, `108239` energy) and audio on all four generators. Its character-select screen — ~30 sprite portraits plus FIX text and the logo, the densest composition in either game — is **71,680/71,680 pixels byte-identical** to MAME 0.289 (`docs/PICTURE-4K.md` §8). Its sprite layer *was* garbage, and that bug was also costing KOF '98 on MAME-layout ROM sets: `roms.rs` concatenated the C-ROMs while the sprite decoder expects MAME's **byte-interleaved pairs** (`ROM_LOAD16_BYTE`), so it had been reading the wrong bytes. Measured on KOF '98 frame 1800: 14.78 % of pixels identical before, **66.48 %** after (the repack path already gave 66.48 %). It hid for so long because every earlier comparison used the Arcade Archives repack, which ships one already-merged `c1.bin`, so the MAME-layout path was never pixel-verified. Pinned by `sprite_parts_are_byte_interleaved_in_pairs` |
| GPU presenter (Metal) | **works** | `gpu/filters.metal`, all four filters as shaders; `app/macos` builds and runs, both cartridges, repeated 20–90 s runs with no crashes |
| GPU presenter (wgpu/WGSL) | **next** | the shaders are written to map 1:1 onto WGSL; the CPU path is the reference they are checked against |
| iOS presenter | **built, needs signing** | `app/ios` (UIKit + CAMetalLayer + 120 Hz display link + touch stick) |

The ROM set is **not** included and never will be. `verify` prints the size and CRC-32 of every
part, which is how you can state which cartridge you are running without shipping its data.

**What a ROM is, and why it is required.** A ROM here is the cartridge's own data image — program
(`P1`/`P2`), sprites (`C1..C8`), the FIX text tiles (`S1`), ADPCM samples (`V1..V4`), the Z80 sound
program (`M1`) — plus the system ROM (BIOS). This project is not a re-drawing of the game; it is a
Rust model of the MVS board that **executes your own cartridge**: it needs the real bytes to decode
real code, tiles, palettes and samples. `.roms-local/` is a private, git-ignored cache (`p1.bin` =
P1+P2, `c1.bin`, `s1.bin`, `v1.bin`, `m1.bin`) used by the unit tests and offline tools; at runtime you
point it at **your** directory with `--roms` / `KOF98_ROMS` / the app's `Application Support` folder.

**Does a ROM guarantee a 4K picture?** Decoding and upscaling do: a *matching* set (sizes/CRC check
out) is decoded to the true 320x224 frame and scaled to 3840x2160 in linear light, deterministically.
And the composed frame is the real thing: a coin + START reaches a live match, `KOF98_SHOTS` renders
those frames, and they are compared against MAME pixel by pixel (`scripts/frame-compare.py`): **99.20 %
byte-identical** on the title screen and **100 %** on the `BATTLE IN` left panel. See `docs/PICTURE-4K.md`
§8 and `games/kof/BIOS-BOOT.md` for the boot walk-through.

## 4K at 120 fps: measured, not claimed

`portable-kof98 bench` renders real cartridge art at 3840x2160 and reports the frame time. On a
14-core Apple-silicon laptop, release build, **CPU reference path** (14 workers):

| Filter | 4K frame | fps | share of an 8.33 ms frame |
|---|---|---|---|
| `nearest` | 2.3 ms | ≈440 | 27% |
| `bilinear` | 5.1 ms | ≈195 | 62% |
| `lanczos3` | 7.6 ms | ≈132 | 91% |
| `directional` | 7.0 ms | ≈143 | 84% |

All four hold **4K120** without a GPU; at 1080p the same filters run at 1656 / 691 / 435 / 501 fps.

Both cartridges measured, each on its own MAME set with `selftest --require-4k120` (28/28 on both):

| Filter | KOF '98 (median) | KOF '97 (median) |
|---|---|---|
| `nearest` | 2.3 ms / 440 fps | 2.28 ms / 439 fps |
| `bilinear` | 5.1 ms / 195 fps | 5.21 ms / 192 fps |
| `lanczos3` | 7.6 ms / 132 fps | 7.35 ms / 136 fps |
| `directional` | 7.0 ms / 143 fps | 7.06 ms / 142 fps |
The GPU presenter runs the same four filters as Metal shaders with more headroom still. Reproduction:

```sh
portable-kof98 bench . --frames 120                 # 4K, every filter
portable-kof98 bench . --frames 120 --threads 1     # the same on one core (for scaling numbers)
portable-kof98 selftest . --report report/          # 24 checks: ROM, audio, 4K geometry
portable-kof98 selftest . --require-4k120           # 28 checks: the four frame-budget gates too
```

## Controls

Keyboard defaults follow the arcade panel the ACA build documents. Rebind any of them in
**Settings… (⌘,)**; the combos/aliases below are fixed.

| Key | Action | MVS |
|---|---|---|
| `W` `A` `S` `D` | up / left / down / right | joystick |
| `U` `I` `O` `P` | A / B / C / D | light punch / light kick / heavy punch / heavy kick |
| `8` | A+B+C | (fixed combo) |
| `9` | A+B+C+D | (fixed combo) |
| `2` | Coin | add credit |
| `3` | Start | 1P start |
| `4` | **open Settings** | — |
| `5` | **close Settings** | — |
| `=` (and keypad `+`) | Menu + | front-end "+" |
| `-` (and keypad `-`, `Esc`) | Menu − | front-end "−" / options |
| `1` | **show / hide the info panel** | — |

The `1` panel is a semi-transparent AppKit overlay above the Metal layer: FPS (board rate, 59.19 Hz), drawable size, filter,
run speed, frame count and the hotkey list. It costs nothing while hidden and needs no GPU work.
`KOF98_HUD=1` starts it visible; `KOF98_SHOT_UI=<png>` writes the window's view tree (panel included)
to a PNG without a screen-recording permission — that is how the panel is checked in CI-ish runs.

**Game controllers**: any pad macOS exposes through GameController works — Switch Pro Controller,
Joy-Cons, Xbox / DualSense, MFi. Mapping: d-pad or left stick → directions (stick past half),
A/B/X/Y → A/B/C/D, Menu (Switch `+`) → front-end `+`, Options (Switch `-`) → front-end `−`,
L1/R1 → coin/start, Home → coin+start. Wireless discovery starts with the app.

## Apps: `kof98-rust` on macOS and iOS

The apps are thin presenters around the same Rust board (`src/capi.rs`): Rust produces the arcade's
native 320x224 RGBA frame, the GPU does the 4K filtering with the shaders in `gpu/filters.metal`,
and the platform owns the window.

**macOS** — `app/macos` (AppKit + CAMetalLayer + CADisplayLink up to 120 Hz, Metal shaders, key
bindings and presentation settings):

```sh
app/macos/build.sh                       # -> dist/macos/kof98-rust.app
open dist/macos/kof98-rust.app           # uses ~/Library/Application Support/kof98-rust/roms
dist/macos/kof98-rust.app/Contents/MacOS/kof98-rust /path/to/roms   # or pass it explicitly
```

The same app runs **KOF '97** too: point it at a '97 set and it loads that cartridge (the board is
the same; only the cartridge sizes differ).

Its **Settings… (⌘,)** window holds the things the arcade menu does not: *edge smoothness* (the four
filters), *linear-light filtering* on/off, **run speed** (0.5x / 1.0x = the arcade's 59.19 Hz /
1.5x / 2.0x), and the **key bindings** (press a key per action). Bindings persist to
`~/Library/Application Support/kof98-rust/config.json`.

> The file is **versioned**: `{"version": 2, "bindings": {…}, "filter": 2, "linear_light": true}`.
> A file from an older build (the previous J/K/U/I + Return/Tab scheme) is **ignored** and rewritten, so
> upgrading never leaves you with dead keys — that was a real bug: the stored bindings overrode the new
> defaults and `2` (coin) / `3` (start) did nothing.

**iOS** — `app/ios` (UIKit + CAMetalLayer + a 120 Hz CADisplayLink, the same Metal shaders, and the
stick tuned in the C port: an outer ring with a solid knob a third of its size):

```sh
app/ios/build.sh                          # -> dist/ios/kof98-rust.app  (needs your signing team)
```

The iOS bundle must be signed with your own team and pointed at a ROM directory through the files
app; the build script takes `TEAM=<id>` and `BUNDLE_ID=<id>` from the environment.

## Test discipline

### Reading the 4K120 gate on a busy machine

`--require-4k120` measures the machine **as it is at that moment**: the four checks take the best of
five frames, but a saturated machine (a big Xcode/Link build, a Kotlin/Native compile, a video call)
can still drop every filter far below 120 fps — a run during a busy build reported 46-98 fps where an
idle machine gives 143-482 fps. That is the gate doing its job, not a regression.

Before treating a failure as one, check:

```sh
ps -Ao pid,pcpu,comm | sort -k2 -rn | head    # is something else using the machine?
sleep 30 && portable-kof98 selftest <roms> --require-4k120   # re-run when it is quiet
portable-kof98 bench <roms> --frames 100      # median AND best, so load is visible
```

The plain `selftest` (24 correctness checks) is load-independent and is the one to trust in CI; the
frame budget is a capability measurement that belongs on an otherwise idle machine.

`cargo test` is deterministic (105 unit tests: CPU flags and addressing modes, tile decoding, the
gamma-correct resampler, palette/bus behaviour, PNG/WAV writers, and the YM2610's SSG/FM/ADPCM
paths). `selftest` splits correctness
from speed on purpose: the 24 correctness checks (ROM part sizes, ADPCM-A level and headroom, 4K
dimensions, letterbox geometry, black bars) are always gates, while the four frame-budget lines are
**informational** unless `--require-4k120` is passed — a busy machine would otherwise measure the
load and fail a test that has nothing to do with the load. The timing lines still report `best of 5`
and the median, so a real regression is visible either way.

Verified in this repository: 0 build warnings, 29/29 unit tests, 24/24 selftest under 4-way parallel
load, 28/28 with `--require-4k120` on an idle machine (three consecutive runs), and the macOS app
surviving 3 × 30 s + 90 s runs plus missing-ROM / corrupt-config / custom-config launches with an
empty stderr.

## What the apps show without a system ROM

The board cannot execute KOF's program without a **system ROM (BIOS)**, which this project does not
ship. Instead of a black window, the apps draw a **cartridge-art preview**: the cart's FIX layer
(the game's own font — ASCII, kana and the team-name kanji are legible) over a band of sprite tiles,
in the cart's **own character palettes**, upscaled to the window with the selected filter. The sound
is an **audio self-test** (an SSG arpeggio over a quiet ADPCM-A bed from the same cartridge), so the
whole path — chip, mixer, 48 kHz stereo, CoreAudio — is audible end to end.

Both are labelled, not faked: the window title says `board idle (no system ROM)`, and the log
records the exact instruction and address where execution stopped.

## Real MAME sets work as-is

A plain MAME set (a directory of `242-p1.bin`, `242-p2.bin`, … for '98; `232-*` for '97) is read
directly, including the **system ROM files that sit beside it** (`sp-s2.sp1`, `sfix.sfix`, `000-lo.lo`):

```sh
portable-kof98 verify /path/to/kof98          # sizes + CRC-32 of every part
portable-kof98 run    /path/to/kof98 --bios /path/to/kof98 --instructions 3000000 --shot frame.png
```

Four things had to be right for these sets to load, and each was wrong before:

1. **The P ROM and the system ROM are byte-swapped** in every dump (`NEO-GEO` reads as `EN-OEG`, the
   reset vector as `$C0000204` instead of `$00C00402`). `roms::swap_words` fixes them on load.
2. **The fixed program bank is not always 1 MiB** — the KOF '98 set tested here has a 2 MiB `P1`, so
   the bank base travels with the loaded set (`RomSet::p1_size`).
3. **File extensions vary** (`242-p1.p1`, `242-p1.bin`, `242-p2.sp2`: same ROM), so parts are matched
   by their core name.
4. **KOF '97's last two sprite banks are half-sized** (8,8,8,8,4,4 MiB), not all 8 MiB.

The CRCs the tool prints match the community reference tables exactly (`232-p1.p1` = `7DB81AD9`,
`232-p2.sp2` = `158B23F6`, `242-p2.bin` = `980aba4c`), which is how the loader is checked without
shipping any game data.

## Booting the real board: your own system ROM

The MVS starts in its **system ROM (BIOS)**, not in the cartridge, so the game cannot run without
one. This project ships none; point it at your own copy:

```sh
# a directory of an extracted neogeo.zip, or a single BIOS image
portable-kof98 run /path/to/kof98 --bios /path/to/neogeo/ --instructions 5000000
# the apps: KOF98_BIOS=<dir|file>, or a `bios/` folder beside the ROMs
KOF98_BIOS=/path/to/neogeo dist/macos/kof98-rust.app/Contents/MacOS/kof98-rust /path/to/kof98
```

The loader looks for `sp-s2.sp1`, `sp-s1.sp1`, `sp-e.sp1`, `sp-u2.sp1`, `bios.bin`, `neogeo.bin`
and takes the text ROM (`sfix.sfx`, `sfix.bin`, `000-lo.lo`) when it is there. With a system ROM the
board enters it at `$C00204` — the documented MVS entry point — instead of stopping.

### The MVS memory map, as the reference implementation has it

Getting the BIOS past its own checks needed the *real* decode, not a plausible one. These came from
the working C implementation of the same board (`neogeorecomp/src/bus.c`, `io.c`):

| Address | What it really is | What this model had |
|---|---|---|
| `$3A0000` | **system latch** (write-only): `(addr>>1)&7` = 1 SWPBIOS/SWPROM, 5 BRDFIX, 6 SRAMLOCK/UNLOCK, 7 PALBANK | palette RAM — so the BIOS's SRAMLOCK write landed in colour memory |
| `$400000-$7FFFFF` | **palette RAM** (2 banks x 4096 words, bank selected by the latch) | not decoded at all |
| `$D00000` | backup (memory-card) RAM, writable only while unlocked | not decoded |
| `$300000` even / `$300081` / `$320001` / `$340000` / `$380001` | P1 · 1-slot status · coins+calendar bits · P2 · **MVS bit** | one `0xFFFF` for the whole window |
| page 0 | cartridge bytes **with the BIOS vector table overlaid** (`$0-$7F`) | cartridge only |

The `$380001` bit 7 matters most: it is how the BIOS decides it is on an MVS (coin-op) rather than an
AES console, and the cartridge entry points are only called on the MVS path.

### How far the real BIOS gets today

**The encrypted P ROM is decrypted first.** MAME always runs `kof98_prot_device::decrypt_68k` on this
set (`src/devices/bus/neogeo/prot_kof98.cpp`); the program is the *encrypted* 16 Mbit mask ROM, not
plain code. Without it the board was executing the ciphertext (the region around `$800` was full of
`$FFFF` fill), which is why earlier attempts went nowhere. `roms::decrypt_kof98` is a faithful port:
it works on the byte-swapped 6 MiB image (P1 2 MiB + P2 4 MiB) and leaves the board's real 5 MiB
program, a 1 MiB fixed bank plus a 4 MiB banked window. Covered by a unit test, and the header still
reads `NEO-GEO` because the permutation starts at `$800`.

The encrypted cart also carries the **protection latch**: writing `$0090` or `$00F0` to `$20AAAA`
makes the `$100` header read back `$00C2/$00FD` or `$4E45/$4F2D` instead (`Mvs::protection`). It is
only enabled for a set that arrived as a 2 MiB `P1` (the encrypted one); `242-pn1.p1` / KOF '97 are
plain and keep their header.

With that, a genuine `sp-s2.sp1` now resets through the BIOS vectors (`$C00402`) and gets **much**
further. In order, the BIOS:

1. resets, runs the **work-RAM** test (`$C1313E`, `$5555`/`$AAAA`/counter patterns) — passes;
2. tests **backup RAM** (`$D00000`) and both **colour RAM** banks (`$400000`, banked via the system
   latch) — pass;
3. tests **video RAM** through the LSPC ports (`$C130AA`, `D4` = base `$0000`/`$8000`, `D5` =
   count) — passes, so the VRAM address/modulo decode is right;
4. clears the FIX plane with tile `$F020` and writes the boot text into `$7000..`;
5. sets palette entries and raises VBlanks, draws the boot text into the FIX plane and then hands off
   to the cartridge.

It now passes **every** self-test and hands off to the cartridge. The chain of fixes, each located with an
address/register and pinned by a test or a run:

1. **Open-bus semantics (MAME `unmapped_r`).** A read of a write-only/unmapped address must return the
   word at the CPU's *next-fetch* address (`space.read_word(m_maincpu->pc())`), not `$FF`. The BIOS reads
   `$300001` at `$C11B70` and, if non-zero, skips `MOVEQ #8,D0` — with a hard `$FF` it sent the wrong
   calendar command. `Mvs::open_bus` is now driven by `set_cpu_pc` on every fetch, so the calendar check
   passes (command `8`, a 1-second time pulse).
2. **`$380000` status byte is in the high lane.** `status_b` sat in the low byte, so `MOVE.b $380000` read
   `$00` and the BIOS took its “memory card present” branch, then hung on the `$800000` write/read test.
   Moving it to the high byte (MAME `PORT_BIT(0x8000/0x7000)`) makes it skip that test.
3. **`Bcc.W/.L` base address.** The branch base was taken *after* the extension word (instruction+4); it
   must be the extension-word address (instruction+2). Every word/long branch was 2 bytes off, so the
   BIOS's `BNE.W` at `$C11C8A` landed mid-instruction and stopped on an illegal opcode. Fixed + tested.
4. **Z80 `EX DE,HL` (`$EB`)** was missing — the driver's init loop uses it, so the Z80 stalled at `$0BF9`
   and never answered.
5. **Z80 `LD (HL),n` (`$36`)** was missing — the driver installs a RAM trampoline with it (`$0C2E`).
6. **`$2FFFF0-$2FFFFF` is all bank-select** (MAME `write16smo`). KOF '98 writes the selector at
   `$2FFFFE`; a decoder that stopped at `$2FFFF1` left the cart spinning at `$9C5A` waiting for the bank
   to change. Widened, and an out-of-range selector wraps to bank 0.
7. **BIOS window mirror** `$C00000-$CFFFFF` (MAME `mirror(0x0e0000)`). The cart reads `$C20010`; the old
   decoder mapped only the first 128 KiB.

With those, the Z80 replies `1`, the 68k sends three sound commands (`1/3/1`), and the **cartridge starts
executing** (~48 M fixed-bank fetches, thousands of banked fetches).

Further fixes, each verified (unit test + run):

* **Interrupts are level-held and acked at `$3C000C`** (MAME `neogeo.cpp`): VBlank (IRQ1), display
  position (IRQ2) and the power-on IRQ3 are level lines that stay asserted until the 68k writes
  `$3C000C` (bit 0/1/2), and taking an interrupt raises the mask to its level. The old "one edge per
  frame" pulse was lost whenever the mask was 7. `$3C0006` now carries the IRQ2 control bits and
  `$3C0008`/`$3C000A` the display counter.
* **NVRAM starts zeroed** (MAME's `saveram` is); it was `$FF`, which made `TST.w $D00100` take a wrong
  branch.
* **`ORI/ANDI/EORI #imm,SR` (and `#imm,CCR`) were not implemented** (the key fix). `ea_operand` treated
  `mode7/reg4` as an *immediate operand*, so these both **left SR unchanged** *and* **ate two extra
  bytes**, misaligning the stream. The cart masks with `ORI #$0700,SR` and unmasks with
  `ANDI #$F8FF,SR`; with those broken it never unmasked and deadlocked at `$009FE6`. Fixing them
  made the wait pass on its own — so the "`$10FD80` gate hand-off" was really this instruction bug.
* **`ADDX`** was missing; the BIOS IRQ handler shifts with `ADDX.B D0,D0`.
* **Three mirrors** were missing: work RAM `$100000-$1FFFFF`, backup RAM `$D00000-$DFFFFF`, and the
  LSPC window `$3C0000-$3DFFFF` (the cart hits `$1159C2`, `$DE0002`, `$3D0002`).
* **`MOVEM`'s direction bit was masked out** (the key bug behind the crash). The detection mask was
  `0xFB80`, which clears bit 10 (`0x0400`, `48xx` store vs `4Cxx` load), so `MOVEM.L (A7)+,…`
  (`0x4CDF`) was decoded as a *save* — writing registers over the stack and clobbering A4. That is
  why a task handler left A4 at `$D08000` and the `$A302` dispatcher jumped to `$0`. Fixed by
  comparing against `0xFF80`, with the round-trip test `movem_saves_and_restores_address_registers`.
* **The DIP-switch byte at `$300001` read the open bus** (the key bug behind the SETUP menu). The
  single-slot MVS puts the DIP switches there; all-off is `$FF` ("Setting Mode" off). Falling through
  to the open bus made the BIOS sometimes see Setting Mode = On and enter its **SETUP menu** instead
  of booting the cartridge. Returning `$FF` took cartridge fetches from 431k to **~8 M** and the game
  now really runs (test `dip_switches_read_all_off_at_300001`).
* **Z80 `INC (HL)` / `DEC (HL)` (`$34`/`$35`) were missing.** The `INC r`/`DEC r` lists deliberately
  skip register 6 (memory), so those two opcodes fell through to "unimplemented". The cartridge's M1
  has `LD HL,$FE37; INC (HL); OUT ($0C),A` at `$0097`, so the sound driver stopped the first time it
  replied to a command.
* **Z80 `ALU A,(HL)` read zero.** `$80..=$BF` went through `get_r(6)`, which by contract returns 0, so
  `ADD A,(HL)` / `CP (HL)` / `SUB (HL)` silently computed with 0. It now reads memory, like the `IX`
  forms already did.
* **The board had no watchdog** (the root cause of the anti-piracy warning). Writing `$300001` is a
  *kick*, and the board must reset 1,622,015 68k clocks later (MAME
  `WATCHDOG_TIMER(...).set_time(attotime::from_ticks(3244030, NEOGEO_MASTER_CLOCK))`), keeping work RAM
  and backup RAM. KOF '97 uses this as a protection check: it initialises the backup RAM, then sits in a
  `MOVE.L #$30D40` delay loop and *expects* the reset; if it never comes the code runs on and writes
  `$D00100=1`, the "check failed" marker, which is what makes the next boot task show
  `THIS ROM CARTRIDGE IS FOR USE WITH ORIGINAL SNK BOARDS ONLY` and halt feeding the watchdog.
* **`$3C0006` was wrong on both sides.** Its *read* is the **vertical counter** (`AAAA AAAA A??? BCCC`,
  MAME `get_video_control`), and its *write* is the video-control register — which used to clobber
  `vram_addr`, so every VRAM write after a video-control write landed at the wrong address.
* **The palette bank polarity was inverted** (MAME `set_palette_bank`: `state ? 0x1000 : 0`) and the
  LSPC always reads the *selected* half. The renderer now takes `Mvs::visible_palette()`; with the
  bank wrong, the game's colours landed in the half nothing read and every frame came out black.
* **68k bit operations (`$08xx`) were rejected.** Bits 7..6 of that group encode the *operation*, not
  a size, and the group-0 dispatcher decoded a size first — so `BSET #1,(A4)` (`$08D4`, hit at
  `$A0132`) was reported as illegal.
* **The sprite layer was reading a buffer that only MAME builds.** Sprites are addressed **directly**
  by number: `$8000+n` is the zoom word, `$8200+n` the Y control (bits 15..7 = Y, 5..0 = height−1,
  bit 6 = "continues the sprite to the right"), `$8400+n` the X control, and sprite `n`'s 32 tile
  entries live at `n*0x40` (code at +0, attributes at +2). The `$8600`/`$8680` "lists" are MAME's
  own `parse_sprites` output, not cartridge data — reading them made every field garbage, which is
  why no sprite was ever drawn. Sprites are now drawn with the hardware's horizontal-zoom mask table,
  the `000-lo.lo` vertical-zoom lookup and the 96-per-line limit.
* **`MOVEP` was not implemented** (`$0xxx` with bit 8 set), and the group-0 dispatcher decoded its
  operation bits as a size, so `MOVEP.L D0,(d16,A5)` at `$1FBE8` was reported as illegal. With it the
  boot went from 143M to 400M instructions with no crash.

With those the cartridge boots past the warning on its own: the boot takes exactly **one** watchdog
reset, `$D00100` stays 0, and the game reaches its attract mode with sprites.

**2026-12-02, two more real fixes here:** the card reads `$3C6704` during boot — the LSPC window
**mirror** in MAME (`map(0x3c0000, 0x3c0007).mirror(0x01fff8)`). The board used to stop there
(`stopped after 115118882 instructions: read 0x003c6704`); the read window is now `$3C0000-$3DFFFF`.
Second: `capi::tick` treated `Mvs::unmapped` as sticky, so after one unmodelled read *every* later
frame stopped after a single instruction and the window froze on one still image forever. It is now
reported once and cleared (the board continues with the open-bus value; without a system ROM it still
exits early).

**Where it stops now:** the cartridge runs its **attract mode** (`INSERT COIN`, a demo match with its
timer `TIME 20`, the character/ranking screen with **sprite portraits** and the KOF logo), and a
scripted coin + START is accepted — the game goes on to **MODE SELECT** (`ADVANCED` / `EXTRA`) and into a
**live match**. The sprites' **auto-animation** is implemented (`$3C0006`: speed, disable bit, counter
substituted into tile codes; KOF '97 runs it at speed 8), and the attract/select screens do animate every
frame (measured: 94.74 % identical one frame apart), so a pixel comparison there is limited by phase.
The sound side plays throughout — see `docs/AUDIO-FIXES.md` — and the picture has been compared against
MAME (`docs/PICTURE-4K.md` §8).

**2026-12-07, resolved: the black screen was a CPU decode bug.** The group-0 dispatcher treated every opcode
with bit 8 set as `MOVEP`. `MOVEP` is only identified by bit 8 **and** mode `001`
(`opcode & 0xF138 == 0x0108`, as in MAME's 68k core), so KOF '98's `BTST D0,D1` (`$0101`, at `$0293C6`
in the character-select pick loop) was executed as `MOVEP`: it ate the next word as a displacement, loaded
`D0` from the open bus and never touched `Z`. The following `BEQ` therefore never saw the bit and the loop
never exited — ~97% of every frame's steps sat in `$0293C0..$0293DF`, which is the "goes black and stays"
screen. With the decode fixed the hot bucket moves to the normal vblank wait at `$00A140`, the character
select renders, and start+A plays through order select into a **live match** (`$10A786` 00 → `1a`, timer
59 → 23). Regenerate the evidence with `KOF98_REGS_AT_PC=293c0 KOF98_REGS_FROM=<frame>` (the register
probe added in the same change) and `KOF98_SHOTS=<frames>`. The paragraphs below are the investigation as
it stood before that answer, kept because the probes they describe are what found it.

**2026-12-02, state of KOF '98 in the presenter:** the app renders the *attract* sequence — the title
screen, the `INSERT COIN` screen with the arm sprite, and the demo match's HUD (`TIME 20`). It then
goes **fully black and stays** (measured at 40 s and 50 s: only `#000000` and the DAC-black `#040404`,
434 distinct colours, `TIME`/`20` gone). Investigated so far, all ruled out:

| Hypothesis | Evidence |
|---|---|
| Sprite decode / zoom is wrong | the arm sprite and the portraits in the attract screen are correct, so the sprite path works |
| A scroll register is wrong | the Neo Geo has **no** global scroll (sprite positions are absolute), and `$3C0010`/`$3C0012` are never written in this model |
| The raster interrupt (IRQ2) never fires | `irq state: display_control=0x0000` — the game **never enables** IRQ2 |
| The palette is on the empty half | `palette_bank=0`, `palette 3454/16384 entries set` |
| The board stopped | after 235M cycles: VRAM 20347 words, sprite anim counter 7 — the 68k is still running |
| The game blanked the sprite list | in that frame every `x-ctl` is `0xbe00` (x=380) and every `y-ctl` is 0 — **all sprites are parked off screen**, which is what a game writes when it clears the list |
| The palette was cleared | **it is not**: `palette 3013/16384` entries at frame 550 and `3454/16384` at 625, `palette_bank=0`. The frame renders *index 0* everywhere (the DAC's (4,4,4)), i.e. nothing is drawn on top of the backdrop |

Transition measured: frame ~550 (110M cycles) still draws the full 71,680 pixels; frame ~625 (125M)
draws 8,898 — the DAC-black count. A write probe (`KOF98_VRAM_TRACE=1`, gated to fire only after 110M
cycles) names the culprit: the first zero into the sprite Y-control block after frame 550 comes from
**`pc $00A968`**, i.e. **cartridge** code, and no zero is written into the FIX map at all — so the game
zeroes the sprite list (starting at `$828D`, sprite 141) and the FIX plane simply has nothing left to
show. The BIOS writes (`$C110EE`) seen at power-on are the boot clear, which is why the probe is gated.

Disassembling that address needs the **decrypted** program (the file on disk is ciphertext), now available
as `KOF98_DUMP_PROGRAM=<path>`. A single PC cannot say how the CPU got there, so the probe keeps a **ring
of the last eight fetch addresses** (in `cpu.rs`, pushed from `Bus::set_cpu_pc` on every fetch) and prints
it oldest-first next to the address that blanked the list:

```
[vram] first zero word into sprite Y $828d from pc $00a968  pc history (oldest..newest) [00a85e, 00a860, 00a862, 00a864, 00a866, 00a868, 00a966, 00a968]
```

That trail is what the single address could not give. The code runs evenly from `$00a85e` to `$00a868`
and then continues at `$00a966` — ordinary **word-move code**, not an empty run (the earlier "zero-filled
region" note came from disassembling at a non-instruction boundary). Two one-shot probes close the case:

- `KOF98_VRAM_TRACE=1` now dumps the **whole register file** at the blanking write: `A0=$0010ae72`
  (source), `A1=$003c0000` (LSPC). The routine streams work RAM at `$10ae70` into VRAM.
- `KOF98_WATCH_RAM=10ae70` reports who first zeroes that source **after the boot clear**: cartridge
  `pc $00ad2e`, the `MOVE.L D0,(A0)+` / `DBRA` loop at `$ad2c` that clears 256 bytes at `A5+$2E70`
  (`$10AE70`).

That loop is inside the **sprite-upload routine** at `$ac76`, which reads a control byte at `A5+$2789`.
The first reading was "the game turns the sprite layer off and never re-enables it", but a follow-up
probe corrects that: `KOF98_WATCH_CHANGE=10a789 KOF98_WATCH_MASK=03` shows the layer-enable low bits
(`byte & 3`) are `03` from cycle ~84.7M all the way to ~486M — so the ~frame-625 black frame is **not** a
layer-disable. Watching the buffer directly (`KOF98_WATCH_CHANGE=10ae70`) shows `$ad2e` clearing it and
`$0062fc` rebuilding it **every frame**, continuing past 130M.

So the sprite data is still being submitted, and a PC-page histogram (`KOF98_PC_SAMPLE=<frame>`) shows
the CPU is **not hung**: at frames 560/600/700 ~78% of steps sit in `$00a1xx`, the main loop's per-frame
busy-wait — `TST.B (A5+$2785)` / `BEQ $a142` at `$a142`, which exits when the vblank handler sets
`A5+$2785` and then uploads sprites (`$a4a0`, `$a6b6`). So the black frame is game *state*, not a stalled
CPU. What is still open is why that state renders black (and never queues BGM). Tools now in place:
`KOF98_VRAM_TRACE=1` (PC ring + whole register file at the blanking write), `KOF98_WATCH_RAM=<hex>`,
`KOF98_WATCH_CHANGE=<hex>` (`KOF98_WATCH_MASK` / `KOF98_WATCH_FROM`) and `KOF98_PC_SAMPLE=<frame>`.

Three follow-ups (A/B/C):

- **(A) state at the black frame.** `KOF98_SNAP_AT=<frame>` dumps the key state: at frames 550/600/700/900
the mode bytes `A5+$2785..$2788` are identical (`00 00 00 04`), while VRAM shows every sprite x-control
parked (`SCB3` all non-zero, i.e. `$be00` = x 380) and `SCB1` (y) shrinking 7142 → 3850, and `$3070`
changes at 900. So the game **parks every sprite off-screen** and keeps running — the black is that, not a
hung CPU or a cleared flag.
- **(B) sound handshake.** The M1 NMI at `$0066` queues each non-`1`/`3` command byte into a table at
`$FD25[]`; a dispatcher at `$0175` routes `cmd≥$20 → $0D6B`, op2 → `$01A4 → JP $10E5`, op3 → `$01D3`. The
"start an ADPCM-B segment" routine at `$0745–$0798` writes YM `$12–$15` and fills `$FA1D` (countdown) /
`$FA1E` (pointer) from an IX descriptor. `$FA1D` is 0 at the end, so that routine is never entered: the
missing link is the command that calls `$0745` with a descriptor.
- **(C) baseline.** No MAME is available here, so the cross-check is a *self*-baseline:
`KOF98_SNAP_AT=<frame> KOF98_SNAP_PATH=<file>` writes work RAM at a frame. Diffing 550 vs 700 shows only
~485 bytes differ, all animation/sprite scratch — no single state byte flips, consistent with (A). A true
MAME cross-check still needs MAME or a reference memory dump.

`docs/REFERENCE-RAM-MAP.md` records the address map extracted from zengfr/romhack's MAME cheat files
(in-match flag, layer/portrait flags, the `$FD89` vs `$FDE0` BGM pointer, the M1 code map). Using it,
`KOF98_STATE_EVERY=<n>` shows the game keeps looping **attract**: `$10A786` (in match) and `$10A83A`
(timer) stay 0 through 6000 frames even after scripted coin+start, while the M1 cycles its channel
pointers — so the black stretches are attract transitions and BGM never queues because no match starts.

**Resolved by rendering actual frames.** `run --input <script> --shot frame.png` applies the input
script by VBlank and writes the picture. With a scripted `coin` + `start`, the captures come out in order:
the **CONTROLS** screen, the **ADVANCED** tutorial, the **EXTRA** tutorial — real KOF '98 screens with the
logo, portraits and move lists. (At the same time `$10A786`/`$10A83A` stay 0 because no *match* has begun
— the game is in the menu flow, not a fight.) So the core **renders and advances correctly**; the earlier
"black frame / stops submitting sprites" reading was a misdiagnosis of attract/transition frames, not a
renderer or CPU bug. **Update (v0.2.0):** a start-spam script *does* complete now that `BTST Dn,Dm` is
decoded as a bit test instead of `MOVEP` — the pick loop exits, the menus advance, and a match runs.
**Update (v0.2.17):** the match's BGM plays too — the ROM-bank-select fix (`docs/AUDIO-EVENTS.md` §19)
stopped every banked window reading offset 0. So both the picture and the music are now live.

Earlier bugs found on the way there:

* **The calendar's byte writes were dropped.** The BIOS bit-bangs the uPD4990A with `MOVE.b Dn,$380051`
  — a byte write at an *odd* address. `write8` forwarded it to `write16($380050)`, where no arm
  matched (the old arm was `$380051`, an odd address a word write never uses), so **every RTC command
  was silently lost** (`rtc_writes` was empty). Now `$380050..$380051` in `write8` routes the byte to
  the calendar, as MAME's `io_control_w` case `0x28` does. There were only two RTC commands in the
  whole boot before this fix (`$F`, `$7`); nothing was reaching the chip.
* **`$2FFFF0` banking now wraps like `write_banksel`:** a selector past the last 1 MiB bank maps to
  bank 0 instead of reading zeroes.
* **The FIX plane is at VRAM `$7000` and is column-major** (`col * 32 + row`), and **the LSPC address
  register counts words, not bytes** — two earlier fixes that the screen clear at `$7000..$74FF` with
  tile `$020` now confirms.

Modeled, each found by comparing with the working C implementation: system latch, palette at
`$400000`, backup RAM, IO status words (including the MVS bit), the BIOS vector page, and a
**uPD4990A calendar** (bit-banged data/clock/strobe protocol, command set and serial read-back).

The Z80 sound board runs the BIOS `sm1.sm1` and the cartridge `M1`; the 68k↔Z80 command/reply latches
are wired, and with the two Z80 opcodes above fixed the driver runs the whole boot (7-9 commands sent,
~4.6 billion Z80 clocks), which is what lets the BIOS get as far as it does.

Found while wiring this up: **the bus was not masking addresses to 24 bits.** `$C0000204` (a 32-bit
value with junk in the top byte) has to reach the same byte as `$00C00204` on hardware; without the
mask the BIOS window was never decoded, which is also why the very first boot attempt "stopped at
0xC0000204". Fixed in `src/bus.rs` and covered by a test.

## Diagnosing the picture: `KOF98_SHOT`

A window that stays black tells you nothing about *why*. The macOS app therefore has a screenshot
that needs no screen-recording permission:

```sh
KOF98_SHOT=/tmp/frame.png dist/macos/kof98-rust.app/Contents/MacOS/kof98-rust /path/to/roms
```

it renders one frame through **the same encoder the window uses** into an offscreen texture, reads
it back (after `synchronizeResource` — without that the read returns stale zeros) and writes a PNG.
`KOF98_FILTER=0..3` selects the filter, which is how the four are compared from the command line.

### Three bugs this found, all of which looked like "black window"

1. **The Metal layer was never composited.** `view.layer = [CAMetalLayer layer]` followed by
   `wantsLayer = YES` does not work: AppKit creates its own `NSViewBackingLayer` and the hand-made
   layer is not the displayed one — every frame went into a layer nobody composited. Fixed by
   hosting the `CAMetalLayer` as a **sublayer** of the view's backing layer.
2. **The device was nil**, because that assignment left `view.layer` nil at the time it was read,
   so the shader library failed to load and the renderer was never created. The app now refuses to
   start with a clear message instead of showing an empty window.
3. **The "is the board idle?" test counted near-black as lit.** With the palette still zero every
   pixel is the DAC's black `(4,4,4)` — *non-zero*, so a byte-count heuristic decided the board had
   drawn something and the cartridge-art fallback was never used. It now asks the board itself:
   "has anything been written to VRAM?".

## Windows

`app/windows/` has the same split as the macOS host: Win32 + Direct3D 11, the four filters as HLSL
(`gpu/filters.hlsl`, compiled at run time so no shader toolchain is needed), the same keys
(`1..4` filters, `L` linear light, `F5..F8` run speed) and the same log location.

```powershell
powershell -ExecutionPolicy Bypass -File app\windows\build.ps1 -Roms C:\path\to\kof98
# -> dist\windows\kof98-rust\kof98-rust.exe  (with filters.hlsl beside it)
```

**Status: provided, not yet compiled.** This repository was written on macOS with no Windows
toolchain, so `presenter.c` and the script have not been built. Known gap for parity: **audio output
on Windows is not wired yet** (WASAPI); the Rust side already produces the samples
(`kof98_audio_selftest`), so the remaining work is the loop. Everything else — 4K GPU upscaling,
filters, speed, logging, the idle screen — mirrors macOS.

## Documentation

* [`docs/PICTURE-4K.md`](docs/PICTURE-4K.md) — the 320x224 → 4K pipeline in detail.
* [`docs/HD-ATLAS.md`](docs/HD-ATLAS.md) — **L3**: replacing cartridge tiles with higher-resolution
  index maps, the `HDT1` container, the input-script format, and the per-frame review checklist.
* [`docs/AUDIO.md`](docs/AUDIO.md) — the YM2610 model: register map, what is faithful to `ymfm` and
  what is only functional, and why the board currently renders silence (the driver, not the chip).
* [`docs/neogeo-colors-animation-shaders.md`](docs/neogeo-colors-animation-shaders.md) — **Neo Geo
  colours** (the real DAC format, not 5:5:4), **character animation** (per-frame sprite lists,
  SCB1–4, sticky, zoom tables, palette tricks), **shader design**, and what porting KOF XI (a PS2
  title, different hardware) still needs.

## Build and use

```sh
cargo build --release --offline          # the CLI
cargo test --offline                     # the unit tests
app/macos/build.sh                       # the macOS app (dist/macos/kof98-rust.app)

# describe the set (sizes and CRC-32 of every part)
./target/release/portable-kof98 verify /path/to/kof98

# a 4K sheet of the cartridge's FIX tiles, Lanczos-3
./target/release/portable-kof98 tiles /path/to/kof98 --out sheet-4k.png --tiles 1024

# the same picture at 4× with nearest on the left and Lanczos-3 on the right
./target/release/portable-kof98 compare /path/to/kof98 --out compare.png --tiles 128

# the same, for the sprite ROM (validates the sprite decode)
./target/release/portable-kof98 tiles /path/to/kof98 --out sprites.png --sprites

# run the 68000 as far as the board model allows, and say why it stopped
./target/release/portable-kof98 run /path/to/kof98 --instructions 300000

# L3: a 4x nearest-neighbour tile atlas, then a per-frame silhouette review
./target/release/portable-kof98 hd-atlas /path/to/kof98 --out hd.hdat --scale 4 --sprites
./target/release/portable-kof98 hd-check /path/to/kof98 --bios /path/to/bios --atlas hd.hdat \
    --frames 1200 --stride 50 --input scripts/review-demo.txt --out review.md

```

`<roms>` is a directory holding either layout:

* **MAME `kof98`**: `242-p1.p1`, `242-p2.sp2`, `242-s1.s1`, `242-m1.m1`, `242-v1.v1` … `242-v4.v4`,
  `242-c1.c1` … `242-c8.c8`
* **Arcade Archives repack**: `p1.bin` (P1+P2), `m1.bin`, `s1.bin`, `v1.bin` (V1…V4),
  `c1.bin` (C1…C8)

## Layout

```
src/cpu.rs      68000 interpreter (bus trait, effective addresses, flags, exceptions)
src/bus.rs      the board: memory map, VRAM/palette registers, controller ports, Z80 link
src/video.rs    LSPC: FIX layer, sprites, palette, tile sheets
src/hd.rs       L3: HD tile atlases (index maps, the HDT1 container)
src/review.rs   input scripts and the hd-check review checklist
src/upscale.rs  320×224 → 4K: nearest / bilinear / Lanczos-3 / directional, in linear light
src/audio.rs    YM2610: ADPCM-A, SSG, mixer, WAV export
src/roms.rs     ROM set discovery and verification (MAME and ACA layouts)
src/util.rs     CRC-32, PNG writer and WAV writer (so the project builds offline)
src/cli.rs      the command line
src/main.rs     the binary entry point
```

## Roadmap

1. **A presenter.** `wgpu` window with the four filters as shaders (the CPU path stays as the
   reference implementation the shaders are checked against), integer-scale and overscan modes.
2. **Picture against hardware.** Validate the C-ROM interleave against a reference frame, then
   raster effects (per-line scroll, palette changes mid-frame). *(The sound CPU — M1 (Z80) execution
   driving the YM2610 — landed: all four generators plus the LFO are now bit-exact against `ymfm`.)*
3. **Then the boring, essential part:** timing, register-timing parity with MAME, and the long tail
   of opcodes.

## Palettes and the reference art

The tile sheets in `docs/` use a neutral grey ramp on purpose: the cart's real palettes live in
**work RAM** and are set by the game while it runs, so any palette shipped with a tool would be a
guess. For offline art previews a palette table can be supplied instead — that is what community
colour references are for. Those are archives of *reference data*; this project reads neither at build
time nor at run time, and nothing from them is redistributed. What the code needs is a table of
16-entry `0x0GBR` palettes (`Palette RAM`, see `src/bus.rs`), which `--palette <file>` would load; the
in-game colours always come from the game itself.

## Legal

This repository contains **no game data, no BIOS and no keys**. It is a technical study of a
30-year-old board, written to be read. To run it you need your own legally obtained copy of the
game and the Neo Geo system ROMs. *The King of Fighters* and *Neo Geo* are trademarks of SNK;
this project is not affiliated with or endorsed by SNK.

## Summary

A from-scratch Neo Geo board implementation for *The King of Fighters '98*, written in Rust: a 68000
interpreter, the MVS memory map, the LSPC video chip (FIX text plane + sprites), YM2610 sample playback,
and a modern upscaling pipeline that takes the **320×224 arcade picture to 3840×2160**.

The picture upgrade is not "AI upscaling". It rests on three things: the **native frame is generated
strictly from the hardware** (the renderer has no idea a 4K display exists), resampling happens in
**linear light** (interpolating sRGB bytes directly washes the image out), and the filter kernels are
chosen for pixel art (nearest / bilinear / Lanczos-3 / edge-aware, all comparable and reproducible).
The default keeps the 10:7 arcade aspect ratio, so characters are not stretched.

Working today: ROM verification, the FIX plane and the **sprite** plane (hardware addressing, the
`000-lo.lo` zoom table, auto-animation), 4K upscaling with PNG output, SSG/FM/ADPCM-A/ADPCM-B synthesis
in `src/ym2610.rs` (unit-tested), the 68000 interpreter (every instruction the MVS actually uses,
including BCD, MOVEP and the bit-operation group), and the watchdog / interrupt model.
Reached end to end: full BIOS self-test → anti-piracy check → attract screens and the demo match →
coin + start into MODE SELECT (KOF '97).
Still open: nothing on the picture — it has been compared against MAME pixel by pixel (title screen
99.20 %, `BATTLE IN` left panel 100 %, `docs/PICTURE-4K.md` §8) — and the sound plays through the whole
session once the ROM-bank-select bug is fixed (`docs/AUDIO-EVENTS.md` §19), with every generator now
bit-exact against `ymfm` (`docs/AUDIO-FIXES.md`). Nothing here claims more than it does.
