# Audio: the ten bugs between "silent" and "pok, pok, pok"

This is the record of making the MVS sound board actually audible. Every entry names the evidence that
found it — a counter, an address, or a line of the reference implementation. It is written down because
none of these are guessable from the code alone, and the same ten failures will be waiting in the next
cartridge.

The reference used throughout is the KOF '97 static recompilation vendored at
`repo_backup/The-King-of-Fighters-97-Recomp` (its `neogeorecomp/src/audio.c` + `ym2610.cpp`, and the ymfm
sources under `ext/ymfm`). Where this crate disagreed with it, the reference won.

## 1. The app could not play audio at all

The macOS presenter built one 1-second `AVAudioPCMBuffer` of **int16 interleaved** PCM and looped it
through an `AVAudioPlayerNode`. That combination is silent, and even when it works it is a canned
self-test, never the game.

Fixed: an `AVAudioSourceNode` with a 48 kHz stereo **float32** ring buffer; the presenter pushes one
board frame's worth (811 samples) per board tick, and the self-test tone loops only while the board is
idle. Verified: `audio out 48000 Hz, 2 ch, engine running=1`, `audio first slice: self-test, rms 29.8`.

## 2. The Z80 ran the BIOS `sm1`, not the cartridge `M1`

MAME's `init_audio()` gives the audio bank two entries (0 = `sm1`, 1 = the cartridge's `M1`) and selects
**entry 1**: with a cartridge inserted, the Z80 runs the cartridge's own driver.

Ours set `use_bios_sound = !sm1.is_empty()` and never switched. The 68k's commands (values 1/3/7) landed
in a driver that does not understand them — it only ever reached its own "stop" handler — so nothing was
ever programmed.

Evidence: `visited` probes showed `cmd2-stop=true`, `cmd3-play=false`, and the report printed
`z80 rom: sm1 ... use_bios_sound=true` after a whole run.
After: `ADPCM-A key-ons 0 → 61`, `ADPCM-B key-ons 0 → 67`.

## 3. `DD`/`FD` before an opcode they do not affect

`DD 50` is `LD D,B` and `FD 32` is `LD (nn),A` on hardware; the prefix only changes the opcodes that
mention `HL`/`H`/`L`/`(HL)`. The index-prefix handler rejected them as unimplemented, which stopped the
driver at `$591F` and, once fixed there, again at `$00D1`.

Fixed by rewinding one byte and re-executing through the main table. After: `last_error: None`,
69 million fetches, no stop.

The two tests that used `DD FF` as "an unknown opcode" were wrong (that is `RST 38h`); they now pin the
hardware behaviour instead.

## 4. The OPN-B timer period registers were the FM DT/MULT registers

The periods live in `$24` (timer A high 8 bits), `$25` (timer A low 2 bits) and `$26` (timer B). The
model used `$30`/`$31`, which are FM `DT`/`MULT`, so the period never moved off its default and the
driver's own programming was discarded.

Evidence: `$27` writes reported `A period 4096 B period 16384` forever; a real driver-programmed value is
**4092**.

## 5. The timer load bit re-armed on every status poll

The KOF drivers write `$27 = $1f` on *every* status poll (load A+B, enable A+B, reset A). Re-arming the
expiry on each write postponed it forever: two writes are ~1,800 Z80 clocks apart, the period is 4,092,
so the flag never latched and the Z80 spun ~300,000 status reads without keying a channel.

Fixed: a load bit arms the timer only when it is not already running. After: status alternates
`0x81 / 0x82 / 0x00` and the interrupt fires.

## 6. `IN r,(C)` left `port_high` stale

The MVS bank-select ports need the *high* address byte: **A** for `IN A,(n)`, **B** for `IN r,(C)`. Only
the first form set `port_high` here, so a bank read through `IN r,(C)` reused the previous value and the
driver selected the wrong bank — the same failure class as the reference's "M1 bank-mask" bug.

Fixed in the `ED 0x40..0x78` handler.

## 7. The M1 bank mask (checked, and an experiment reverted)

The reference's repair note says its runtime added `0x10000` to every M1 bank offset, so the driver read
`0x18000`-`0x1F000` instead of `0x08000`-`0x0F000`. Its *working* reader is:

```c
uint32_t reg_mask = size ? (((uint32_t)size - 1u) & 0x3FFFFu) : 0;
off = (s_bank[window] & reg_mask) + (a & win_mask[window]);
```

No base offset. Ours already matched; an experiment that added `0x10000` was reverted, and `rom_offset`
carries the reference's formula with a comment so nobody re-adds it.

