# Changelog

Dates are the day the change landed in this tree. This project ships **no game data**, ever.

## [0.2.32] - 2026-12-08

Investigating "no character voice and no move effects in a match". Two answers, both measured.

### Findings
- **In a match, nothing is missing relative to MAME.** Comparing our 48 kHz WAV against MAME's for
  the same ROM data and the same input curve, over tenth-second RMS envelopes: the match window
  (34–46 s) has *more* energy here (2386 vs 1340) and **0 of 200** samples show "MAME loud, ours
  quiet"; the later window (46–66 s) favours MAME (3153 vs 2289) with still 0 such samples. All four
  generators play: ADPCM-A key-ons *rise* after the match (222 by frame 2012, 483 by 3600), a mixer
  probe shows total level `$3F` written, per-channel levels permitting, a non-zero 12-bit signal and
  pan 3, and ADPCM-A peaks at 27,724 with 2.27 M live samples.
- **The boot has 2.6 s of silence that MAME does not have.** From 4.3 s to 6.9 s (frames ~254–408) our
  output is *exactly zero* while MAME plays at RMS 1500–3900. That is the same ~150-frame boot lag
  measured earlier (MAME fills `$FD6C` at 250–300, we at 400–450), now shown to be audible.
- **ADPCM-B is silent by design.** Every key-on happens with `$11` (pan) = 0 because the driver writes
  `$C0` and then immediately `$00`; pan is read per sample, so the channel is muted. That matches ymfm
  and the earlier finding that action 4 (ADPCM-B) is dead code in KOF '98.

### Ruled out for the boot lag (all measured this round)
- the Z80 clock (exact: 300 × 67,590 cycles at frame 300),
- the timer (IRQs flow from frame 0; period is the driver's own),
- NMI delivery (keeping a raised NMI across a command-port read changes nothing: same 30 silent gaps;
  reverted),
- the BIOS↔cartridge sound-ROM handover (only 7 switches, all before frame 600, then stable).

### Added
- `KOF98_A_TRACE` (ADPCM-A key-on start/end/level/pan), `KOF98_B_TRACE` (ADPCM-B key-on parameters and
  every non-control register write), and an `[nmi]` line under `KOF98_SND_EVENTS` for NMI enable edges.

## [0.2.31] - 2026-12-08

Two opt-in key-on traces for the YM2610's ADPCM generators, a re-measurement of the ADPCM-A
"driver divergence" that `docs/AUDIO-RADAR.md` §3 had left open, and the test count the docs quote
to match the suite.

### Added
- **`KOF98_A_TRACE=1` / `KOF98_B_TRACE=1`** print every ADPCM-A / ADPCM-B key-on with the window it
  will play: channel, key-on number, `start`/`end` (as V-ROM byte offsets), the per-channel level and
  pan, and the chip tick. `[b]` also dumps each non-control ADPCM-B register write. Both are silent
  unless the variable is set, like the existing `KOF98_YM_TRACE`.

### Findings
- **The 270 ADPCM-A key-ons in the reference run are all well formed.** Dumping them shows
  `start < end` every time (1,536 … 34,560 bytes), a non-zero level, pan 1-3 (never the silent 0), no
  channel keyed twice in one tick, and a shortest re-trigger of 256 ticks. That is a percussion part,
  not the spurious retriggering `docs/AUDIO-RADAR.md` §3 attributed to a driver divergence; the "32
  key-ons vs MAME's 0" figure there predates this measurement and is now marked historical. The MAME
  side is still unmeasured on this machine (its register tap segfaults), so this claims "well formed",
  not "matches MAME". `docs/AUDIO-RADAR.md` §7.

### Docs
- The suite has been 105 tests for a while; `README.md`, `README_zh.md` and `docs/PUBLISHING.md`
  still quoted 91 (and the English README, 29). Corrected. The 91 in the 0.1.0 changelog entry is
  left alone — it records what 0.1.0 shipped.

## [0.2.30] - 2026-12-08

The app's audio was buzzing; two causes, one fixed, one is the chip.

### Fixed
- **The 55,555 Hz -> 48 kHz conversion now carries its state across calls.** The board renders audio in
  16-sample chunks while the 68k runs (so a register write lands mid-frame), and `render` restarted the
  interpolation at position 0 on every chunk: a discontinuity every 16 samples, ~3,000 a second, which is
  exactly the "buzzing" the app made. The CLI produced it too. The fractional position and the previous
  chip sample now live on the chip, so N chunked calls equal one big call. Large sample-to-sample jumps in
  a 3,000-frame run: 5,941 -> 4,333.

### Findings (what is left is the chip, not a defect)
- **ADPCM-A, not FM or SSG.** Splitting the mix by source over 3,000 frames, large jumps (`|Δ| > 6000`)
  are 0.5058 % of samples with only ADPCM-A playing, against 0.0005 % for FM. Measured at the chip rate as
  well (0.5036 %), so the resampler is not the cause.
- It is the ADPCM-A **12-bit accumulator wrapping** on hot percussion — `(signal + delta) & 0xFFF`, then
  sign-extended — which ymfm documents as real YM2610/MSM5205 behaviour, and this engine is bit-exact
  against ymfm. So the same harshness is on the real board; it is not something to "fix" without lying
  about the chip.
- Also checked and ruled out: ring-buffer overruns in the app (added a counter: zero over 60 s), and
  clipping (peak 21,268 of 32,767, 0 clipped samples).

### Added
- `KOF98_AUDIO_CHIP_RATE=1` writes the chip-rate stream (55,555 Hz, with the matching WAV header) instead
  of the 48 kHz resample, which is what separated "in the synthesis" from "added by the resampler". The
  app also counts and logs dropped audio slices now.

## [0.2.29] - 2026-12-08

A sprite wrap-around bug, found by widening the reference cross-check from one frame to five.

### Fixed
- **Sprites at `x > 0x1F0` wrap to the left edge.** MAME's `draw_sprites` has a separate wrap branch:
  for `x > 0x1f0` the first `0x200 - x` pixels are dropped and drawing continues from screen column 0.
  We clipped such a sprite away entirely, which cost 27 pixels on two of five frames.

### Added
- The dump now also carries the two pieces of render-time state that are not in VRAM or the palette —
  the sprite auto-animation counter and the animation-off flag — so a cross-renderer comparison can be
  exact when animation is running.
- `a_sprite_past_x_1f0_wraps_to_the_left_edge`, verified to fail (with "a sprite at x=0x1FA must wrap
  onto the left edge, not vanish") when the wrap is removed.

### Verified
- Five frames spanning title, select, `BATTLE IN` and match — 1200, 1800, 2100, 2400, 3000 — now render
  **71,680/71,680 = 100.00 %** identical between this crate and the independent C reference
  (`scripts/ref-video-render.c`). Before the fix, frames 2400 and 3000 were 99.96 %.

## [0.2.28] - 2026-12-08

Closing the three items that were still open. `docs/AUDIO-FIXES.md`, `docs/PICTURE-4K.md`.

### Settled (the sound residue is a boot-phase lag, and that is where it stops on purpose)
The last thing between this board and MAME on the sound side is *when* the Z80 driver does its work, and
it is now quantified rather than described: the channel-structure initialiser that fills `$FD6C`/`$FD6E`
(`0x1160`, reached at `0x11E0`) runs **at frames 250-300 in MAME and 400-450 here** — a ~150-frame boot
lag — which is exactly the shape of the sound-RAM comparison (82.57 % at frame 300, 96.88 % at 1200,
90.33 % during a match). Four explanations were eliminated by measurement: the Z80 clock (exact:
`300 × 67,590` cycles), the 68k side (both hit `$10A786 = $18` on frame 2012), the timer period (the
driver's own `$24/$25` give 73,656 clocks/tick ≈ 1.09 frames) and a swallowed NMI (fixing `nmi_taken`
moved neither the lag nor the match rate; reverted). Going further needs instruction-level Z80 tracing
on both sides, and MAME's Lua samples the PC only once per frame, so the quantified lag is the stopping
point by decision. `docs/AUDIO-FIXES.md` §“The residue: a boot-phase lag, measured”.

### Findings (register timing: a sound-RAM diff, and what it says)
Whole-game envelopes only say "the mixes differ". `scripts/mame-sndram-dump.lua` +
`scripts/sndram-compare.py` compare the *driver's own* 2 KiB of RAM at a matched game state instead:
`$10A786` becoming `$18` marks a match starting, and both sides are dumped 100 frames later.

With the same input curve **both emulators reach that marker on the same frame (2012)**, and the
sound RAM is **1849/2048 bytes identical (90.28 %)**. The differences are:
- one 26-byte run at `$ffc4-$ffdd` — the Z80 stack, i.e. call-frame residue from being a few
  instructions apart;
- 4-7 byte runs in the driver's variables (e.g. `$f9f6-$f9fc` `122ac151c151c1` vs all zeroes).

So the residue is *not* a different driver program (the same bytes are identical) but a small
phase/state difference in the sequencer's variables — which is what "register timing" has meant all
along, now measurable byte by byte.

A one-frame offset was ruled out: dumping our RAM at `marker+98 .. marker+102` moves the match rate
by 0.1 % (90.28 → 90.38 %), so the difference is stable, not a lag.

A timeline across the run puts the divergence in two distinct phases:

| frame | identical | character of the differences |
|---|---|---|
| 300 (boot) | 82.57 % | mostly **MAME has data, we have zeros** (`$fd1a`, `$fa22-$fa28`, `$fd6c-$fd77`, `$fac0-$fac4`) — tables our driver never fills |
| 600 | 94.97 % | |
| 1200 (attract) | **96.88 %** | mostly the Z80 **stack** (`$ffc4-$fff8`) plus 1-2 byte variables |
| 2100 (match) | 90.33 % | the busier command stream widens it again |

So the residue is concentrated where the driver *initialises* structures, and after that it is call-frame
residue from being a few instructions apart — not noise, and not a different program.

Following the zeroed addresses into the M1 (`scripts/disz80.py`, plus byte searches for the absolute
references) names the routines:

| address | written at | what it is |
|---|---|---|
| `$FD6C` / `$FD6E` | `0x11E0` (`LD HL,($2E0E)` then `LD ($FD6C),HL`) | inside a channel-structure initialiser that starts at `0x1160`: it zeroes five 13-byte structures at `$F800` and five 14-byte ones at `$F868`, then copies a table (`IY=$2421`, `B=$0B`, `DE=$000E`) and stores the pointer |
| `$FD1A` | `0x206F` (`DD 22 1A FD` = `LD ($FD1A),IX`) | set by the note/voice handler |

`Sound::visited` answers whether our Z80 reaches them — and the first answer was misleading. At frame
300 both are `false`, which looked like "we never run this code"; at frame 2000 both are `true`. So the
routines *are* reached, just later: **MAME populates `$FD6C` between frames 250 and 300, we do it
between 400 and 450** — a boot-phase lag of roughly 150 frames, not a missing code path.

The Z80 clock is not the cause. At frame 300 ours has run 20,278,259 cycles — exactly 300 × 67,590
(4 MHz / 59.18 Hz) — and MAME spends that window in its low main loop (`$013x-$015x`, `IFF1=1`). What
differs is *what the driver is doing*: sampling PC per frame, ours sits at `$1A26` with interrupts
**disabled**, then at `$FFFD`. That address holds `C3 FF FD` = `JP $FFFD`, a self-jump park loop, and
MAME's byte there is identical (`c3fdff`) — so this is the driver's own "wait" trap, not a corrupted
stack or a runaway PC. Our driver simply **parks there for longer** while MAME's is already back in its
main loop, so the lag is in interrupt/command delivery to the sound CPU, not in its clock rate.

The timer is not obviously wrong either: by frame 300 we have taken `irq_taken=1300` and
`nmi_taken=0`, and the driver itself sets timer A to `$24=$00`, `$25=$51`, i.e.
`(1024 - 1) * 72 = 73,656` Z80 clocks per tick — about 1.09 frames, which is the driver's own chosen
rate (the higher early count comes from the power-on 4096 period before `$25` is written). Nothing in
the clock, the timer period, or the NMI count is out of line, so the next instrument needed is a
per-instruction comparison of the driver's boot path against MAME's PC samples — that is a bigger probe
than anything here.

One hypothesis was tested and **rejected by measurement**: the driver is parked in a DI'd `JP $FFFD`,
which only an NMI can leave, and by frame 300 the 68k had sent two commands with `nmi_enabled=true`
yet `nmi_taken=0` — so a swallow was plausible. Making the command-port read clear only the command
latch (and not a Z80 NMI already raised) does fix `nmi_taken` (0 → 7 within 450 frames instead of by
frame 2400), but it does **not** move the boot lag, and the sound-RAM match is neutral to slightly
worse (frame 2100: 90.33 % → 90.28 %). So that read is not losing anything the driver needs, and the
change was reverted rather than shipped.

Also established: MAME's Lua can only sample the Z80 **once per frame** (`emulator_info::periodic_check`
runs from `video_frame_update`), so a true per-instruction comparison against MAME is not possible —
per-frame PC alignment is the finest granularity available.

That reframes the whole residue: at frame 300 our driver is simply ~150 frames behind, so ~17 % of the
sound RAM differs; by frame 1200 the two have caught up to 96.88 %, and once the match starts the
denser command stream widens it again. Neither address has a direct `CALL`/`JP` to its routine, so entry
is by fall-through or through the run-time dispatch table (`$FD25`), which is where the one-byte shift
lives — so the two findings still plausibly share a cause, but it is a *lead/lag*, not a dead branch.
New probes `0x11E0` and `0x206F` are in the audio report to keep this measurable.

The most telling run is `$f9f6-$f9fc`: MAME holds `12 2a c1 51 c1 51 c1`, we hold all zeroes.
`KOF98_SND_EVENTS=1` (now widened to `$F9FC`) shows we *do* write those bytes — always `0x00`, from
`pc=$00e5` and `pc=$00c2`, i.e. the M1's own init/clear loop. So both sides zero the region and
MAME's driver later fills it from a routine we never reach: a missing code path rather than a
different value, which is a precise lead for the next pass.

Four landmarks in the same dump, for whoever picks this up (MAME first, then ours):

| address | MAME | ours |
|---|---|---|
| `$FD25` NMI command table | `07 09 09 20 28 09 09 20 23 16 33 71 … 0a 2c 09 09 53 16 3a 16 3c 06 …` | `… 09 09 16 3a 16 3c 06 09 09 16 34` — the same sequence, **shifted one byte** in that stretch (MAME has a leading `53`, ours ends `34`) |
| `$FD89` BGM pointers | `71 00 67 00 … 5a 00 24 00` | `8c 00 24 00 … 5a 00 08 00` |
| `$FD0A` song flags | `00 01 ec ff 00 ff ff 00` | `00 01 ec ff 00 00 00 00` (missing `ff ff`) |
| `$FD17` note register | `0a` | `02` |

The one-byte shift in the command table is the sharpest of the four: it is what a table filled by a
different write order or length looks like, not a different program.

### Findings (picture: the state-injection attempt, and where it stops)
A stronger in-play test than content alignment is to give *both renderers the same inputs*:
`KOF98_DUMP_VRAM=<path>` writes the board's 65536 VRAM words plus the 4096 visible palette words, and
`scripts/mame-inject-vram.lua` writes them into MAME through the same ports the game uses
(`$3C0000`/`$3C0002` for VRAM, `$400000+2i` for palette, bank selected by the address-decoded system
latch at `$3A000E`/`$3A001E`), then snapshots the frame rendered from them.

The harness works — the injection reaches MAME's renderer — but the picture comes out **blank white**,
and injecting *only* the palette reproduces that, so the palette path is what is wrong (VRAM injection
alone is untested until that is fixed). It is not MAME's own frame: without injection the same frame
has 66,976 lit pixels and only 290 near-white ones.

The dump itself is proven good: `examples/render_state.rs` reads the file back and renders it with this
crate's own `Lspc`, giving **71,680/71,680 pixels identical (100.00 %)** to the frame the dump came from.
So VRAM + palette capture the picture faithfully and the white is entirely on MAME's side — the
injection, not the data.

Two more facts pinned down on MAME's side:
- **The palette write path works**: writing `$7fff` then `$001f` to `$400000+2*15` / `$400000+2*16` and
  reading them back gives `7fff` and `001f` exactly. (`pal:pen_color()` does not exist on the device
  object, so the encoded colour cannot be read back that way.)
- **Leaving the bank latch on 1 was not the cause**: forcing bank 0, writing only the 4096 visible words
  and leaving the latch there still renders 67,895 lit pixels, all near-white.

So the remaining mismatch is in how MAME's renderer consumes the injected state, not in the data or
the write path.

That "not the write path" is now measured on both halves: writing 1000 VRAM words through
`$3C0000`/`$3C0002` and reading them back gives **0 mismatches**, and `$7000` reads back as `03de`, the
value that was dumped. Restoring the LSPC pointers (`$3C0000`/`$3C0004`) after injection, which the
game needs for its own writes, does not change the result. So: dump faithful (100 % round-trip), palette
writes land, VRAM writes land, pointers restored — and the frame still renders 67,895 near-white pixels.

**Cross-checked against the independent C reference renderer — 100.00 % identical.** The second angle
worked: `scripts/ref-video-render.c` feeds a `KOF98_DUMP_VRAM` dump to the C reference the project
already trusts for sprite decoding (`repo_backup/.../neogeorecomp/src/video.c`), and with two
preparations the two renderers produce **71,680/71,680 identical pixels** from the same VRAM and
palette:

- `scripts/ref-video-dac.py` substitutes MAME's DAC tables for the reference's old
  `((code << 1) | !dark) * 255 / 63` expansion (the +4..+8 this crate fixed);
- the harness calls `video_set_fix_bios(0)` — the reference defaults to the **BIOS font**, which made a
  dump render as 9 distinct colours of BIOS glyphs and looked exactly like a renderer failure.

This is the strongest picture evidence in the project: two independently written renderers agreeing on
every pixel of a sprite- and text-heavy screen, with no dependence on either emulator's CPU scheduling.

The remaining suspect for the MAME route is the *interval* between injection and snapshot: MAME renders during the next
frame, after the game's own CPU writes, and this script cannot hold the CPU (no `machine:pause()` in the
Lua API, and `screen:update_partial` is not exposed), so the injected state is not what gets drawn. A
method that renders immediately after injection — or writes VRAM in the last scanline before the render
— is what this needs next. Fast iteration is available:
`examples/render_state` verifies a dump locally in a second, and `/tmp/pal2.lua`'s pattern verifies a
palette write in a few seconds. Two candidates, neither confirmed: MAME's
`paletteram_w` applies its own bank offset and pen encoding, and the injected words are overwritten by
the running CPU during the frame that is rendered. Next step is to inject with the CPU held (or write the palette last,
just before the render), and to check one palette word against MAME's `pen_color`.

