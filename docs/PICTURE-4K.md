# From 320×224 to 3840×2160

How an arcade raster becomes a 4K picture without looking like stretched pixel art, and why each
step is there. Every number below is produced by `src/upscale.rs`; `cargo test` checks the ones
that can be asserted.

---

## 1. What the arcade actually produced

The MVS video chip (LSPC2-A2) has a **320×224** visible raster at 59.19 Hz. KOF '98 draws into it
with two layers:

* **FIX** — a 40×32 plane of 8×8, 4-bit-per-pixel tiles. Always frontmost. Every piece of text,
  the life bars, the combo counter.
* **sprites** — 16×16 4bpp tiles grouped into rectangles of up to 4×4 tiles, with per-sprite
  position, horizontal/vertical flip, palette and per-axis zoom.

Palettes are **16 entries per bank, 5 bits per channel** (`0x0GBR`), so the hardware can show
32×32×32 = 32,768 colours. Two consequences that shape everything downstream:

1. The art is **indexed**, not RGB. A 4K pipeline must not blur across palette boundaries without
   knowing it, or a two-colour sprite outline turns into a four-colour halo.
2. Sprite and tile edges are **hard by construction**: pixel *n* is entirely one palette entry,
   pixel *n+1* entirely another. Any resampler will ring at those steps; the question is only
   whether the ringing is visible and whether it moves when the camera scrolls.

**Total information**: 320 × 224 = **71,680 pixels**.

## 2. What 4K asks for

3840 × 2160 = **8,294,400 pixels** — 115.7× more. Writing `P(x,y)` for the output and `S(u,v)` for
the source:

```
u = (x + 0.5) · 320/3840 − 0.5      v = (y + 0.5) · 224/2160 − 0.5
```

The `+0.5 / −0.5` is not cosmetic: it samples at *pixel centres*. Without it the whole picture
shifts half a pixel, which at 12× is six output pixels of drift and a permanently soft left edge.

`320/3840 = 1/12` and `224/2160 ≈ 0.1037`, so the horizontal magnification is exactly **12×** and
the vertical is **9.64×**. Any implementation that assumes a single integer scale is wrong
vertically — this is why the resampler is written in floating point from the start.

## 3. Why linear light is mandatory

sRGB is an encoding, not a quantity. The transfer function is:

```
linear = c/12.92                       for c ≤ 0.04045
linear = ((c + 0.055)/1.055)^2.4        otherwise
```

So sRGB byte 128 is **0.2159** of white, not 0.5. Three consequences:

* **Averaging bytes darkens.** The byte-average of black (0) and white (255) is 128, which is 22%
  of white — a visibly dark grey line where the eye expects a halfway edge. Bilinear and Lanczos
  do this on every edge.
* **Colour shifts.** Because the curve applies per channel, mixing red and green in sRGB produces a
  different hue than mixing them in light.
* **Banding.** Steps in a dark gradient are amplified by the curve, so quantising in sRGB and then
  displaying produces visible bands in shadows that the original art did not have.

`Gamma` in `src/upscale.rs` builds a 256-entry sRGB→linear table and a 4096-entry linear→sRGB
table. Resampling runs on `f32` linear values; only the final write goes back through the table.
The test `linear_light_midpoint_is_brighter_than_byte_average` asserts the ramp midpoint lands above
150 (it is 188) — the single number that separates this pipeline from a naive one.

## 4. The four filters

### 4.1 Nearest

```
S(floor(u), floor(v))
```

1:1 with the arcade. Every source pixel becomes a 12×10 block. This is the honest baseline: at 4K
it is exactly what the cabinet looked like, with no invented information.

### 4.2 Bilinear