## 8. The Z80 clock drifted away from the 68k clock

`Sound::run` derived its target from `z80.cycles + budget.max(1)` per call. Callers hand in a few cycles
per instruction, so `max(1)` inflated the Z80 clock over millions of calls: the YM fired **74,299** timer
interrupts in 900 frames where the programmed period implies ~14,900.

Fixed by accumulating 68k cycles (`z80_clock_accum / 3`). After: **29,358** IRQs — about 2× the
single-timer figure, i.e. both timers firing as programmed.

## 9. The timer re-armed at `cycles + period`

A late tick dragged the schedule forward, and a burst of ticks at the same cycle inflated it. Now
`due = due + period`.

## 10. The ADPCM EOS flag was never reported — this was the gate

This is the one that kept the whole board silent.

The driver parks itself in `JP $FFFD` after init (verified by disassembling `$0E20`) and does **all** its
work from interrupts: the command NMI at `$0066` and the YM timer at `$0038`. Its music advances by
starting an ADPCM segment and **polling for EOS** before starting the next one.

ymfm's semantics, from `ymfm_opn.cpp`:

```c
uint8_t ym2610::read_status_hi() { return m_eos_status & m_flag_mask; }   // port read offset 2
// EOS lives in bit 7, mirrored into bit 6
uint8_t live_eos = (adpcm_b.status() & STATUS_EOS) ? 0x40 : 0x00;
m_eos_status = (m_eos_status & ~0xc0) | live_eos | (live_eos << 1);
// $1C write: mask and clear
m_flag_mask = ~data & 0xBF;
m_eos_status &= ~(data & 0xBF);
```

We never reported EOS, so "that segment finished" never arrived. Measured before the fix, in one
900-frame run:

| counter | value |
|---|---|
| writes to `$1C` (EOS reset) | 56,575 |
| writes to `$10` (ADPCM-B control) | 28,286 |
| ADPCM-A level/pan `$08-$0D` | never written |
| ADPCM-B pan `$11` / level `$1B` | never written |
| FM register writes | 148 (all of them `$0E20`'s init) |
| audio | **peak 0** |

Fixed by raising EOS when ADPCM-B reaches the end without repeat, masking/clearing it on `$1C`, and
returning `eos_status & flag_mask` from status-port reads. After, in the same run:

| counter | before | after |
|---|---|---|
| `$1C` writes | 56,575 | **740** |
| `$10` writes | 28,286 | **377** |
| audio | peak 0 | **peak 5,120, rms 305.2** |

The driver stopped spinning and started programming the chip.

## 11. Sample generation was quantised to the frame boundary

The reference generates samples **up to the Z80 clock before every register write**
(`generate_to_now()`), so each write lands on the right sample and the frame loop takes them at the end.

Ours rendered a whole frame of audio once, at the frame end — every write of that frame landed on the
same sample, a 16.7 ms quantisation. That is exactly the sort of jitter a driver that polls EOS cannot
tolerate.

Fixed in the presenter path: `Kof98::tick` renders in ~0.33 ms chunks (4,000 68k cycles at 250 cycles per
48 kHz sample) while the CPU loop runs, and `kof98_audio_render` copies the accumulated buffer.

## 12. `Sound::run` capped itself at 64 instructions

The loop bound was a hang guard, but it also truncated a large catch-up — the frame remainder handed to
the sound board when the 68000 stalls (a `STOP`/wait breaks the tick loop). Raised to 4,000: still a
guard, no longer a silent shortfall.

## Where the music would come from (mapped, not yet audible)

After the EOS fix the driver advances one segment and stops, so the remaining question is *who starts the
next one*. Disassembly of the cartridge M1 answers it:

```asm
0066:  NMI (command). CP $03 -> $0DC9, CP $01 -> $0DBB, else cache + reply.
0DBB:  command 1 -> LD SP,$FFFC / LD HL,$0E20 / PUSH HL / RETN   (restart at $0E20)
0DC9:  command 3 -> ... / LD HL,$0FFE / ...                      ($0FFE is a reset: JP $0000)
0E20:  init: clear state, write YM regs via $26AE/$26C9, reply 1,
        then build "JP $FFFD" at $FFFD and park there.
0038:  timer ISR -> JP $194C
194C:  IN A,($04)/IN A,($06) -> $FD13/$FD14; bit7 (EOS) -> CALL $0799;
       bit5 -> CALL $0306; then per-channel bits with LD B,$05/$04
```

So the sequencer is entirely interrupt-driven: `$0038` polls the chip and `$0799` handles a finished
segment. Measured after the EOS fix: `ADPCM-B key-ons = 1` in a 50-second run and per-second peaks show a
single hit around 18 s, silence either side. **The next probe belongs inside `$0799`** (does it start the
next segment?) and inside `$0306`; until that chain is walked, BGM stays silent by construction.

### The command set, decoded

The NMI handler is now fully read, and it is short:

```asm
007b: IN A,($00)          ; the command byte
007e: JP Z,$0098          ; none -> return
0081: CP $03 / JP Z,$0DC9 ; 3 -> $0DC9: reset (LD HL,$0FFE / RETN -> JP $0000)
0087: LD A,($FDBA)        ; "already initialised" flag
008e: CP $01 / JP Z,$0DBB ; 1 -> $0DBB: LD SP,$FFFC / LD HL,$0E20 / RETN
0093: LD (HL),A / OUT ($0C),A / OUT ($00),A / RETN
                          ; every other command is only cached ($FD25+cmd) and acknowledged
```

So **only commands 1 and 3 do anything**: 1 starts the program at `$0E20`, 3 resets. The 68k of KOF '98
sends `1,3,1,3,3,1,3,7` — the 7 is acknowledged and dropped, and that is `$FDBA`-gated the same way on
hardware, so music is **not** started by a command byte.

### So the music is the timer ISR, and it is an EOS chain

```asm
0038: DI / JP $194C
194C: IN A,($04) -> $FD13 ; IN A,($06) -> $FD14 ; then test $FD14 bit by bit:
      bit7 -> CALL $0799            (ADPCM-B end of segment)
      bit5 -> CALL $0306  (B=$05)   (ADPCM-A per-channel end)
      bit4 -> CALL $0306  (B=$04) ... bit0 -> CALL $0306 (B=$00)
```

`$0799` is the "start the next segment" routine:

```asm
0799: DI
079a: LD A,($FA1D) / OR A / JR Z,$07C6    ; a countdown; zero means "nothing queued"
07a4: DEC A / LD ($FA1D),A / JR Z,$07D5
07aa: LD HL,($FA1E)                       ; segment pointer
07ad: LD BC,($204B)                       ; parameters read through the M1 bank window
07b1: LD DE,$1000 / CALL $26AE            ; YM register $10 (ADPCM-B control)
07b7: LD E,$80 / CALL $26E5               ; value $80 = execute -> start the next segment
```

So BGM is a chain of ADPCM-B segments: each EOS calls `$0799`, which writes `$10 = $80` to start the next
one, using `$FA1E` as the pointer and `$FA1D` as a countdown.

Measured, this chain stops after one link: `ADPCM-B key-ons = 1` in a 50-second run, a single burst of
audio around 18 s, silence either side. Two candidates, both cheap to settle next:

1. **`$FA1D` / `$FA1E` are never re-armed** — the routine that *starts* a song (writing the pointer and the
   countdown) is not reached, so only the first segment ever plays and `$0799` then takes the `JR Z,$07C6`
   path. Probe: dump `$FA1D`/`$FA1E` over time.
2. **`$0306` (ADPCM-A per-channel end) is never exercised** — we only ever see the ADPCM-B bit (7) set, so
   the ADPCM-A half of the chain is untested; if the drum track is ADPCM-A, it ends once and stops.

One concrete code difference was found here and is now fixed (section 13): ymfm builds **both** ADPCM
engines with `address_shift = 8`, so the 16-bit start/end registers count 256-byte units and span the
whole 16 MiB sample ROM. This model hard-coded `<< 1` (128 KiB) *and* its ADPCM-B key-on read the SSG
registers instead of `$12`/`$13`, so a segment stopped after ~128 KiB — the single burst.

### Measured: nothing ever queues a song

Probes added for the chain state, on a 3000-frame (50 s) coin + start + plus run:

```
BGM chain: $0799=false  $FA1D writes=13 value=0x00  $FA1E writes=16 value=0x0000  $FDBA=0x00
ADPCM-B key-ons = 1, audio peak 6,144, non-zero samples 75,146 / 9,666,000
```

So `$0799` — the routine that starts the next segment — **is never called at all**, and the two halves of
the music state (`$FA1D` countdown, `$FA1E` pointer) end at zero after only 13/16 writes. Nothing queues a
song, so there is nothing for the EOS chain to continue.

That rules out both earlier candidates and leaves one place to look: the code that *fills* `$FA1D`/`$FA1E`
(a "play song N" entry). It is not in the command NMI (only 1 and 3 act), not in `$0E20`'s init, and not in
the part of `$194C` read so far — so it is either in the rest of the timer ISR (after `$19A5`) or reached
from a cartridge-side write this model does not perform yet.

## 13. ADPCM start/end registers are in 256-byte units — and ADPCM-B read the wrong registers

Two bugs sat together in the ADPCM addressing and together explain the "one burst then silence" shape
of the music.

**The unit.** The YM2610's ADPCM-A and ADPCM-B start/end registers count **256-byte units**: ymfm builds
both engines with `address_shift = 8` (`ym2610::ym2610`: `m_adpcm_a(intf, 8), m_adpcm_b(intf, 8)`). A
16-bit register times 256 spans the 16 MiB sample ROM exactly. This model hard-coded `<< 1`, which can
only reach the first **128 KiB**: every segment played from the wrong place, and a segment whose end
register was `$ffff` (start `$0000`, i.e. "play the whole ROM") hit EOS after 128 KiB instead of 16
MiB. That is the single burst.

**The register bank.** ADPCM-B's key-on read its start address from `regs[0][$02]/[$03]` — the **SSG**
registers — instead of its own `$12`/`$13` (`adpcm_b_regs[2..4]`). The start was therefore an SSG tone
value, not the sample pointer. The end/restart path already used the right pair; only key-on did not.

Fixed: one `ADPCM_ADDRESS_SHIFT = 8` for every start, end and limit; key-on reads `adpcm_b_regs[2..4]`;
and the end check runs when about to fetch a byte (ymfm's `m_curnibble == 0`), so the last byte's low
nibble still plays. Measured on the same 3000-frame coin+start run:

| | before | after |
|---|---|---|
| ADPCM-B key-on | `start=$0000 end=$ffff`, but keyed from SSG `$35` (offset `$6a`) | `start=$000000 end=$ffffff` |
| non-zero audio samples | 97,954 | **116,062** |
| rms | 324.6 | **335.8** |

Pinned by two tests (`adpcm_{a,b}_start_register_counts_256_byte_units`) that put a loud pattern at
offset 256 and key on with start register `1`: a `<< 1` decoder reads offset 2 (silence) and fails.

This does **not** by itself make the BGM audible: whether the driver ever *queues* a song is a separate,
game-side question (below). (That question was answered later: the ROM-bank-select fix in v0.2.17 —
`docs/AUDIO-EVENTS.md` §19 — is what makes the queued song actually play, so a 50 s run of the real
cartridge now has audio the whole way through.)

## What is still open

Updated after v0.2.17 (the bank-select fix) and a real MAME comparison; the older bullets this replaces
are kept in git history.

- **The BGM plays** — no longer "unheard". With real ROMs a 101 s / 135 s run has audio in every second
after the boot lead-in; the six FM channels walk valid banked-ROM song scripts during the match, and the
post-round song starts. See `docs/AUDIO-EVENTS.md` §19.
- **FM is driven** — the old "programmed only 149 times (`$0E20`)" is superseded: a run now shows
  ~8,700 FM register writes and ~770 FM key-ons, because the banked song pointers decode correctly.
- **MAME audio comparison (envelope level).** With the local MAME 0.289 (`games/mame`, `games/romsets`)
  and the same input curve (`scripts/mame-audio-compare.lua` / `/tmp` input script: coin@1150,
  start@1200, A every 30 frames, right every 180; 6,000 frames ≈ 101 s), both emulators match on the
  things that matter for "is the match silent": MAME also plays audio continuously from ~4 s, and both
  enter the match at ~frame 2040 (`$10A786` = `$18`; not sensitive to button-hold length).

  Freshly measured after the ADPCM and SSG ports: **r = 0.357 at zero lag**
  (`scripts/audio-envelope-compare.py`). **0.362 when both sides run the same ROM data** — our earlier
  runs fed our emulator the Arcade Archives repack and MAME the extracted `kof98.zip`, and those two
  sets ship *different* sample data (verified byte-wise), so the comparison was slightly
  apples-to-oranges; running ours from the extracted set too moves r by 0.005, i.e. the residue was
  never a ROM-data artefact. Both sides peak at the same place (MAME 23,778, ours 22,390 of
  32,767) and **neither clips**, so this is not a level/gain error — MAME's *density* is higher
  (RMS 3,157 vs 2,472) and it grows over the run (per-3 s RMS 2,700 → 5,200 at 78 s) while ours stays
  flat at ≈2,300–2,600. Per-source solo runs say all four generators are active throughout (FM goes
  quiet at 12–15 s and 33 s; ADPCM-B is silent for long stretches), so the residue is which sounds the
  driver asks for *and* when — not the synthesis, and not the LFO either (see below).

  The previous 0.43/0.46 figures in the entries below were measured **before** the SSG and ADPCM
  ports, so they are not comparable: the old ADPCM-B decoded one nibble per FM sample, i.e. at the wrong
  rate. r is an envelope-shape statistic, not a fidelity gate; the gate is the bit-exact harness below.
- **FM, SSG, ADPCM-A and ADPCM-B are now bit-exact against `ymfm`.** The reference harness
  (`scripts/ymfm_ref.cpp` + `examples/ym_seq.rs`) feeds the same register sequence to MAME's vendored
  `ymfm` and to this crate's `Ym2610`. After porting the operator core, the SSG engine + 2:9 resampler,
  both ADPCM engines, and the OPN's frequency write-pair latch (all below), a single keyed channel, a
  multi-channel FM sequence (alg 0/2/4/7, feedback), two SSG sequences, ADPCM-A (six channels, key-off,
  short segments) and ADPCM-B (four `delta-n` rates, looping, pan, level 0, reset, restart) all reproduce
  ymfm's raw output **sample-for-sample: 100 % identical, max abs diff 0** (FM/ADPCM on
  `data[0]/data[1]`, SSG on `data[2]`). All four generators *at once*, with mid-run register changes and
  key-offs, also match 24,000/24,000 — one command: `./scripts/ymfm-bit-exact.py --rom .roms-local/v1.bin`.
  The remaining difference in the full-game envelope is *not* any of the generators, and not the LFO
  (which is now modelled too): it is the ~150-frame boot-phase lag above.

## ADPCM-A and ADPCM-B: the resampling decoders

They are not the same algorithm, and the ADPCM-B one is not "one nibble per sample".

* **ADPCM-A** (`adpcm_a_engine`) is clocked when `env_counter & 3 == 0` — every third sample, because the
  envelope counter skips the value whose low two bits are 3 — and its 12-bit accumulator is *held*
  between clocks and output on every sample. The 12-bit accumulator wraps (`(acc + delta) & 0xfff`), the
  step index walks `s_steps[49]` via `s_step_inc`, and the end check compares only the low 20 bits
  (`((curaddress ^ end) & 0xfffff) == 0`) with an inclusive end address.
* **ADPCM-B** (`adpcm_b_channel`) is a *resampler*. `m_position` accumulates the 16-bit `delta-n`
  (`$19/$1A`); when it overflows 0x10000 it consumes one nibble; the output is a **linear interpolation**
  between `m_prev_output` and `m_output` at that fractional position,
  `(prev * ((pos ^ 0xffff) + 1) + cur * pos) >> 16`, then `* level >> (8 + rshift)` with `rshift = 1`
  (`>> 9`). It keeps its own byte buffer (`m_buffer`/`m_nibbles`, left-justified, at least three nibbles
  prefetched), scales the step by `s_step_scale = {57,57,57,57,77,102,128,153}/64` clamped to
  `[127, 24576]`, and drops the final three samples of a segment (`consume_nibbles(3)` on end-of-data).
  Playing one nibble per FM sample — which is what this crate did — is the wrong pitch and has none of
  the interpolation.
* ADPCM-B's control byte (`$10`) is modified by the chip: `data = (data | 0x20) & ~0x40` (external ROM
  mode forced on, recording forced off). Its status bits (EOS/BRDY/PLAYING) are mirrored into the
  ADPCM status port, which is how the driver knows a segment has finished.