That table is **computed at run time**, not copied: neither the sequence at `$FD25` nor the
`53 16 3a 16 3c 06` fragment it is missing appears anywhere in `242-m1.m1` or `sm1.sm1`. So the next
step for this residue is a Z80-level trace of the M1's table-building loop, not a ROM diff.

### Findings (picture: what a frame-matched in-play comparison would need)
Frame alignment was re-tested and ruled out as a route: over the no-input attract demo there is **no
constant offset that aligns the two emulators** (the best mean thumbnail distance sits at the edge of a
+-400 frame search and is 3x worse than a true match). Reading MAME's VRAM from Lua is not possible
either — `device.state` returns nil for `:spritegen`, `:palette` and `:ymsnd` because they do not
implement `device_state_interface`, and the `machine:buffer_save()` savestate is a compressed opaque
blob. An exact in-play comparison therefore needs a *shared forced state*, and what already works is
content alignment on screens that hold still: KOF '97's select screen at 100.00 %, KOF '98's title at
99.20 % (both in `docs/PICTURE-4K.md` §8).

### Fixed (ADPCM-B's `$18` data register)
- **The `$18` dummy-read cycle is implemented** (ymfm `adpcm_b_channel::read_ram`): a write to the
  data register while the channel is *not* executing consumes two nibbles, refills from the sample
  ROM, and tracks the `DRAIN`/`EOS` flags for the tail of a segment — including the repeat branch that
  re-latches the start address. `request_data` now also mirrors the byte into `cpudata` (`$08`), which
  is what that path pads its buffer with.
- The write path needs the sample ROM for this, so it is threaded there: `Sound` holds the ADPCM ROM
  (`set_sound_roms` takes it), `Ym2610::write_with_rom(port, value, rom)` is the entry point, and the
  plain `write(port, value)` delegates with an empty slice so unit tests are unaffected.
- Verified against ymfm: two new harness cases (`adpcm-b-dollar-18-dummy-read`,
  `adpcm-b-dollar-18-repeat`) match **sample for sample, max abs diff 0** — 18,000 and 30,000 samples.

## [0.2.27] - 2026-12-08

The extracted `kof98.zip` set no longer halts, and the cause was one line of address decoding.

### Fixed
- **The KOF '98 protection latch answers only `$00100-$00103`.** MAME installs it on four bytes
  (`space.install_read_handler(0x00100, 0x00103, protection_r)`); we consulted it across the whole
  cartridge range. `protection_read` only distinguishes `$100` from "anything else", so once the game
  put the latch in state 1 or 2 the board returned `$4e45`/`$4f2d` for **every** ROM read instead of
  code, which sent the PC into the weeds and stopped the run with
  `illegal instruction 0x4f2d at 0x000f6276`.

  Now the extracted set runs 6,000 frames clean, reaches a live match (`timer`, `energy`) and keys all
  four sound generators. `protection latch: enabled=true writes=4 state=2` confirms the game really does
  use the latch. The Arcade Archives repack path is unchanged (byte-identical frame, same audio).

### Added
- `KOF98_DUMP_PROGRAM=<path>` on `verify` writes the processed program image, and the audio report
  prints `protection latch: enabled/writes/state | p1_size bank`. Together with the PC history and the
  word at the fault, these are what located the bug; the audio path also now dumps the last PCs and
  "board returns" on an illegal instruction.

### Findings (four hypotheses eliminated first, by measurement)
The address mask (identical `0x7ffffff` for 64 MiB and 40 MiB), out-of-range tile codes (KOF '97 asks
for none, KOF '98 asks for 22 past its end and renders), decryption / `p1_size` / P2 banking (the
processed program images from both sets are byte-identical), and "the latch is never written" (that
check ran on the crashing run, which aborted before printing its state - the state was in fact 2).

## [0.2.26] - 2026-12-08

KOF '97's picture is fixed — and so is a bug that was costing **KOF '98** on MAME-layout ROM sets.

### Fixed
- **The sprite region is assembled the way MAME builds it.** MAME declares every C-ROM with
  `ROM_LOAD16_BYTE` — `c1` into the *even* bytes of the pair's block, `c2` into the odd ones, the next
  pair at `+0x1000000`. `roms.rs` was plain-concatenating the parts, so the sprite decoder (which
  matches MAME's `optimize_helper` byte for byte: planes at `+0x43/+0x41/+0x42/+0x40` left and
  `+0x03/+0x01/+0x02/+0x00` right) was reading the wrong bytes.

  Measured against MAME 0.289, KOF '98 frame 1800: **14.78 % → 66.48 %** of pixels identical — 66.48 %
  being what the Arcade Archives repack path already scored. KOF '97's sprite layer was *entirely*
  garbage before and now draws its stage. The repack ships one already-merged `c1.bin` (`load_aca`),
  which is why the bug hid: every earlier picture comparison used that path, so the MAME-layout
  assembly was never pixel-verified.