Weights `(1−fx)(1−fy), fx(1−fy), (1−fx)fy, fx·fy` over the 2×2 neighbourhood, in linear light.
Cheap, and it removes the stair-stepping — but it is a low-pass filter, so one-pixel details (the
FIX layer's strokes, sprite outlines) lose about half their contrast.

### 4.3 Lanczos-3

A windowed sinc with a = 3:

```
L(x) = sinc(x) · sinc(x/3)        for |x| < 3, 0 otherwise
sinc(x) = sin(πx)/(πx)
```

Six taps per axis, normalised (the sum is 1 within 1e-4, asserted in
`lanczos_taps_are_normalised`). Applied separably: horizontal into a 3840×224 intermediate, then
vertical into 3840×2160. That is 6 + 6 = 12 multiply-adds per output pixel instead of 36.

Two properties matter for pixel art:

* **It reconstructs instead of smearing.** A hard edge becomes a short, symmetric ringing that
  reads as a crisp line rather than a gradient. Sprite outlines stay outlines.
* **It preserves dithering.** The original art uses ordered dithering in some backgrounds; a
  triangle filter averages that into flat colour, Lanczos keeps the pattern legible.

Ringing is real: a single white pixel on black will show faint negative lobes. At 12× that is
preferable to a 12-pixel grey smear, which is what bilinear produces.

### 4.4 Directional (edge-aware)

Four taps with bilinear geometry, but each tap is attenuated when it differs in luminance from the
neighbourhood mean:

```
w_k = bilinear_k · 1 / (1 + 64·|luma_k − mean_luma|)
```

Normalised, then applied in linear light. Along an edge, all four taps have similar luminance and
the weights collapse back to bilinear; across an edge, the far taps are suppressed and the
interpolation effectively runs along the contour. This is the cheap, honest cousin of
edge-directed / EASU-style upscalers: it keeps a sprite silhouette crisp at 12× without inventing
texture, and it does not require a gradient pass or a compute shader.

It is the default for gameplay, while `lanczos3` remains the reference for still comparisons.

## 5. Fitting 10:7 into 16:9

320/224 = **1.4286**; 3840/2160 = **1.7778**. Scaling to the full 16:9 frame would stretch every
character 24% wider. Instead:

```
height = 2160
width  = round(2160 · 320/224) = 3086
x      = (3840 − 3086)/2       = 377
```

So a 4K frame is **3086×2160 of picture plus 377-pixel bars on each side** — asserted in
`uhd_preset_is_4k_and_letterboxes_the_arcade_aspect`. Stretch and crop are available
(`--stretch`), but the default never distorts the art.

> **Why not just render at 4K?** The game's raster is fixed by the hardware; the LSPC has no
> concept of resolution. Upscaling is the only correct way to fill a 4K panel, which is exactly why
> the filter choice — not the render size — is the thing that decides how good it looks.

## 6. Cost

Measured on an Apple-silicon laptop, release build, single-threaded, including PNG encoding of the
3840×2160 result:

| Step | Time |
|---|---|
| 256×64 native → 4K `lanczos3`, with PNG write | ≈ 0.38 s |
| 320×320 native → 4K `lanczos3`, with PNG write | ≈ 0.38 s |
| 4K frame, resample only (no I/O) | tens of milliseconds |

The separable, table-driven design is why: the weight tables are computed once per axis
(3840 + 2160 entries), and the inner loop is a fixed 6-tap dot product per channel.

For a window presenter the same filters move to Metal/Vulkan/wgpu as fragment shaders and the CPU
path stays behind as the reference the shaders are tested against — the usual arrangement that
keeps a "looks right" claim checkable.

## 7. What is deliberately missing

* **No sharpening pass.** Unsharp masking on 12× block edges produces halos that are worse than the
  softness it removes.
* **No neural upscaling.** For indexed 320×224 art there is no ground truth for "what the artist
  would have drawn at 4K"; a network inventing detail changes the artwork.
* **No CRT simulation by default.** Scanlines and phosphor masks are a taste, not an upgrade. If
  they are added later they belong behind a flag, applied *after* the linear-light upscale.

## 8. Against MAME, pixel by pixel

The native 320×224 composition is compared against MAME's own screen dump, which is how the two bugs
below were found instead of argued about:

```sh
# MAME dumps the frames
./games/mame/mame kof98 -rompath games/romsets -video none -sound none -nothrottle -skip_gameinfo \
    -autoboot_script portable-kof98/scripts/mame-frame-dump.lua          # -> /tmp/mame_frames/f####.png
# we render the same frames
KOF98_SHOTS=1200 KOF98_SHOTS_DIR=/tmp/ours portable-kof98 audio .roms-local --bios .roms-local/bios \
    --frames 1201 --input /tmp/kof_curve.txt
./scripts/frame-compare.py /tmp/mame_frames/f1200.png /tmp/ours/f1200.png --search-shift 16
```

**Result on a static title frame: 71,105 / 71,680 pixels byte-identical (99.20 %).** Two findings got
it there, both real:

1. **The picture was 16 raster lines low.** The visible window is raster lines 16..239 of a 264-line
   field (`NEOGEO_VBEND` = `$10`), and the cartridge positions everything relative to it. Rendering
   from raster 0 shifted every layer down 16 lines. `render_frame` now samples raster
   `line + VBEND` for both layers (the FIX and sprite draw calls take the output row and the raster
   line separately, because after this they are not the same number).
2. **The palette was not the DAC.** `(2*code + 1) * 255 / 63` is 4-8 levels too bright on every
   channel and made code 0 `(4,4,4)`. MAME models the resistor ladder ({3900, 2200, 1000, 470, 220}
   ohms) and scales so full scale is 255, which gives the irregular steps `0, 8, 14, 22, 30, 38, …`
   and true black at 0. Ported as two 32-entry tables.

The remaining 575 pixels are exactly **rows 152-159, columns 96-207**: one FIX text band
(`PRESS 1P START`), and it turned out to be a bug in *this comparison harness*, not the emulator —
the script looked for `1 Player Start` in `:edge:joy:JOY1` when START lives on its own port
(`:edge:joy:START`), and `table.insert(t, nil)` fails silently, so MAME never got the start press.

### A second cartridge, and a perfect match

KOF '97 is a genuinely different data set (6 C-ROMs totalling 40 MiB instead of 8 x 8 MiB, different
stages, different palette use), and it is the case that exposed the sprite-assembly bug above. Running
the same comparison on its **character-select screen** — ~30 sprite portraits, FIX text (`MODE SELECT`,
`TIME`, `ADVANCED`) and the logo background, the densest composition in either game — gives
**71,680 / 71,680 pixels byte-identical (100.00 %)**, MAME f5240 against our f4840. Neighbouring frames
score 99.39 %, which is the animation phase.