## The OPN frequency write-pair latch (why register order matters)

`$A0-$AF` (and the upper bank's copies) are **latched pairs**, exactly as `ymfm_opn.cpp` implements:

```
if ((index & 0xf0) == 0xa0) {
    latch = 0xb8 | bitfield(index, 3);
    if (bitfield(index, 2)) m_regdata[latch] = data & 0x3f;   // $A4-$A6/$AC-$AE: latch only
    else { m_regdata[index] = data; m_regdata[index | 4] = m_regdata[latch]; }  // $A0-$A2/$A8-$AA
    return;
}
```

So an upper-half write does **not** reach the register: it only latches, and the pair is applied when the
matching lower-half byte lands. A driver that writes `$A0` *after* `$A4` keeps the previous block (four
or more octaves low). Storing the two bytes independently — which this crate did — is order-independent
and therefore wrong. The harness caught it: the same register bytes, written in the two orders, produced
*the same* output on our chip and *different* output on ymfm. Both orders now match ymfm.

## FM, SSG: the ymfm port (done) and the harness

`scripts/ymfm_ref.cpp` builds against MAME's vendored `ymfm` (`games/mame/3rdparty/ymfm`) and dumps the
chip's raw FM output for a register sequence; `examples/ym_seq.rs` feeds the **same** `w/g` sequence to
this crate's `Ym2610`. Sequence lines are `w <offset 0..3> <data>` (0/1 = low-bank address/data, 2/3 =
high bank) and `g <n>` (render `n` chip-rate samples); both chips use the identical `offset` convention.