### Added
- `src/bin/kof97.rs` — the KOF '97 binary. `main.rs`'s comment had promised "the KOF '97 counterpart
  shares all of it" while no such binary existed (`Game::Kof97` was library-only), even though the
  README quoted KOF '97 measurements.
- `sprite_parts_are_byte_interleaved_in_pairs` — pins the byte order *and* the per-pair offset;
  verified it fails if the interleave is replaced by a concatenation.
- `KOF98_SPRITE_DUMP=1` now also reports min/max sprite tile code against the sprite ROM's capacity.

### Findings (hypotheses killed on the way)
- The missing sprite address mask was **not** the cause: `get_region_mask()` gives `0x7ffffff` for
  both 64 MiB (KOF '98) and 40 MiB (KOF '97), so it cannot explain a difference between them.
- Out-of-range tile codes are **not** the cause: KOF '97 asks for nothing past its ROM (max code
  `0x38834` of 327 680 tiles), while KOF '98 — which rendered correctly — asks for 22 codes past its
  own end.
- Not a regression from 0.2.25: v0.2.24 shows the same garbage.

## [0.2.25] - 2026-12-08

The picture is now compared against MAME pixel by pixel, and two real rendering bugs fell out of it.
On a static title frame the two are **99.20 % byte-identical** (they were 0.47 %).

### Fixed
- **The whole picture was 16 raster lines low.** MAME's visible area is raster lines 16..239 of a
  264-line field (`neogeo_spr.h`: `NEOGEO_VBEND` = `$10`, `NEOGEO_VBSTART` = `$F0`), and the cartridge
  positions everything relative to that window. We rendered from raster 0, so every layer came out 16
  lines low — the pixel comparison found it immediately (best alignment was `dx=0 dy=16`, mean |dRGB|
  16.5 against 144 at zero). Both layers now sample raster `line + VBEND`; the FIX layer and the sprite
  layer each needed it, which is why the earlier "the art is fine, the text is missing" reading was
  wrong: nothing was missing, it was 16 lines down and clipped.
- **The palette expansion was not the DAC.** We used `(2*code + 1) * 255 / 63`, which is 4-8 levels too
  bright on **every** channel (a zero code came out `(4,4,4)` instead of black, and the steps were
  regular instead of irregular). It is now MAME's resistor-ladder model — `neogeo_v.cpp`
  `create_rgb_lookups` + `emu/video/resnet.cpp` `compute_resistor_weights` over {3900, 2200, 1000, 470,
  220} ohms, giving `0, 8, 14, 22, 30, 38, 44, 52, 65, …` for the lit ladder and a separate dark one.
  Ported as two 32-entry tables (`DAC_NORMAL`, `DAC_DARK`).
- `draw_sprite_line`/`draw_fix_line` used one `line` argument for both the raster lookup *and* the
  output row; they now take both, because those stopped being the same number.
- Two unit tests asserted the old (invented) palette behaviour — "without dark, the DAC's lowest step
  is visible" — which is what let the offset exist; they now assert the reference values.

### Added
- `scripts/mame-frame-dump.lua` — dumps MAME's screen at chosen frames (`screen:snapshot`) with the
  same input curve as the audio comparison.
- `scripts/frame-compare.py` — pixel comparison of two PNGs, dependency-free (PNG decode via `zlib`),
  reporting identical-pixel fraction, mean |dRGB|, an optional diff mask, and a shift search that
  distinguishes "different picture" from "same picture, offset".
- `KOF98_LAYERS=sprites|fix` — draw one layer only, the video twin of `KOF98_AUDIO_SOLO`; without it
  "which layer is misplaced" cannot be answered from a composite frame.
- `KOF98_FIX_DUMP=1` — print the FIX tile map (one line per non-empty row) plus which S-ROM the layer
  reads, so "the text is missing" splits into "the game never wrote the cell" vs "we read the wrong
  glyph ROM". The cartridge's text decodes as tile `$300 + ASCII`, a handy cross-check.
- `scripts/frame-align.py` — match frames across two dumps by *content* (a small averaged thumbnail per
  frame, every cross pair scored), optionally followed by the pixel comparison. Frame number is the
  wrong key and so is a constant offset. It skips near-blank frames (`--min-lit`, default 0.05): a
  fade-to-black is a perfect thumbnail match, and the first version of this script "found" a 95 % /
  mean-|dRGB| 8.0 pair that was two black transition frames — a great-looking result that meant nothing.
- `scripts/mame-timer-rate.lua` — log the round timer (`$10A83A`) on every change, for a game-time rate
  check that does not depend on frame alignment.

### Findings
- Frame 1200 of the title screen: 71,105/71,680 pixels byte-identical (99.20 %). The 575 that differ are
  exactly **rows 152-159, columns 96-207** — one FIX text band, `PRESS 1P START`, which MAME draws and
  we do not. That is content, not geometry: rows and columns otherwise line up perfectly.
- **The `PRESS 1P START` line: traced, and it is a harness bug, not the emulator.** The band is FIX row
  21. In our run row 21 holds `320 320 320 320 349 34e 353 345 352 354 …` at frames 900-1100 — tile =
  `$300 + ASCII`, i.e. `"    INSERT …"` — and from frame ~1150 it is blank. Our coin@1150 / start@1200
  took effect and the cartridge moved on. **MAME never received the start press at all**: the
  frame-dump script looked for `1 Player Start` in `:edge:joy:JOY1`, but START lives on its own port,
  `:edge:joy:START`, and `table.insert(t, nil)` is a silent no-op — so a whole MAME run went by with no
  start. Fixed, plus `assert`s on every field so a wrong name fails loudly instead of silently. (The
  audio script already used the right port, so the envelope numbers are not affected.)
- **The ©/SNK rows decode cleanly as `$300 + ASCII`**, a useful cross-check that the FIX layer and its
  glyph ROM are right.

### Findings (aligned on game state, not frame number)
Frame *N* is not the same moment in the two emulators, so the comparison is now aligned on `$10A786`,
the in-match marker. Both runs walk the identical sequence `00 -> 18 -> 1a`; ours is ~60 frames earlier
(`18` at 2040 vs 2100), which is why same-numbered frames diverge.

On the **“BATTLE IN …”** screen (ours f1800 vs MAME f1800), region by region:

| region | identical |
|---|---|
| left team panel (x 0-96) | **21,504 / 21,504 = 100.00 %** |
| middle (text + stage inset) | 18,498 / 28,672 = 64.52 % |
| right team panel (x 224-320) | 7,649 / 21,504 = 35.57 % |
| whole frame | 47,651 / 71,680 = 66.48 % |

The left panel is **byte-for-byte identical** — every pixel of three character portraits, their frames
and the surrounding art. The differences are entirely *content*: the two runs were given different
opponents and stages (MAME `KOREA`, ours `MID.EAST`), so the right-hand team portraits and the stage
inset differ. The renderer reproduces whatever the game asks for, exactly.

### Known gaps
- The opponent/stage choice is not reproducible between the two emulators (RNG seeded by timing), so an
  in-match pixel comparison needs the game's selection controlled, not just the frame number.

### Findings (game-time rate: identical)
The ~60-frame offset is boot time, not speed. `scripts/mame-timer-rate.lua` logs the round timer
(`$10A83A`) on every change, and both emulators decrement it **once per 50 frames**:
MAME `2634 2684 2734 2784 …`, ours `2234 2284 2334 2384 …`. So the game runs at the same rate in both;
only the number of frames spent booting differs. Together with the state sequence (`00 -> 18 -> 1a`) that
makes the offset a constant to align on, not drift.

### Findings (no-input attract demo: the phases drift, so a constant offset is not enough)
`KOF98_NOINPUT=1` makes the MAME dump inject nothing, so both machines play the cartridge's own attract
demo — no RNG-dependent opponent/stage choice. On the character-select screen the two agree on everything
except *where in the phase they are*: MAME f4300 shows `TIME 18` with the `ADVANCED` box, ours f3900 shows
`TIME 30` without it — i.e. one element (a sprite group, since our FIX row there is the fill tile
`f20`) is simply a later phase of the screen, not a missing draw. Confirmed that the frame indices drift
**non-linearly**: shifting ours by the measured ~60-frame boot offset (ours f4240 vs MAME f4300) matches
only 5.64 %, and by frame 4500 the runs are on different screens entirely (ours is in the demo fight,
MAME still selecting).

So an in-play pixel comparison needs a *shared, forced* game state (a poke both emulators can apply),
not a frame offset. The renderer itself is already pinned down: 99.20 % on the title screen and 100 % on
the `BATTLE IN` left panel, with every remaining difference traced to content.

### Findings (best phase-matched pair, and what the residual actually is)
`frame-align.py` over the no-input dumps picks MAME f3540 ↔ ours f3900 — both `TIME 30` of the
character-select screen — at **89.91 % identical**. Sweeping all 17 consecutive MAME frames around it
(`KOF98_FRAMES=3536,…`) finds MAME f3537 at **94.7 %**, which is the real best pair; the neighbouring
our-frames score 4-26 %, so f3900 is the right instant.
What the remaining ~5 % is — measured, not assumed:
- **Local-offset histogram.** Scoring every 8×8 cell's best (dx, dy) over that pair: 926/1120 cells are
  exactly (0,0), 113 prefer dy=+1 and 55 prefer dy=-1. Offsets scattered in *both* directions mean the
  tiles are different, not misplaced — a placement bug would be uniform.
- the `ADVANCED` box is **sliding in from the left** at that moment: MAME shows `ANCED` at the edge, we
  show nothing yet (confirmed on an 8-row crop);
- the portraits animate on the sprite auto-animation counter (the tile code's low bits follow it), and
the two runs have different frame histories, so the counters are at different values — which would put
different tiles in every column at a high per-pixel delta while the picture looks the same. (The
timer itself matches MAME: `auto_animation_timer_callback` does *not* check the disabled flag, and
neither do we — checked in the source, not from memory. Freezing the counter to test this directly was
tried via `KOF98_POKE=3C0007:08` and did not work: the game rewrites `$3C0006` during the frame.)

That puts the practical ceiling for frame-based comparison near **95 %** on an animated screen, with 83 %
of cells already pixel-exact; 99-100 % is reachable only on static content. Anything tighter needs both
emulators frozen in a shared forced state.

## [0.2.24] - 2026-12-08

The LFO (PM/AM) is implemented, which was the last unmodelled chip feature. `docs/AUDIO-FIXES.md`.

### Added
- **LFO** (`ymfm_opn.cpp` `clock_noise_and_lfo` + `lfo_am_offset` + `ymfm_fm.ipp`
  `opn_lfo_pm_phase_adjustment`): the 7-bit AM value at bit 8 of `m_lfo_counter` (inverted on the first
  half of the period), the signed 5-bit PM value at bit 10 (reflected by bit 13, negated by bit 14), the
  `{109,78,72,68,63,45,9,6}` rate dividers with ymfm's `0x101 - subcount` off-by-one, and the
  `(1 << (am_sens ^ 3)) - 1` AM shift. PM-enable makes `compute_phase_step` dynamic, so those channels
  recompute the step every sample from the raw PM value (a two-entry 4-bit shift table). AM is applied
  per operator, only when `$60` bit 7 is set.
- One subtlety worth its own note: with the LFO *disabled*, ymfm holds `m_lfo_am` at **`0x3f`**, not 0, so
  an operator with AM enabled still gets that attenuation added. Mega Drive music depends on it; the
  `lfo-off-am-enabled` case below is what pins it down.

### Verified
- Nimble new cases in `scripts/ymfm-bit-exact.py`, all **100 % identical, max abs diff 0**: `lfo-pm3`,
  `lfo-am3`, `lfo-pm5-am2`, `lfo-off-am-enabled` (peak 1,044 both sides — the `0x3f` case), and
  `lfo-fastest-pm7-am3`; plus `lfo-multi-and-rate-changes` (three channels with different PM/AM depths,
  mixed per-operator AM enables, an extreme F-number, and mid-run LFO rate change / disable / re-enable),
  36,000/36,000.

### Findings
- **The LFO was not the envelope-correlation gap.** On the 6,000-frame MAME curve it barely moves the
  game: FM live samples 5,131,763 → 5,131,754, peak 22,390 → 21,919, and r 0.357 → 0.342. KOF '98 uses
  low PM/AM sensitivities and few AM-enabled operators, so the residue against MAME is register *timing*
  (which sound is asked for, and when), not chip features.

### Known gaps
- Register *timing* relative to MAME, and ADPCM-B's `$18` dummy-read cycle (never written by KOF '98).

