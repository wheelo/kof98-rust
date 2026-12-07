# Changelog

Dates are the day the change landed in this tree. This project ships **no game data**, ever.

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
- KOF '98: a match now runs (see **Fixed**), so the former "attract, then a permanent black screen" gap is
  closed. What is still missing is that match's BGM, described in the bullet above.
- Sound: the cartridge driver never reaches its sequencer; FM is functional, not sample-exact
  (`docs/AUDIO.md`).
- No frame-by-frame comparison against MAME yet.

## [0.1.0]

- First cut: MVS board model (68000, LSPC, Z80 + YM2610), four 4K filters in linear light,
  CPU/GPU cross-checked, macOS / iOS / Windows presenters, 24–28 self-test gates.