```sh
c++ -O2 -std=c++17 -I games/mame/3rdparty/ymfm/src scripts/ymfm_ref.cpp \
    games/mame/3rdparty/ymfm/src/ymfm_opn.cpp games/mame/3rdparty/ymfm/src/ymfm_ssg.cpp \
    games/mame/3rdparty/ymfm/src/ymfm_adpcm.cpp -o /tmp/ymfm_ref
/tmp/ymfm_ref seq.txt ymfm.raw ssg.raw /path/to/v1.bin
cargo run --release --example ym_seq -- seq.txt ours.raw
```

The whole comparison is one command, and it is what actually gates the claim below:

```sh
./scripts/ymfm-bit-exact.py --rom .roms-local/v1.bin
# FM (ymfm data[0]/data[1]) … ADPCM-A … ADPCM-B … all four generators at once
# all generators bit-exact against ymfm
```

The port reproduced, item by item, from `ymfm_fm.ipp` / `ymfm_opn.h` / `ymfm_opn.cpp`:

1. **Waveform = log-sine, 4.8 fixed point.** `waveform(i) = abs_sin_attenuation(i) | (((i >> 9) & 1) << 15)`,
   with `abs_sin_attenuation` a 256-entry `s_sin_table` mirrored by inverting the low 8 bits when bit 8 is
   set (`S_SIN_TABLE` here).