## [0.2.23] - 2026-12-08

ADPCM-A and ADPCM-B are now **bit-exact against ymfm** as well, and the FM frequency registers model
the OPN's write-pair latch. That closes every sound generator on the chip. `docs/AUDIO-FIXES.md`.

### Fixed
- **ADPCM-A is clocked and held exactly as ymfm does.** `adpcm_a.clock()` runs when
  `env_counter & 3 == 0` — every third sample, because of the envelope's skip — and the 12-bit
  accumulator is *held* between clocks and output on every sample. The old code decoded one sample per
  fourth FM sample and consumed the accumulator per call.
- **ADPCM-B is a resampling decoder, which is a different algorithm.** It now ports
  `adpcm_b_channel`: `position` accumulates the 16-bit `delta-n` (`$19/$1A`), a nibble is consumed when
  it overflows, and the output is a **linear interpolation** between the previous and current 16-bit
  accumulator (`(prev*(0x10000-pos) + cur*pos) >> 16`), then `* level >> 9`. It also carries the real
  `m_buffer`/`m_nibbles` prefetch, the `STEP_MIN/STEP_MAX` step scaling, the "final three samples are
  not played" end handling, looping, and the status/EOS bits the driver polls. The old code played one
  nibble per FM sample — the wrong pitch, no interpolation, and no `delta-n` at all.
- **The `$A0-$AF` frequency registers are written as latched pairs** (ymfm `opn_registers_base::write`):
  an upper-half write (`$A4-$A6`) only latches, and the value reaches the register when the matching
  lower-half byte (`$A0-$A2`) is written. This is how the real OPN behaves, and it is *order-dependent*:
  a driver that writes `$A0` after `$A4` really does keep the previous block. We had stored the two
  bytes independently, so we always used whatever was written last.

### Added
- `Ym2610::render_fm_samples(rom, samples)` — render exactly `samples` chip-rate samples. `render_at`
  is now a thin wrapper that converts 48 kHz frames, and the reference harness uses the exact entry
  point so consecutive `g` segments line up with ymfm's `generate(n)` call-for-call. (The old harness
  re-quantised each segment and drifted by two samples per call.)
- Regression tests: `fm_frequency_registers_latch_as_pairs`, and the ADPCM-B tests now program
  `delta-n` (with it at 0 the reference decoder emits nothing, exactly like the chip).

### Verified
- `scripts/ymfm-bit-exact.py` (new) builds the ymfm reference and this crate's example, generates the
  sequences below, and compares the raw streams — `./scripts/ymfm-bit-exact.py --rom .roms-local/v1.bin`
  prints `all generators bit-exact against ymfm`. Sample-for-sample, **100 % identical, max abs diff 0**:
  - ADPCM-A: one channel; six channels with different start/end/pan/level; mid-run key-off and re-key-on;
    a short segment that ends early — 26,000 samples.
  - ADPCM-B: `delta-n` of `$FFFF` (one nibble/sample), `$0800`, `$4000`, `$2000`; looping (`repeat`);
    pan-left only; `level = 0`; key-off via `$10 = $01`; and a restart onto a new start address — 80,000
    samples.
  - **All four generators at once** (FM ch0/ch1/ch4 + ADPCM-A ch0/ch2 + ADPCM-B, with mid-run register
    changes and key-offs): FM+ADPCM-A+ADPCM-B reproduce ymfm `data[0]/data[1]` **24,000/24,000**; adding
    ymfm's SSG channel (`data[2]`) to our no-SSG mix reproduces our full mix with **0 mismatches** over
    the same 24,000 samples. (ymfm keeps the SSG in its own output slot; a driver sums it in, as we do.)
- A 2,400-frame coin+start+A run of the real cartridge still plays (FM peak 16,225, ADPCM-A 24,500,
  ADPCM-B 9,084); ADPCM-B's live-sample count rises from ~0.5 M to ~1.9 M, which is the correct
  resampling rate rather than one nibble per sample.

### Findings (a fresh MAME 0.289 envelope comparison)
- Same input curve as `scripts/mame-audio-compare.lua` (coin@1150, start@1200, A every 30, right every
  180; 6,000 frames ≈ 101 s). Envelope correlation is now **r = 0.357 at zero lag** — the earlier
  0.43/0.46 predates the SSG and ADPCM ports and is not comparable (the old ADPCM-B decoded one nibble
  per FM sample, i.e. at the wrong rate).
- It is not a gain error: both sides peak at the same place (23,778 vs 22,390 of 32,767) and neither
  clips. MAME is *denser* (RMS 3,157 vs 2,472) and grows over the run (per-3 s RMS 2,700 → 5,200 at
  78 s) while ours stays flat at ≈2,300–2,600. Solo runs show all four generators active throughout, so
  the residue is which sounds the driver asks for and when — plus LFO (unimplemented) — not the synth.

### Known gaps
- LFO (PM/AM) is still not modelled, and the two emulators' register *timing* differs slightly, so the
  full-game envelope is not identical to MAME even though every generator now matches ymfm sample for
  sample.
- ADPCM-B's `$18` dummy-read cycle (ymfm `read_ram()` on a data-register write) is not modelled. KOF '98
  never writes `$18`, so it is not exercised by the game or by the checks above.

## [0.2.22] - 2026-12-07

SSG is now **bit-exact against ymfm** too. `docs/AUDIO-FIXES.md`.

### Changed
- The SSG is a faithful port of `ymfm_ssg.cpp` + `ssg_resampler::resample_2_9`: the three tone counters,
  the 17-bit noise LFSR (`noise_state ^= (bit0 ^ bit3) << 17; >>= 1`), the envelope generator with its
  shapes, the 32-entry `s_amplitudes` table, and the exact 2:9 resampler state machine (9 SSG clocks per
  2 output samples, divisor 9, `MixTo1` → `(s0+s1+s2)*2/27`). The old approximation ran the SSG at the
  FM sample rate with a linear `volume*512-4096` square.

### Verified
- `scripts/ymfm_ref.cpp` now also dumps ymfm `output.data[2]` (SSG); `examples/ym_seq.rs` with
  `KOF98_SSG_ONLY=1` emits our `ssg_trace`. Two sequences (tone+noise+envelope; pure-noise + alternate
  envelope) match **sample-for-sample, 100 % identical, max abs diff 0**.

### Known gaps
- LFO (PM/AM) unmodelled; ADPCM gain / register timing not bit-exact. Full-game WAV vs MAME r ≈ 0.46 is
  those, not the FM/SSG synth.

## [0.2.21] - 2026-12-07

The FM operator core is now **bit-exact against ymfm**, and a real pitch bug is fixed. `docs/AUDIO-FIXES.md`.

### Fixed
- **FM pitch: `block_freq` decode.** ymfm packs `block_freq = (($A4 & 0x3f) << 8) | $A0`, so `fnum` is
  11 bits (`$A4` bits 0-2) and `block` is `$A4` bits 3-5 — not the datasheet's bits 2-4 / 0-1. We had
  read the datasheet layout, putting every note 1-2 octaves high; the reference harness caught it
  (ymfm `block_freq = 0x1269` where we computed `0x2269`).

### Changed
- The FM core is a faithful port of ymfm: 256-entry 4.8 log-sine waveform (`S_SIN_TABLE`), log-domain
  `compute_volume`, integer `compute_phase_step`, exact `cache_operator`/`clock_envelope`/
  `envelope_attenuation`, the `s_algorithm_ops` routing table with operator-1 feedback, and
  `fm_channel_out(.., rshift=1, clipmax=32767)`. `sin_at` and the (OPM-only) `s_phase_step` are gone.