So the video pipeline is not merely "close" on one game's title screen: on a second cartridge's
sprite- and text-heavy screen it is exact.

**Align on game state, not on frame number.** `$10A786` is the in-match marker and both runs walk the
same sequence (`00 -> 18 -> 1a`), with ours about 60 frames earlier. On the `BATTLE IN …` screen, region
by region:

| region | identical |
|---|---|
| left team panel (x 0-96) | **21,504 / 21,504 = 100.00 %** |
| middle (text + stage inset) | 18,498 / 28,672 = 64.52 % |
| right team panel (x 224-320) | 7,649 / 21,504 = 35.57 % |
| whole frame | 47,651 / 71,680 = 66.48 % |

The left panel is **byte-for-byte identical**: three character portraits, their frames, the surrounding
art. The differences are *content* — the two runs drew different opponents and stages (MAME `KOREA`,
ours `MID.EAST`), which changes the right-hand portraits and the stage inset. The renderer reproduces
exactly what the game asks it to.

**Do not read this as "frame *N* == frame *N*".** The two emulators do not advance through the
cartridge's attract and selection sequence at the same rate (at frame 2000 MAME is still on the title
while we are in the opening demo), and the opponent/stage draw is not reproducible between them.
`KOF98_NOINPUT=1` removes the input side of that (both play the same scripted attract demo), and on the
character-select screen the two then agree on everything except the *phase*. Sweeping all 17 consecutive
MAME frames around the best match (`KOF98_FRAMES=…`) gives **94.7 %** at the best pair, with 926 of 1120
8×8 cells exactly aligned and the rest preferring ±1 in *both* directions — offsets scattered both ways
mean the tiles differ (animation frame), not that anything is misplaced. Shifting by the measured
~60-frame boot offset does not help either (5.64 %), because the indices drift non-linearly and by frame
4500 the runs are on different screens. An in-play comparison therefore needs a **shared, forced game
state** (a poke both emulators apply), not a frame offset.

`KOF98_LAYERS=sprites|fix` isolates one layer when a difference needs attributing — the video twin of
`KOF98_AUDIO_SOLO` — and `KOF98_FIX_DUMP=1` prints the FIX tile map (codes decode as `$300 + ASCII`
for the cartridge's text).