2. **`compute_volume` in the log domain:** `attenuation_to_volume((wave & 0x7fff) + (env_attenuation << 2))`,
   negated when bit 15 is set; early-out when `env > EG_QUIET (0x380)`.
3. **Integer phase step** (`compute_phase_step`): `(fnum << block) >> 2` + detune, clamp `0x1ffff`,
   `* multiple >> 1`. With a non-zero PM sensitivity the step is *dynamic* — recomputed every sample from
   the LFO's raw PM value via `opn_lfo_pm_phase_adjustment` (the two-entry 4-bit shift table).
4. **Envelope** (`cache_operator_data` + `clock_envelope` + `envelope_attenuation`): keycode from `0xfe80`,
   detune from `s_detune_adjustment`, EG rates via `effective_rate`, the attack `(~env*inc)>>4`, and the
   `env_counter` skip so the EG clocks at 1/4 of the FM sample rate.
5. **Channel algorithm**: the 8 OPN algorithms route operator outputs through `s_algorithm_ops` with the
   packed `(op2in,op3in,op4in,op1out,op2out,op3out)` masks; operator-1 feedback from the previous two
   samples.
6. **Output**: `fm_channel_out(.., rshift = 1, clipmax = 32767)` then pan from `$B4`.

The port also corrected a real **pitch** bug: ymfm packs `block_freq = (($A4 & 0x3f) << 8) | $A0`, so
**fnum is 11 bits** (`$A4` bits 0-2) and **block is `$A4` bits 3-5** — not the datasheet's bits 2-4 / 0-1.
We had read the datasheet layout, which put every note 1-2 octaves high; the harness caught it (ymfm
`block_freq = 0x1269` where we computed `0x2269`). `fm_pitch_matches_the_opn_formula` now targets the
correct packing.

The harness also dumps **SSG** (ymfm `output.data[2]`); `cargo run --example ym_seq` with `KOF98_SSG_ONLY=1`
prints our `ssg_trace` value for the same samples. The SSG port (`ymfm_ssg.cpp` + `resample_2_9`): the three
tone counters, the 17-bit noise LFSR (`noise_state ^= (bit0 ^ bit3) << 17; >>= 1`), the envelope generator
with its shapes, the 32-entry `s_amplitudes` table, and the exact `resample_2_9` state machine (9 SSG
clocks per 2 output samples, divisor 9, `MixTo1` → `(s0+s1+s2)*2/27`). All bit-exact.