### Verified
- `scripts/ymfm_ref.cpp` (against MAME's vendored ymfm) vs `examples/ym_seq.rs` (this crate): a single
  keyed channel and a multi-channel sequence (alg 0/2/4/7, feedback) reproduce ymfm's raw output
  **sample-for-sample — 100 % identical, max abs diff 0**.

### Known gaps
- LFO (PM/AM) is not modelled; SSG and ADPCM gain are not bit-exact. The full-game WAV envelope vs
  MAME is r ≈ 0.47 — that residue is those pieces and register timing, not the FM synth.

## [0.2.20] - 2026-12-07

A ymfm reference harness, and the exact FM divergence measured. `docs/AUDIO-FIXES.md`.

### Added
- `scripts/ymfm_ref.cpp` — builds against MAME's vendored `ymfm` and dumps the YM2610's raw FM output for
  a `w/g` register sequence.
- `examples/ym_seq.rs` — feeds the **same** sequence to this crate's `Ym2610`, so the two outputs can be
  compared sample by sample.

### Findings (single keyed FM channel, ch0 alg 7)
- Both chips produce the **same peak** (16336), so our output scale already matches ymfm's `>>1`/`clamp16`.
- But the waveforms are essentially uncorrelated (**r ≈ 0.01**): the gap is the synthesis itself — our
  direct-sine + linear-amp operator vs ymfm's 4.8 log-sine waveform table, integer `phase_step`, and
  log-domain `compute_volume`. The exact algorithm to port is written down in `docs/AUDIO-FIXES.md`.
- The `ym2610` constructor masks channels `0x36` by default (silences ch0/ch3); the harness passes `0x3f`.

## [0.2.19] - 2026-12-07

A real MAME audio comparison, and the "still open" list brought up to date. `docs/AUDIO-FIXES.md`.

### Added
- `scripts/mame-audio-compare.lua` — injects the same input curve into the local MAME 0.289 and records
  its mixer (`-wavwrite`), logging the in-match byte `$10A786` for alignment.
- `scripts/audio-envelope-compare.py` — 0.1 s RMS envelopes, best-lag search and a per-3 s side-by-side
  (no numpy/audioop needed on Python 3.13+).

### Findings (MAME 0.289 vs this emulator, same input)
- Both play audio continuously from a few seconds in (no silent match), and both enter the match at
  ~frame 2040 (`$10A786` = `$18`), independent of button-hold length — so the match-silence was ours, and
  it is fixed.
- The envelopes correlate at **r ≈ 0.43 at zero lag**: same loud/quiet shape, but our mix is quieter in
  the first ~60 s (~1,000–1,600 vs MAME's ~2,500–3,000) and louder around 66–87 s. The remaining gap is
  the synth (FM is not ymfm bit-exact), not the data.

### Docs
- `docs/AUDIO-FIXES.md` "What is still open": the BGM now plays and FM is driven (both were listed as
  open); the FM/ymfm bit-exactness and the FM-level difference are the honest remainder.

## [0.2.18] - 2026-12-07

Diagnostic accuracy: the command-path labels were swapped, and ADPCM-B is confirmed dead code in KOF '98. `docs/AUDIO-EVENTS.md` §20.

### Fixed
- The `audio` summary printed `act5@$06CD` and `act4@$0AC0`, which is **backwards**: `$06CD` is action
  4 (the ADPCM-B segment start) and `$0AC0` is action 5 (the song loader). The label is now
  `act4(adpcm-b)@$06CD` / `act5(loader)@$0AC0`.

### Findings
- KOF '98's `$3038` action table only holds actions 0/2/5 (no 1/3/4), so action 4 — the ADPCM-B
  streaming-segment path (`$06CD` → `$0700`, fills `$FA1D`) — is unreachable. `$FA1D` staying 0 is
  correct behaviour, not a missing feature: the BGM is FM, drums are ADPCM-A, and the single ADPCM-B
  channel is unused by this cartridge.

## [0.2.17] - 2026-12-07

The match is no longer silent: the ROM bank select was reading a moved-out Z80. `docs/AUDIO-EVENTS.md` §19.

### Fixed
- **Every `$8000-$FFFF` ROM window read returned offset 0.** `Sound::port_in` computed the bank from
  `self.z80.port_high`, but `run` moves the executing Z80 into a local (`mem::replace`) so the bus
  callbacks can borrow the board — `self.z80` during `step` is a fresh dummy with `port_high == 0`. The
  bank value is the high byte of the port *address* (already in the `port` argument), so the select now
  uses `port >> 8`. With the windows broken, the song pointer tables in banked ROM decoded to code
  addresses, the music interpreter walked code as a script, hit an out-of-range opcode and wedged in a
  frame-eating delay loop (`$1D72`/`$1DB0`), starving the command queue — which is why the match and the
  post-round song were silent.
- The YM timer status read saw `self.z80.cycles == 0` for the same reason; it now uses `self.step_clock`.

### Added
- Regression test `a_bank_select_executed_by_the_running_driver_takes_effect`: a tiny M1 selects bank 1
  with `IN A,($08)` and reads `$F000`; it fails on the old code and passes on the new.
- `KOF98_Z80_PC_SAMPLE=<frame>` (a 16-byte Z80 PC histogram for one frame) and
  `KOF98_SND_SNAP_AT`/`KOF98_SND_SNAP_PATH` (dump the 2 KiB of sound RAM) diagnostics.

### Findings
- With real ROMs the 101-second run now has audio **throughout** (before: only seconds 7-24). At 2,000
  frames the loader `start` counter goes 1 → 9 and note-on/note-off 34/7897 → 214/177; frame 1500's PC
  histogram returns to the main loop instead of `$1db0`.

## [0.2.16] - 2026-12-07

A 101-second run: the match itself is silent, and the post-round song does not start.
`docs/AUDIO-EVENTS.md` §18.

### Findings
- **Timeline**: boot/coin re-entries at 224/402; song `$7F` starts at 1166 and is killed by the re-entry
  at 1201; song `$0071` is requested eight times (1421-1721) and is the audible music; SFX every 30
  frames from 2145; a live match from 2500 to 5000 (timer 53 → 03); at **5184** the round ends and the
  game enqueues **`$0065`** (a song); at 5500 `inmatch` goes `1a → 01`.
- **Audio exists only in seconds 7-24** of the 101-second WAV; from 24 s to the end the mix is exactly
  zero, so the whole match is silent — including the SFX the queue delivers.
- **The queue drains**: snapshots at 5180/5400/5599 all show write index == read index, so `$0065` was
  delivered to the Z80. But the loader `start` counter stays 1 and `$FD19` ends at `$18`, so it did not
  reach `$0AC0`.
- **Next step, sharpened**: not "where is a song requested" but **what the driver needs after a `$03`
  re-entry**. `$0FFE` → `JP $0000` → `$00B0` clears `$F800..$FDDD`; diffing that RAM before/after the
  wipe will show the initialisation the model still misses.

## [0.2.15] - 2026-12-07

The command timeline: music before the match, only sound effects during it. `docs/AUDIO-EVENTS.md` §17.

### Added
- The sound-queue probes now cover the whole 128-byte ring (`$10D938-$10D9CF`) and print the enqueuing
  routine's return address (`[queue]` / `[queue16]`).

### Findings
- **The driver re-entries are not periodic.** `$0301` is enqueued at frames 224, 402, 1153 and 1201
  (boot, coin, start, once after start), not every 30 frames. Each one does wipe the driver state
  (`$0FFE` ends in `JP $0000` → the `$F800..$FDDD` `LDIR`), so the song started at frame 1166 is killed
  by the re-entry at 1201.
- **The song is requested before the match**: `$0071` (loader index `$11`) at frames 1421/1451/1481/
  1511/1690/1691/1709/1721 — the attract/how-to-play music, which is audible.
- **During the match the queue carries only SFX**: `$1a1e` / `$1dae` every 30 frames from 2145 to 2385.
  So the missing match BGM is the game not asking for it, not the audio path.
- Next: find the stage-load routine that should enqueue a song id (the queue's vocabulary is the table
  at `$0A9BCE`; `[10] = $007F`, effects are built as `$1Axx`/`$1Dxx`).

## [0.2.14] - 2026-12-07

The sound queue holds **16-bit entries**, and the song *is* requested. `docs/AUDIO-EVENTS.md` §16.

### Added
- `KOF98_CMD_TRACE` also logs the sound queue: `[queue]` for the index writes and `[queue16]` for the
  16-bit entries at `$10D940`.

### Findings (correcting §13)
- **The queue is a ring of words, not bytes.** Write index `$10D938`, read index `$10D939`, entries at
  `$10D940`. The writer stores a word and advances the index by 2; the drain `$7A46` sends it a byte at
  a time and **drops `$00` and `$01`**, so on the wire a word looks like one or two bytes.
- A work-RAM dump at frame 2,399 shows the entries `$0003 $0101 $0101 $0007 $0020 $0022 **$007F**
  $0301 …`. So the game **does** ask for the song (`$7F` → the loader, which starts it five times),
  alongside `$0003` — a driver **re-entry**.
- The re-entry is what kills the music: the M1's reset path runs `LD BC,$05DD / LDIR` over its own
  state, zeroing `$FD0A` (“a song is playing”). The song starts, then the next `$03` wipes it.
- Next question, sharply: why the 68k re-enters the driver every ~30 frames. It reads the reply
  about `860,000` times in a run, so the handshake is the place to look.

## [0.2.13] - 2026-12-07

**The FM envelope is now ymfm's exponential EG, ported from MAME's vendored source.**
`docs/AUDIO-EVENTS.md` §15.

### Changed
- **`ym2610`'s envelope is a line-by-line port of `games/mame/3rdparty/ymfm/src/ymfm_fm.{h,ipp}`**: the
  256-entry `attenuation_to_volume` power table and the 64-entry `attenuation_increment` table were
  **generated by extraction from the source** (not transcribed), plus `effective_rate`
  (`raw == 0 ? 0 : min(raw + ksr, 63)`), the 5-bit `keycode`, the four `eg_rate`s
  (`ar*2`, `dr*2`, `sr*2`, `rr*4 + 2`), `eg_sustain`, `clock_envelope` and the `EG_CLOCK_DIVIDER = 3`
  env counter. Operators now output through `attenuation_to_volume(env << 2)` (14-bit, like ymfm) and the
  FM mix shifts `>> 1` instead of `>> 3`. `SL`, `KSR` (`$50` bits 6-7) and the per-operator rate cache
  are honoured.
- A note's envelope now reads `11183 → 9318 → 8674 → … → 1700` over ~200 ms, converging on `SL = 3`,
  instead of the old linear ramp: FM peak 3,844 → **11,190**, live FM samples 43k → **313k**.

### Fixed (a mistake made while porting it)
- ymfm writes the attack step as `env += (~env * increment) >> 4`, and because `env` is 16-bit there it
  promotes to `int`, so `~env` is `-(env + 1)` and the attenuation *decreases*. Reading it as
  `0x3ff - env` inverts the direction and the note faded **out** during "attack".

### Known gap
- **No BGM yet.** §13 measured that once a match runs the cartridge only queues SFX ids
  (`$1A/$1E/$1D/$AE`) and never a song id, so the announcer and hits are audible and the music is not.
  That is a 68k game-state question; the audio path (queue → M1 driver → YM2610 → mix) is now complete.

## [0.2.12] - 2026-12-07

**The "radar" sound: `ED A3` was decoded as `CPD`, so the FM instruments were never programmed.**
`docs/AUDIO-EVENTS.md` §14.

### Fixed
- **`INI`/`OUTI`/`IND`/`OUTD` did not exist, and `LDD`/`CPD` sat on the wrong opcodes.** The `ED`
  block table had `ED A2`=`LDD`, `ED A3`=`CPD`, `ED A8`=`LDI`, `ED B2/B3`=`LDDR/CPDR`. On hardware
  `ED A3` is **`OUTI`**, which is exactly how KOF '98's M1 uploads an FM instrument (`$14ED`). Decoded
  as a block compare it wrote nothing to the I/O port, so every operator kept
  AR/DR/SR/RR/MULT = 0 and the chip produced a bare sine: the sustained ~198 Hz drone heard as a
  "radar". Added `block_io` (with `INIR`/`OTIR`/`INDR`/`OTDR` repeating like `LDIR`).

  Measured: address latches vs data writes went from **156,013 / 36,539** (4.3:1, 119,474 orphan
  latches) to **43,414 / 43,365** (1:1, 49 orphans); the FM register census gained the full operator
  set (`$31/$35/$39/$3D`, `$51…`, `$61…`, `$71…`, `$81…$9D`); a key-on now shows a real instrument
  (`ar=[26,24,20,20] dr=[8,3,7,16] sr=[1,1,1,1] sl=[3,5,9,5] rr=[11,8,12,10]`); and the FM solo went
  from 4 long bursts of a fixed 198 Hz to 16 short bursts at 202/66/70/604/806 Hz.
  Pinned by `z80::tests::ed_opcodes_decode_as_ini_outi_ind_outd_not_ldd_cpd`.
- **`KOF98_YM_PORTS[=_FROM]`** logs the YM port writes with pc and frame; `audio` also prints the
  `$04`/`$05`/`$06`/`$07` counts and the orphan-latch count under `KOF98_FM_REGS`.

### Known gap
- The FM envelope here is linear where ymfm's is exponential, so notes with `DR=8` decay much faster
  than on the chip: the music is now *the right notes*, but still short and quiet. Porting
  `attenuation_to_volume`/`envelope_attenuation` is the next step.

## [0.2.11] - 2026-12-07

The cartridge's sound queue. `docs/AUDIO-EVENTS.md` §13.

### Added
- `KOF98_CMD_TRACE` now also prints the 68k **caller** (return address read off the emulated stack), which
  is what identified `$7A46` as the single command sender.
- `Bus` gained a default-no-op `set_cpu_sp` so the board can report the 68000's stack pointer for that
  probe (`Mvs::cpu_sp`).

### Findings
- **`$7A46` is a ring buffer of command bytes**: write index `$10D938`, read index `$10D939`, queue at
  `$10D940`. It sends one byte per call, skipping `$00` and `$01`, and `$7A66` is the only
  `MOVE.B Dn,$00320000` in the whole cartridge.
- **During a match the game only asks for sound effects.** From frame ~2200 the queue delivers
  `$1A`, `$1E`, `$1D`, `$AE` every ~30 frames: `$1A/$1D/$1E` are SFX handlers (`$0EAA`/`$0EF2`/`$0ED4`,
  each loading a per-SFX pointer from `$102A`/`$142A`/`$122A` and jumping to `$0204`), and `$AE` is
  dropped (`$3038[$8E] = 0`). No song id is ever queued after the coin, so the mix has hits and no BGM.
- This is a game-state question, not an audio one: the chip, mixer, pitch, levels, Z80 link and command
  decode are all measured correct.

## [0.2.10] - 2026-12-07

PC keyboard defaults, and a crash the new key exposed.

### Changed
- **`4` opens Settings and `5` closes it** (was: `4` was an alias for the front-end `−`). `2`/`3` are
  coin/start and `U I O P` are light punch / light kick / heavy punch / heavy kick, unchanged. The
  front-end `−` is still `-`, keypad `-` and `Esc`. `4`/`5` are front-end keys, so they never reach the
  pad word (verified with `KOF98_KEYLOG`: `4`/`5` leave the pad bits at `0xffff` while `2` sets them).
- README (both languages) and the `1` panel's hotkey list document the new mapping.

### Fixed
- **Opening Settings crashed with `EXC_BREAKPOINT` (`__CF_IS_OBJC`).** `-[KofSettings nameFor:]` passed
  `TISGetInputSourceProperty(..., kTISPropertyUnicodeKeyLayoutData)` straight to `CFDataGetBytePtr`
  without checking its type — the property is not always a `CFData` — and then **released** it, although
  `TISGetInputSourceProperty` returns a value the caller does not own. Now type-checked with
  `CFGetTypeID(prop) == CFDataGetTypeID()`, no release, and `CFRelease` only on the copied
  `TISInputSourceRef`. The settings window opens and closes cleanly on this machine.

## [0.2.9] - 2026-12-07

What stops the music, and the complete command table. `docs/AUDIO-EVENTS.md` §12.

### Added
- `KOF98_CMD_TRACE=1` logs every 68k `$320000` write with the sending **pc and frame** (first 400).
  It names the routines that talk to the sound board.
- `KOF98_SND_EVENTS` logs every write to `$FD0A`/`$FD0B`/`$FD12` with frame and pc (`[song]`).

### Findings (2,400 frames, coin + start + A)
- **The `$3038` action table, complete**: `$20..$56` → action 2 (`$01A4`), **`$65`/`$70..$73`/`$7A`/
  `$7F` → action 5 (song loader `$0AC0`)**, `$C0..$FF` → action 3 (`$01D3`), everything else ignored.
- **Songs start and are then wiped.** `$FD0A` ("a song is playing") is set at frames 1166/1455/1503/
  1512 by the loader (`pc=$0B0A`) and cleared by two different things: an **`LDIR` at `pc=$00C2`**
  (the driver's reset copies 1,501 bytes over its own state, `$FD0A` included) at frames 224/401/403/
  1152/1154/1202, and the explicit stop-all at `pc=$10D2` at frame 1642.
- **The cartridge resets the driver on coin and on START**: `$00087C` is
  `MOVE.B #$01,$00320000`. That is the routine that kills the song started at frame 1166.
- **After the match starts the 68k keeps sending, but the loader is never asked**: the stream is
  `$1A`/`$1E`/`$1D` (→ `$0D6B`) plus **`$AE`, whose table entry is 0 so the driver drops it**.
  Open question narrowed to that group (it looks like a 16-bit pointer payload, not four commands).

## [0.2.8] - 2026-12-07

Correcting §8/§10's "nothing ever loads a song": it does. `docs/AUDIO-EVENTS.md` §11 has the command
protocol and the measurements.

### Added
- `audio` now prints the song loader's exits (`no_entry` / `busy` / `start` / `stop_all`) plus
  `$FD0A`/`$FD0B`/`$FD12`/`$FD19`, and `KOF98_SND_EVENTS` echoes the first 200 opcode fetches with the
  address they came from (`[op] <op> from $addr`).

### Findings (2,400 frames, coin + start + A)
- **The command protocol is `$3038` (ROM) → action**: `$0175` maps a command to one of five actions
  (`1` → `$0D6B` opcode table, `2` → `$01A4`, `3` → `$01D3`, `4` → `$06CD` ADPCM-B segment,
  `5` → `$0AC0` **song loader**). Entries: `$20..$4B`/`$50..$56` → 2, and **`$65`, `$70..$73`, `$7A`,
  `$7F` → 5**. So `$7F` really is "play song": base `$60`, pointer table `$331E`, entry `$335C` =
  `$774B`, a valid song with four channel pointers.
- **Songs start**: loader exits measured `no_entry 5`, `busy 0`, **`start 5`**, `stop_all 1`; the
  interpreter is seen fetching real song bytes (`$7B57`, `$7D3E`, `$7DD9`, `$7E78`, opcodes
  `$26/$07/$2C/$08/$31/$03/$2A/$0E`).
- **`$D121` — not `$F9DB`** — is the channel work area (four 8-byte entries); `$F9DB` is a note-off-only
  structure, which is why its write probe only saw zeroes.
- Remaining question, now narrow: which call clears `$FD0A` (playback ends), and why the note values
  the engine is handed are 0 (§10). Counters and the pointer log are in place.

## [0.2.7] - 2026-12-07

`$FD17` traced to the note engine. `docs/AUDIO-EVENTS.md` §10.

### Added
- Two counters and a histogram printed by `audio`: the M1 note dispatcher's **note-on path**
  (`$0391`) vs **note-off path** (`$03AA`), and the distribution of the note value at `$0368`.

### Findings (2,400 frames, coin + start + A)
- **`$0AB6` is `A + B`**, so `$FD17 = C + B` — a small channel/base index, not a note (the two return
  paths differ only in whether the flags are refreshed, which is what the `EX AF,AF'` pair around
  `LD ($FD17),A` is for).
- **`$0368` is the note dispatcher**: `LD A,($FD99)` picks the mode, then `LD A,D` / `JP Z,$03AA` — a
  **note value of 0 means note off**. `$03A7` writes `$80 | $26FF[channel]` to bank-1 register 0
  (`$26C9`), i.e. bit 7 set = key-off, then clears the ADPCM flag register `$1C`.
- **99.75% of its calls are note-off**: note-on path 31, note-off path 12,153, and the real note entry
  `$0368` (with a note value) only twice (value `$F0`).
- The two opcodes the interpreter spends its time in — `$39` (1,144×) and `$3B` (889×) — end at
  `$1DC7: LD A,C; JP $03A7`, i.e. they are **"switch channel `$FD17 - 8` off"**.

### Conclusion
With §8 (the song streamer `$2170` never runs, so the ring is never filled), the sequence is now
complete: no song is loaded → the interpreter is fed bytes that resolve to the note-off opcode → the
note path is never asked to play. The chip, mixer, pitch, levels and the 68k→Z80 link are all measured
correct. The remaining work is upstream of the audio path: what should set the script pointer consumed
at `$2170`.

## [0.2.6] - 2026-12-07

Inside the M1 music engine. `docs/AUDIO-EVENTS.md` §9 has the interpreter, the opcode statistics and
the gating field.

### Added
- `KOF98_SND_EVENTS` also logs the **dispatched opcode** (`E OP <clock> <frame> <op>`), taken at
  `$1C65` right after the driver fetches it. It is what showed that the engine runs and which
  opcodes it spends its time in.
- The `[snd]` state line now includes `$FD17`, the command value the note handlers branch on.

### Findings (2,400 frames, coin + start + A)
- **The engine is alive.** The script interpreter at `$1C4F` ticks at ~53 opcodes/s (2,106 dispatches),
  and 12 channel scripts run to their `$FF` terminator. `$1C8A` is a 4-byte slot jump area: op 3 →
  `$2050`, op 8 → `$2100`, op 0x0C → `$2170` (the ring writer that never runs, §8). Bytes `>= $C0`
  carry an opcode, bytes `< $C0` are parameters for the previous one (`$1C77`).
- **It produces almost no notes.** 52 writes to `$28` in the run, only **16 key-ons** (~0.4/s). The
  note path itself works (`$28 = $F1`, mask `$0F`), so this is a gate, not a decode.
- **The gate is `$FD17`.** The frequent opcodes (`$39` 1,144×, `$3B` 889×) enter `$1D6C`:
  `LD A,($FD17)` then `CP $05` / `CP $08` / `CP $0E` and `JP $10B3` for the short cases. `$FD17` is
  live (observed `0d`, `0e`, `01`, `02`), written at `$1944` from `$0AB6`'s return value; `$FD18` moves
  through `$21`/`$7F`/`$33`/`$71`/`$3C`/`$11`.
- So the remaining work is `$0AB6` → `$FD17` → the note-branch selection, not the chip, the mixer, the
  pitch or the command link.

## [0.2.5] - 2026-12-07

Where "no BGM" actually stops. `docs/AUDIO-EVENTS.md` §8 has the full map (main loop, sequencer,
rings, streamer) and the measurements.

### Added
- **A `visited` probe for the song chain**: `audio` now prints `M1 song chain: streamer@$2170 …
  stream_entry@$1CBB … tick@$012B … dispatch@$0175` and `M1 ADPCM-B chain: seg_hdr@$070C pan@$071B
  level@$072B eos@$0799 start_seg@$0745`, so the point where the music chain stalls is one line.

### Findings (measured, 2,400 frames, coin + start + A to a match)
- The driver **runs** its sequencer (`$012B`), dispatcher (`$0175`) and reaches the streamer's
  jump-table entry (`$1CBB`/`$1CBA`), but **never executes `$2170`**, the routine that writes a
  command into the 16-byte script ring `$FDCB`. With an empty ring every tick returns 0 and nothing
  plays; `$FA1D` ("a BGM segment is playing") therefore stays 0.
- Consequently the ADPCM-B segment routine (`$070C`/`$071B`/`$072B`/`$0745`) is never entered, which
  is why `$11` (pan) is never written and ADPCM-B is silent. Forcing the pan (`KOF98_ADPCM_B_PAN=C0`)
  adds only 0.6% live samples, so there is no streamed music to unmute — the mixer is not the issue.
- `$FD18` is not a 0..15 command id: `$0175` sends any byte `>= $20` to `$017C` instead of the
  `$0D6B` table, which corrects the earlier reading of that register.

## [0.2.4] - 2026-12-07

Continuing the "only a little pulse-like sound" report. The important outcome is a **correction**: the
MAME audio comparison in `AUDIO-RADAR.md` was against a test tone, and MAME's own run for this input is
silent. `docs/AUDIO-EVENTS.md` §7 has the numbers.

### Fixed
- **`RETN` restored a stale interrupt state after an NMI.** The Z80 copies `IFF1` into `IFF2` and
  clears `IFF1` when it takes an NMI; the core cleared `IFF1` without saving it, so `RETN`
  (`iff1 = iff2`) could turn the sound driver's maskable interrupts back on after a command NMI.
  Pinned by `z80::tests::an_nmi_saves_and_retn_restores_the_interrupt_state`.

### Changed
- **The MAME audio oracle is retracted.** `-wavwrite` with `-sound none` records a **test tone**, not
  the emulated mixer: every run produced the same continuous ~1.2 kHz sine (peaks ~17k from 4 s), and
  with the default audio module the same run is **silent** (all peaks 0). MAME's register trace agrees
  with silence: no FM writes at all, SSG volumes always 0, ADPCM-A only key-offs, and no 68k→Z80
  command writes in the window. The register-level comparisons ("when/what is written") still stand.

### Added
- `KOF98_FM_REGS=1` prints which FM registers the driver wrote, per bank. It is what showed that the
  driver writes only TL (`$41-$4D`) — and that in MAME it writes **no** FM registers at all.
- `KOF98_Z80_IFF_TRACE` logs every `EI`/`DI` with pc and clock; `KOF98_SND_RESET_ON_SWITCH` restarts the
  Z80 at the SM1→M1 handover (an experiment, off by default).
- `KOF98_YM_TRACE` now also reports a key-on's `algorithm`, `feedback` and the full operator set
  (`mult/ar/dr/sr/sl/rr/tl`).

### Known gaps (measured)
- **The music is never queued.** Over 2,200 frames the FM solo has four bursts (5.2 s of audio in
  44 s) and the full mix 19 bursts (12.2 s of 55.8 s), with `$FA1D` ("a BGM segment is playing")
  still 0. So the remaining work is the 68k → M1 song-command chain, not the mixer, the pitch or the
  levels — all three are now measured correct.

## [0.2.3] - 2026-12-07

Event-by-event comparison of `$27`/`$38` against MAME, to answer "why does this board key more samples
than MAME?". `docs/AUDIO-EVENTS.md` is the write-up (method, the two logs, the numbers, reproduce).

### Fixed
- **The board never modelled the SM1→M1 handover.** MAME resets with `m_use_cart_audio = 0`, so the
  Z80 starts on the **BIOS `sm1`**, and the system latch's bit 5 (`$3A0011`) only **swaps the ROM
  bank** under the running Z80 — no CPU reset (`neogeo.cpp:166`, `:1638`, `set_use_cart_audio`).
  The model ran the cartridge M1 from power-on and never switched, so its `$27` stream began at the
  M1's own constants (`$30`, `$35`) and never showed the `$3f` that only SM1 writes. With the
  handover modelled the stream starts `$30 → $3f → $2f/$1f`, the same values and order as MAME.

### Added
- **`KOF98_SND_EVENTS=1`**: an ordered event log (`IRQ`, `W27`, `W28`, `W100`, `R04`) with the Z80
  clock, video frame, the register value and **both return addresses on the emulated stack**, so a
  write can be attributed to the routine that made it. `KOF98_LATCH_TRACE=1` logs every `$3A0000`
  latch write (`sel`, `bit`, frame). `KOF98_SND_DI_AFTER=<frame>` is a diagnostic that drops `IFF1`
  from that frame on, used to attribute the extra sample keys to the extra interrupts.

### Known gaps (measured, not fixed)
- **The timer keeps interrupting, MAME's stops.** Over the same 20 s this board takes **4,230** timer
  interrupts and writes `$27` **4,238** times; MAME takes **171** (all in the first 2.5 s, before the
  cartridge driver runs) and then none, driving the music from the 68000's NMI commands instead.
  Each of our interrupts runs the M1 handler at `$194C`, which sees the timer-A flag and calls
  `$12EF` (`$27 = $35`, restart timer A) — a self-sustaining loop. Forcing interrupts off after frame
  200 reproduces MAME's keys exactly (FM key-ons 16 → **0**, ADPCM-A writes 11,114 → **127**), which
  pins the extra samples to the extra interrupts rather than to any decode bug.
- MAME's Z80 is interrupt-disabled after the `$2f` write at frame 149 (`load`/`enable` A both set, so
  the flag keeps rising); ours ends with `iff1=true`. The handover moment decides this, and that is
  where the next step goes: `KOF98_LATCH_TRACE` shows our bit-5 flips at frames
  221/223/232/399/401.

## [0.2.2] - 2026-12-07

`docs/AUDIO-RADAR.md` is the write-up: the symptom ("sounds like a radar, the voices are only faintly
there"), the measurement method and the two faults.

### Fixed
- **FM was transposed up 36x.** ymfm's `fm_operator::phase()` is `m_phase >> 10` and the waveform is
  indexed by `phase & 0x3FF`, so one cycle is **2^20 phase units** and a note is
  `fnum * 2^(block-1) * multiple / 2^20` cycles per sample — the clock and the sample rate cancel. The
  model still multiplied by `CLOCK / 2^20 / 4 / FM_RATE`, which leaves a factor of 36, so every note
  played between 1.1 and 1.4 kHz instead of 50-350 Hz: the melody collapsed into a repeating beep.
  Measured on the FM solo: 13,241 zero crossings/s and a constant 1164-1350 Hz tone before, 390/s and
  198/52 Hz after; MAME's same seconds measure 314/86/60 Hz. Pinned by
  `ym2610::tests::fm_pitch_matches_the_opn_formula` (a 1 kHz register set measures **1045 Hz** against
  1046 Hz predicted, at the chip rate and after the 48 kHz resample).
- **The FM sine was a 64-step staircase.** Linear interpolation between table entries; a zero-order
  hold put energy at every multiple of 64x the note, which is heard as a metallic edge.

### Added
- **`KOF98_AUDIO_SOLO=fm|a|b|ssg`** keeps one generator in the mix, so a WAV can be measured a source
  at a time. That is what separated the two faults: after the pitch fix, FM measures 97-390
  zero crossings/s while every remaining high-frequency window is ADPCM-A (9,461 and 6,390).
- `audio` also prints `ym2610 levels` (per-source peak and live samples) and the `$28` value histogram.

### Known gaps (updated)
- The driver on this board keys ADPCM-A 32 times in a run where MAME keys it 0 times (all of MAME's
  `$100` writes are key-offs), so the two drivers are still taking different paths; the same song is
  not guaranteed yet, only music in the right register. ADPCM-B is silent on both (pan 0).

## [0.2.1] - 2026-12-07

Sound. The board's YM2610 side was rewritten against `danilopaulinodasilva/kof98recomp`'s runtime
(`neogeorecomp/src/audio.c`, `ym2610.cpp`) and `ymfm` itself, which is what that project synthesises
with. Every number below is measured with `audio --input out/play98.txt`/`/tmp/dense.txt`.

### Fixed
- **The timer periods were 18x too short, which is why the driver only ever polled.** ymfm arms a
  timer with `(1024 - value) * OPERATORS(24) * prescale(6)` **chip** clocks (8 MHz) and timer B with
  an extra `*16`; `tick` counts Z80 clocks (4 MHz), so the Z80-clock period is `(1024-value) * 72`
  and `(256-value) * 1152` — the model used `*4` and `*64`. The driver was interrupted ~3000 times a
  second instead of ~55 and sat in a status-poll loop (204,969 writes to `$27` over 68 s; MAME: 175).
  With the right period the driver reaches its sequencer: `$28` now carries real key-ons (`$f1`), FM
  key-on goes 0 -> 16 and FM output 0 -> audible (peak 10,978). Source: `neogeorecomp/src/audio.c`
  `ym_ta_period`/`ym_tb_period`.
- **`$27` was decoded with the wrong bits.** Bits 0/1 load timer A/B, 2/3 enable its IRQ, 4/5 reset
  its flag; bits 6/7 are CSM/multi-frequency, not load bits. A load bit arms the timer only on its
  rise, and writing 0 stops it (`audio.c` `ym_write`, ymfm `update_timer`). A timer's status bit is
  set only while that timer's IRQ is enabled, but the timer re-arms either way.
- **`$28` key-on was decoded one nibble short.** Bits 0-1 are the channel, bit 2 the bank (channels
  1-3 / 4-6) and bits 4-7 the operator mask; bits 0-1 == 3 is not a channel. The old decode read the
  low nibble as "slots of channel N", so KOF '98's key-ons landed on channel 4 - and channel 4 was
  not rendered at all (`for ch in 0..3`): it is the fourth channel of a YM2610, reached through the
  upper bank. Both fixed.
- **ADPCM-A was inverted and muted.** ymfm resets the per-channel level/pan registers to `$DF`
  (centred, loudest) and KOF '98 never writes them - only `$101 = $3F` (the total level). The model
  started them at 0, which is silence for two independent reasons (pan 0 and the quietest level),
  then applied the level as a gain where ymfm treats it as an attenuation
  (`vol = (instr ^ $1F) + (total ^ $3F)`, `mul = 15 - (vol & 7)`, `shift = 5 + (vol >> 3)`). ADPCM-A
  now sounds at MAME's level (peak 14,600) instead of being inaudible.
- **The mixer was up to 8x too hot.** ymfm outputs an operator at 14 bits (+-8191) and shifts a
  channel's four-operator sum right by one (`m_fm.output(..., 1, 32767, ...)`); the model emitted
  +-32767 per operator with no shift, so the mix clipped at 32,768. Scaled to match; peak 10,752,
  no clipping. ADPCM-B's level divides by 512 on the OPNB (`>> (8 + rshift)`, rshift 1), not 256.
- **SSG output was a DC-offset square, and gated by the wrong bit.** The register is an amplitude
  index, not `volume*512 - 4096`, and a channel only sounds when its mixer bits allow it: ymfm's
  `(noise_disable | noise_state) & (tone_disable | tone_state)` with the 32-entry amplitude table.
- **The Z80 never took the timer IRQ as a level.** It is level-triggered on `status & 3`
  (`audio.c` sets `int_pending` before every step), so a command that arrives before the driver
  enables the NMI still wakes it when the enable lands. NMI is edge-triggered on the rise of
  (enabled && command pending), and `OUT (C),r` now publishes B as the high port byte so the ROM bank
  select reads the right value.
- **The `audio` command wrote two frames of audio per board frame.** A leftover
  `pcm.extend(render_audio(per_frame))` after the chunked generator doubled the length and halved the
  pitch (a 3300-frame run produced 110.8 s of audio). Removed, and the tail of each frame is now
  flushed with a carry so the rate is exact: 811.13 samples per 59.19 Hz frame.
- **The presenter ran the board 1.4% short.** `capi::tick` still used a hard-coded 200,000 cycles per
  frame where its own comment (and the raster timer) use `FRAME_CYCLES` (202,780), so the game ran
  slightly slow and the audio drifted against it.

## [0.2.0] - 2026-12-07

### Fixed
- **`BTST Dn,Dm` was executed as `MOVEP`, which is why KOF '98 could never leave character select.**
  The group-0 dispatcher treated *any* opcode with bit 8 set as MOVEP; MOVEP is only identified by
  bit 8 **and** mode `001` (`opcode & 0xF138 == 0x0108`, as in MAME's 68k core). So `BTST D0,D1`
  (`$0101`, at `$0293C6` in the pick loop) read the following word as a displacement, wrote it into D0
  (an open-bus `$FFFF` from `$C09440`) and never touched Z. The loop's `BEQ` therefore never saw the
  bit, `D0` alternated `$FFFF → $0000`, and the CPU spun there for ~97% of every frame — the reported
  "occasional black screen" after pressing START/A. `MOVEP` also took its address register from bits
  5..3 (the mode field, always `001`) instead of bits 2..0, which the old invalid test encoding
  (`$01C0`) had hidden. Pinned by `cpu::tests::btst_register_form_is_not_movep`.
  Measured: the hot bucket moves from `$0293C0` (97% of steps) to the main loop's vblank wait at
  `$00A140` (70%, normal); frames 1400-2800 go from a flat `(4,4,4)` black to the character-select
  screen and then a live match (`$10A786` 00 → `1a`, `$10A83A` timer counting 59 → 23, `$108239`
  energy non-zero). Samples: `out/verify/f1800.png` (char select), `out/verify/f2400.png` (KOF '98
  match, KYO vs MAI).
- **Player-1 byte reads were byte-swapped.** `read8($300000)` returned the **high** byte of the 16-bit pad
  word (start/coin) instead of the joystick + A/B/C/D byte the game reads there (reference `io.c`:
  `$300000` even → `~p1`; `$300001`/`$340001` are DIPs). So every direction/button read was garbage —
  menus could not be navigated. Fixed for `$300000`/`$340000` (even). Effect: `A` now advances past the
  attract how-to-play (previously ignored). Verified with `KOF98_SHOTS`: with `A` the flow leaves the
  how-to-play cards for the next screen (still `$10A786 == 0`, so not yet a live match — the next screen
  comes up black, which is the current open lead; BGM still needs a real match).
- **ADPCM played from the wrong place and stopped early.** The YM2610's ADPCM-A/B start/end registers are
  in **256-byte units** (ymfm builds both engines with `address_shift = 8`), but the model hard-coded
  `<< 1` — only the first 128 KiB of the 16 MiB sample ROM was addressable, so a `start=$0000 end=$ffff`
  segment ("the whole ROM") hit EOS after 128 KiB. ADPCM-B key-on also read its start from the **SSG**
  registers instead of its own `$12`/`$13`. Fixed both; pinned by
  `ym2610::tests::adpcm_{a,b}_start_register_counts_256_byte_units`. On a 3000-frame coin+start run,
  non-zero audio samples rose 97,954 → 116,062 (rms 324.6 → 335.8).
- **The macOS app could not play any audio at all.** The presenter built one 1-second `AVAudioPCMBuffer` of
  **int16 interleaved** PCM and looped it through an `AVAudioPlayerNode`; that combination was silent, and
  even when it works it is a canned self-test, never the game. Audio is now an `AVAudioSourceNode` with a
  48 kHz stereo **float32** ring buffer: the presenter pushes one board frame's worth (811 samples) each
  time it advances the board, so the game's own mix is played, and the self-test tone loops only while the
  board is idle. Verified in the log: `audio out 48000 Hz, 2 ch, engine running=1` and
  `audio first slice: self-test, rms 29.8`. New C ABI: `kof98_audio_render`, `kof98_audio_idle`;
  `KOF98_AUDIO=selftest` forces the tone (useful to prove the speakers and the path work).
- **`$28` FM key-on was decoded one slot short.** The driver keys slots individually (`$28 = $06`), but the
  chip model only looked at bit 3 / bit 7, so `fm_keyons` stayed 0 for KOF '98 and every FM channel stayed
  silent. Key-on is now per slot (any low-nibble bit keys the low channel, the high nibble `ch + 3`).
  `fm_keyons` goes 0 → 1 on KOF '98.
- **No keyboard input reached the game at all.** The window's content view (`KofMetalView`) is a plain
  `NSView`, which cannot become first responder, and `KofApp` is only an application delegate — not in the
  responder chain. So key events went to `NSWindow` and nothing consumed them: `1`, `2`, `3`, `4`, `WASD`,
  `UIOP` were all dead. The app now installs a **local event monitor** for key down/up (independent of the
  first responder), the view accepts focus and forwards keys, and `KOF98_KEYTEST="code:atSec:holdMs,..."`
  presses keys through the same path headlessly.
- **An old `config.json` silently overrode the new default keys.** The settings file stores bindings and
  `load` applied all of them, so a file written by an earlier build (J/K/U/I, Return, Tab) kept
  `2`/`3` unbound even after the board-side coin/start fix. The file now carries `"version": 2`; older
  files are ignored (new defaults win) and rewritten. `filter` / `linear_light` are read back too.
- **The game ran at the display's refresh rate instead of the arcade's.** The presenter advanced the board one
  frame per `CADisplayLink` tick, so on a 120 Hz panel the game ran at **2x speed** (HUD showed `FPS 120`).
  Board frames are now paced by wall clock at **59.19 Hz** (the MVS rate) and the last frame is
  re-presented in between, so the picture still updates at the panel's rate while the game keeps its own
  speed. `Run speed` still means cycles per board frame (0.5x / 1.5x / 2x). Verified: HUD reads `FPS 59`,
  592 board frames in 10 s.
- **Coin (2) and Start (3) did nothing in the apps.** `Mvs::p1` is only the direction/button word
  (`$300000`/`$340000`); coin, start and select are read from `$320001`/`$380001`, which go through
  `pads1` — and `pads1` was filled **only** by the CLI's input script, never by `kof98_set_pad`. So both
  apps saw `pads1.coin == false` forever. `kof98_set_pad` now calls the new `Mvs::set_p1_bits`, which
  decodes the same mask into `pads1`; pinned by `bus::tests::coin_start_and_select_reach_the_status_bytes`.
  Verified end to end: KOF '97 now reaches **MODE SELECT (ADVANCED / EXTRA)** from a scripted coin + start
  through the app's own path.
- **KOF '98 no longer stalls reading `$3C6704`.** MAME mirrors the LSPC register window across
  `$3C0000-$3DFFFF` (`map(0x3c0000, 0x3c0007).mirror(0x01fff8)`); this model only decoded the first
  page, so the cart's read was reported as unmapped and the board stopped
  (`stopped after 115118882 instructions`).
- **The presenter no longer freezes on one still image.** `capi::tick` treated `Mvs::unmapped` as
  sticky: after a single unmodelled read every later frame stopped after one instruction. It is now
  reported once and cleared (the board continues with the open-bus value; without a system ROM it
  still exits early).
- **The app now runs the sound board's real program.** `capi` never called `Mvs::set_sound_roms`, so
  the Z80 had no code at all and the BIOS driver's RAM self-test "failed" at `$0EB7`. The cartridge
  `M1` and the BIOS `sm1.sm1` are handed to the board now; `audio` output is non-zero.

### Added
- **A register-file probe that reads a stall back to its instruction.** `KOF98_REGS_AT=<frame>[,…]`
  dumps `PC`/`SR`/`D0-D7`/`A0-A7` after those frames; `KOF98_REGS_AT_PC=<hex>[,…]` dumps once on entry
  to that 16-byte bucket (`KOF98_REGS_FROM=<frame>` skips boot-time hits, `KOF98_REGS_HITS=<n>` lets a
  loop report several iterations). Each dump also prints the long at `$2796(A5)` — the cell KOF '98's
  pick loop reads — plus the last eight fetch addresses (`Mvs::pc_history`). That is what separated
  "looped from the top" from "jumped into the middle" and led to the `BTST`/`MOVEP` fix above.
- **VRAM blanking probe records a PC *history*, not one address.** `KOF98_VRAM_TRACE=1` now prints the last
  eight fetch addresses (a ring in `cpu.rs`, pushed from `Bus::set_cpu_pc`), oldest-first, next to the PC
  that first zeroes the sprite/FIX blocks — enough to tell "jumped into empty cartridge space" from
  "already sliding through NOPs". `KOF98_VRAM_TRACE=1` now also dumps the whole 68k register file at that
  write (`A0`/`A1` name the copy's source and destination), and `KOF98_WATCH_RAM=<hex>` reports the
  cartridge PC that first zeroes that work-RAM address after the boot clear. `KOF98_WATCH_CHANGE=<hex>`
  (with `KOF98_WATCH_MASK` / `KOF98_WATCH_FROM`) logs every change of a work-RAM byte. Together they traced
  the KOF '98 blank to the sprite-upload routine's `$ad2c` clear loop on `A5+$2E70`; a masked
  `KOF98_WATCH_CHANGE=10a789 KOF98_WATCH_MASK=03` then showed the layer-enable bits stay `03` from ~84.7M to
  ~486M, so the blank is **not** a layer-disable. `KOF98_PC_SAMPLE=<frame>` then shows the CPU is not hung
  (~78% of steps are the per-frame vblank busy-wait at `$a142`), so the black frame is game state.
  `KOF98_SNAP_AT=<frame>` (+ `KOF98_SNAP_PATH`) dumps key state / all of work RAM at a frame for the
  baseline diff; at 550/600/700/900 the mode bytes are identical and every sprite x-control is parked.
  Rendering with `run --input <script> --shot f.png` then shows the **CONTROLS**, **ADVANCED** and
  **EXTRA** tutorial screens after a scripted coin+start, so the core renders and advances correctly and
  the earlier "black frame / stops submitting sprites" reading was a misdiagnosis (no match had started).
  Confirmed with `run --shot`: frame ~600 is the **INSERT COIN** title (black background); `coin` sets
  `$D00034=1`, `start` consumes it and transitions, but reaching a match still needs the exact menu
  sequence. `KOF98_POKE=<addr>:<val>[,...]` is a debug cheat writer (ignores the backup lock) for this.
  `KOF98_SHOTS=<f1,f2,...>` renders those frames in one run (dense trace). Findings: after `start` the
game cycles HOW TO PLAY / CONTROLS / ADVANCED / EXTRA (attract how-to-play), not a live match; and
`$D00034` is a **backup-RAM cell the BIOS write-tests** — poking it shows "BACKUP RAM ERROR / 0D00034
WRITE 5555 READ 9955", so it is not the MVS credit the start logic reads. Locating the true credit
variable (what drives PRESS START vs INSERT COIN) is the remaining step before a live match and BGM.
- **`1` info panel** (semi-transparent, above the Metal layer): FPS, drawable size, filter, run speed,
  frame count and the hotkey list. `KOF98_HUD=1` starts it visible.
- `KOF98_SHOT_UI=<png>`: write the window's **view tree** (so the panel is included) to a PNG at
  `KOF98_SHOT_AT` seconds — AppKit renders it, so no screen-recording permission is needed.
- **Controls**: `U I O P` = A/B/C/D, `2` = coin, `3` = start, `8` = A+B+C, `9` = A+B+C+D,
  `=`/keypad `+` = front-end `+`, `-`/keypad `-`/`4`/`Esc` = front-end `−`, `W A S D` = directions.
- **Game controllers** through GameController (Switch Pro Controller, Joy-Cons, Xbox/DualSense, MFi):
  d-pad or left stick, A/B/X/Y → A/B/C/D, Menu → `+`, Options → `−`, L1/R1 → coin/start.
- `KOF98_SCRIPT=<file>`: drive player 1 from an input script **inside the presenter's frame loop**
  (the same text format `run --input` reads). The CLI advances cycles differently, so this is what
  makes headless checks of the *app* honest.
- `KOF98_SHOT_AT=<seconds>`: move the `KOF98_SHOT` capture later, to look at boot stages one by one.
- CLI `run` prints an `irq state:` line (display control, pending lines, palette bank).

### Known gaps
- **Sound: the M1 driver is alive but never programmes an instrument.** The path is now fully mapped: the
  Z80 runs the cartridge M1 (not the BIOS sm1), the OPN-B timers latch, `DD/FD`-prefixed register opcodes
  execute, and the NMI command handler at `$0066` dispatches by compare (`CP $03 → $0DC9`, `CP $01 → $0DBB`),
  which restart execution at `$0FFE` / `$0E20`. `$FD25` is only a cache of received command bytes, not a
  jump table.

  `$0E20` is the driver's init: it clears state, writes a batch of YM registers through `$26AE` (port A:
  `$04` address / `$05` data) and `$26C9` (port B: `$06`/`$07`), replies 1, then writes the bytes `$C3` at
  `$FFFD` and jumps there — it **parks in an infinite `JP $FFFD`** on purpose. So the 148 FM register
  writes measured in a whole run *are* that init; everything afterwards must happen in interrupts (YM timer
  at `$0038`, command NMI at `$0066`).

  Measured state now that a match runs (4050 frames, coin + start + A): `$0066`, `$0E20` and `$0FFE` all
  reached; FM key-ons 1, ADPCM-A 24, ADPCM-B 13. The mix is three short bursts (peak 10752) — sound
  effects reach the mixer, but **BGM still does not queue** (`$FA1D` stays 0). The remaining gap is the
  driver's sequencer/timer path, not the 68k command path or the video side.

  *(Updated in 0.2.1: the timer period fix below makes the driver key FM channels — `$28 = $F1`,
  FM key-on 16, FM output peak 10,978 — and 7-13 s of a run now carries real audio. `$FA1D` still
  stays 0, so the music is still not being queued as a song. A "same RMS as MAME" claim that stood
  here was wrong: it compared against a WAV recorded with `-sound none`, which is a test tone, not the
  emulated output — see `docs/AUDIO-EVENTS.md` §7.)*
- KOF '98: a match now runs (see **Fixed**), so the former "attract, then a permanent black screen" gap is
  closed. What is still missing is that match's BGM, described in the bullet above.
- Sound: the cartridge driver never reaches its sequencer; FM is functional, not sample-exact
  (`docs/AUDIO.md`).
- No frame-by-frame comparison against MAME yet.

## [0.1.0]

- First cut: MVS board model (68000, LSPC, Z80 + YM2610), four 4K filters in linear light,
  CPU/GPU cross-checked, macOS / iOS / Windows presenters, 24–28 self-test gates.