**LFO (PM/AM) is ported too** (`clock_noise_and_lfo` + `lfo_am_offset` + `opn_lfo_pm_phase_adjustment`):
7-bit AM at bit 8 of the counter (inverted on the first half period), signed 5-bit PM at bit 10 (reflected
by bit 13, negated by bit 14), the `{109,78,72,68,63,45,9,6}` rate dividers with the `0x101 - subcount`
off-by-one, `(1 << (am_sens ^ 3)) - 1` for the AM shift, and AM applied per operator only when `$60` bit 7
is set. One trap: with the LFO **disabled** ymfm holds `m_lfo_am` at `$3f`, not 0, so an AM-enabled
operator still gets that attenuation added.

**Still open for full-game parity, now measured rather than described:** see “The residue: a boot-phase
lag, measured” below. Every sound generator on the chip (FM, SSG, ADPCM-A, ADPCM-B) and the LFO are
bit-exact against ymfm.

## The residue: a boot-phase lag, measured

With the synthesis settled, the only thing left between this board and MAME on the sound side is *when*
the Z80 driver does its work. That is now quantified instead of hand-waved, and four explanations have
been eliminated by measurement:

| candidate | verdict |
|---|---|
| the Z80 clock is wrong | **no** — at frame 300 we have run 20,278,259 cycles, exactly `300 × 67,590` (4 MHz / 59.18 Hz) |
| the 68k side drifts | **no** — both emulators reach the match marker `$10A786 = $18` on the **same frame** (2012) |
| the timer period is wrong | **no** — the driver itself writes `$24=$00`, `$25=$51`, i.e. `(1024-1) * 72 = 73,656` clocks/tick (≈1.09 frames); we use its own rate |
| the command-port read swallows an NMI | **no** — making it clear only the latch does fix `nmi_taken` (0 → 7 within 450 frames, instead of by frame 2400) but moves neither the lag nor the match rate (90.33 % → 90.28 %); reverted |

What *is* true: the driver spends longer parked. Sampling PC per frame on both sides shows MAME in its
low main loop (`$013x-$015x`, `IFF1=1`) while ours sits at `$1A26` with interrupts disabled and then at
`$FFFD` — an address holding `C3 FF FD` (`JP $FFFD`), the driver's own self-jump wait trap (MAME's copy
of that byte is identical). The channel-structure initialiser that fills `$FD6C`/`$FD6E` (`0x1160`,
reached at `0x11E0`) runs **at frames 250-300 in MAME and 400-450 here** — a ~150-frame boot lag.

That lag explains the whole shape of the sound-RAM comparison (`scripts/mame-sndram-dump.lua` +
`scripts/sndram-compare.py`, aligned on `$10A786`):

| frame | identical bytes of the driver's 2 KiB |
|---|---|
| 300 (boot) | 82.57 % |
| 600 | 94.97 % |
| 1200 (attract) | **96.88 %** |
| 2100 (match) | 90.33 % |

At frame 300 the driver is simply ~150 frames behind; by frame 1200 it has caught up; a live match's
denser command stream widens it again. Dropping it below that needs an instruction-level Z80 trace on
both sides, and MAME's Lua can only sample the PC **once per frame** (`periodic_check` runs from
`video_frame_update`), so per-frame PC alignment is the finest granularity available without patching
MAME itself. The quantified statement above is where this stops on purpose.

## How to reproduce any of this

```sh
# numbers, without a window
portable-kof98 audio .roms-local --bios .roms-local/bios --frames 900 \
    --input /tmp/coin.txt --wav /tmp/out.wav     # prints counters + peak/rms/non-zero

# what the driver is doing
KOF98_YM_TRACE=1    # per-register writes that matter ($1C, $10, ADPCM level/pan, $27)
KOF98_SND_TRACE=1   # Z80 command/vector entries

# the app
KOF98_KEYLOG=1 KOF98_KEYTEST="19:10:300,20:12:300" open dist/macos/kof98-rust.app
# → "audio board peak N at T s" every ~2 s
```

## 11. The reference that settled the semantics (`kof98recomp` / `ymfm`)

`danilopaulinodasilva/kof98recomp` runs KOF '98 as native code on a C model of the board, and its
toolkit (`neogeorecomp`) is the closest thing to a second opinion on this hardware. Two files matter:

* `neogeorecomp/src/audio.c` — the Z80, the latches, and **its own** timer/status/IRQ model;
* `neogeorecomp/src/ym2610.cpp` — a thin wrapper over **ymfm** (the same BSD-3 code MAME vendors),
  `OPN_FIDELITY_MED`, mixed as `FM[0]+SSG` and `FM[1]+SSG` then clamped to 16 bits.

Everything below is from those two files plus `games/mame/3rdparty/ymfm/src/ymfm_opn.cpp` and
`ymfm_fm.ipp`/`ymfm_adpcm.cpp`/`ymfm_ssg.cpp`; each item was measured on this board afterwards.

### 11.1 Timers (the one that silenced the music)

| | value |
|---|---|
| timer A period | `(1024 - (($24 << 2) \| ($25 & 3))) * 24 * 6` **chip** clocks = `* 72` Z80 clocks |
| timer B period | `16 * (256 - $26) * 24 * 6` = `* 1152` Z80 clocks |
| load | bits 0/1; arms only on the **rise** of the bit, writing 0 **stops** the timer |
| enable | bits 2/3; the status bit is set only while the timer's IRQ is enabled |
| reset flag | bits 4/5 |
| bits 6/7 | CSM / multi-frequency — **not** load bits |

The model had `*4` / `*64` (18x too fast), so the driver was interrupted ~3000x/s and spent the run
polling `$27` (204,969 writes over 68 s where MAME does 175). After the fix: `$27` 9,949 writes, the
driver reaches its sequencer, `$28` carries `$F1` key-ons and FM becomes audible.

The IRQ is **level** (`int_pending = (status & 3) != 0` before each Z80 step), the status **busy bit
is always clear** in the reference, and the NMI is **edge**-triggered on the rise of
(enabled && command pending).

### 11.2 Key-on and channel layout

`$28` = bits 0-1 channel, bit 2 bank (0 → channels 1-3, 1 → channels 4-6), bits 4-7 operator mask;
bits 0-1 == 3 is not a channel. Channel 4 is reached through the **upper bank** (`$1A0`…), which the
renderer used to skip entirely (`for ch in 0..3` on a 4-channel chip).

### 11.3 Levels (why it clipped, then why it went quiet)

* FM: an operator is 14-bit (±8191) and a channel's four-operator sum is shifted right by one before
  panning (`m_fm.output(..., 1, 32767, ...)`); operators with `algorithm` 7 add.
* ADPCM-A: the per-channel level/pan registers **reset to `$DF`** (centred, loudest) and KOF '98 never
  writes them — only `$101 = $3F`, the global level. Both levels are attenuations:
  `vol = (instr ^ $1F) + (total ^ $3F)`, silent at `vol >= 63`,
  `value = ((int16(acc << 4) * (15 - (vol & 7))) >> (5 + (vol >> 3))) & ~3`.
* ADPCM-B: `(signal * level) >> 9` on the OPNB (`>> (8 + rshift)`, `rshift = 1`), and pan is bits 7/6
  of `$11` — pan 0 is silence.
* SSG: the 32-entry `s_amplitudes` table (0, 32, 78 … 16382) indexed by `volume*2 | 1`, gated by
  `(noise_disable | noise_state) & (tone_disable | tone_state)` from `$07` (its bits are **disable**
  flags, so a tone channel needs its noise bit set, e.g. `$07 = $38`).

### 11.4 Z80 side

* `OUT (C),r` puts **B** on the high address byte, exactly like `IN r,(C)`; sound-ROM bank selects read
  it. `IN A,(n)`/`OUT (n),A` put **A** there.
* Switching the Z80's ROM (BIOS SM1 ↔ cartridge M1) restarts the Z80 from its reset vector.

### 11.5 What is still not ymfm

**Superseded.** This section used to say that the FM here was a functional synth (sine table + dB
envelope) rather than ymfm's log-sine/exponential-attenuation core. That is no longer true: FM, SSG and
both ADPCM engines were subsequently ported from `ymfm_fm.ipp`/`ymfm_opn.*`/`ymfm_ssg.cpp`/
`ymfm_adpcm.cpp` and are now **bit-exact against ymfm sample for sample** (see “FM, SSG: the ymfm port”
and “ADPCM-A and ADPCM-B” above). Linking ymfm is still not an option for this crate (no dependencies,
`cargo build --offline`), so the port is the point; the harness (`scripts/ymfm_ref.cpp` +
`examples/ym_seq.rs`) is what makes it checkable instead of asserted.

What genuinely remains is the **boot-phase lag** measured above (~150 frames in when the Z80 driver
reaches its channel initialiser), not any part of the synthesis; a full-game WAV envelope therefore
correlates with MAME (r ≈ 0.36) rather than matching it. The LFO is implemented too — and measured, it
barely moves KOF '98 (r 0.357 → 0.342), because the game uses low PM/AM sensitivities.
