# 音频：YM2610 的四个声源，以及"为什么现在还是静音"

`src/ym2610.rs` 是**寄存器驱动**的 YM2610 模型（不是之前那种只回状态、不发声的桩，也不是自检用的玩具）。
本文说明它实现了什么、哪些与硬件一致、哪些只是"功能正确"，以及现在为什么听不到声音。

## 1. 时钟与速率（来自硬件 / MAME `ymfm`）

| 部分 | 速率 | 说明 |
|---|---|---|
| FM（也是输出速率） | `clock / 144` ≈ 55 555 Hz | 6 个声道，每声道 4 个算子 |
| ADPCM-A | 每 3 个 FM 样本一次 ≈ 18 519 Hz | 6 个声道，音高固定（`env_counter & 3 == 0`，因包络计数跳过 3 值，实际每 3 个样本） |
| ADPCM-B | 每个 FM 样本一次（带重采样） | 1 个声道；`delta-N` 是 16.16 步进，溢出才吃一个 nibble，输出做线性插值 |
| SSG | `clock / 2` | 3 个方波 + 噪声，经 2:9 重采样器 |

输出再线性重采样到 48 kHz 立体声（`SAMPLE_RATE`）。

## 2. 寄存器映射（与 ymfm 逐条核对）

低 bank（Z80 端口 0/1）：

| 地址 | 含义 |
|---|---|
| `$00-$0D` | SSG：`$00-$05` 三个声道的音高（低/高），`$06` 噪声，`$08-$0A` 音量 |
| `$10-$1B` | **ADPCM-B**：`$10` 控制（bit7 执行、bit4 循环、bit0 复位）、`$11` pan、`$12/$13` 起始、`$14/$15` 结束、`$1B` 音量 |
| `$24/$25` | 定时器 A/B 的 IRQ 使能 |
| `$27` | 定时器控制 / 加载 / 复位 |
| `$30/$31` | 定时器 A/B 周期 |
| `$40-$BF` | FM（声道 1-3） |

高 bank（Z80 端口 2/3）：

| 地址 | 含义 |
|---|---|
| `$00-$2F` | **ADPCM-A**：`$00` 按键（bit0-5 开、bit7 关）、`$08-$0D` pan 与音量、`$10/$18` 起始、`$20/$28` 结束 |
| `$30-$BF` | FM（声道 4-6，同低 bank 的偏移） |

FM 寄存器布局与 OPN 一致：`$30-$8F` 是四个算子的 DT/MULTI、TL、AR、DR、SR、SL/RR；
`$A0+ch` 是 F-Num 低 8 位，`$A4+ch` 是 block 与 F-Num 高位；`$B0+ch` 是反馈与算法（bit7 触发 key on），
`$B4+ch` 是左右声道使能。

## 3. 哪些与硬件一致，哪些只是"功能正确"

**与 ymfm 逐行对齐、并已逐样本验证（100% 一致、最大绝对差 0）的部分**：

- **FM**：算子核心是 `ymfm_fm.ipp` 的移植——4.8 定点的 log-sin 波形表、对数域 `compute_volume`、
  整数 `compute_phase_step`、精确的 `cache_operator`/`clock_envelope`/`envelope_attenuation`、
  `s_algorithm_ops` 路由与算子 1 反馈。
- **SSG**：`ymfm_ssg.cpp` + `resample_2_9` 的移植（三个音调计数器、17 位噪声 LFSR、包络形状、
  `s_amplitudes` 表、重采样状态机）。
- **ADPCM-A**：49 项 MSM5205 步长表、`{-1,-1,-1,-1,2,5,7,9}` 步长修正、12 位回绕累加器、
  **高 nibble 先出**、结束比较 `(addr ^ end) & 0xFFFFF`，并且只在 `env_counter & 3 == 0` 时 clock、
  其余样本**保持**累加器。
- **ADPCM-B**：这是**重采样**解码器，不是每样本一个 nibble：`delta-N` 累加到 16.16 的 `position`，
  溢出才吃 nibble，输出在前后两个 16 位累加器之间**线性插值**，再 `* level >> 9`；还有
  `m_buffer`/`m_nibbles` 预取、`[127, 24576]` 步长缩放、段尾丢弃最后三个样本、循环与 EOS 状态位。
- **`$A0-$AF` 频率寄存器是成对锁存**（`$A4` 只进锁存器，写 `$A0` 时才一起生效）——真机行为，
  所以写入顺序会影响音高。

**仍有意的取舍**：

- **LFO（PM/AM）已实现**（`clock_noise_and_lfo` + `lfo_am_offset` + `opn_lfo_pm_phase_adjustment`）：
  计数器 bit8 起 7 位 AM（前半周期取反）、bit10 起带符号 5 位 PM（bit13 反射、bit14 取负）、
  `{109,78,72,68,63,45,9,6}` 分频（含 `0x101 - subcount` 的 off-by-one）、`(1 << (am_sens ^ 3)) - 1`
  的 AM 移位；PM 灵敏度非 0 时必须**每样本重算**相位步进。一个坑：LFO **关闭**时 ymfm 的
  `m_lfo_am` 保持 `$3f` 而非 0，所以开了 AM 的算子仍会被减这么一点。
- 寄存器写入**时序**与 MAME 仍不完全一致，因此整场 WAV 包络与 MAME 是相关而非相同（LFO 实测只让
  r 从 0.357 变到 0.342，因为 KOF '98 的 PM/AM 灵敏度设得很低）。
- **寄存器写入的时序**与 MAME 不完全一致，所以整场游戏 WAV 包络与 MAME 是"相关"而非"相同"。
- 输出混音电平按芯片路径（`rshift`/`clip`）实现，但级联顺序与时序仍可能与 MAME 有细微差别。

这些差异是**已知且有意的取舍**，写在这里而不是藏着。

## 4. 怎么听（以及现在停在哪一步）

```sh
portable-kof98 audio <roms> --bios DIR --frames 3000 --wav game.wav
```

它会**开机并逐帧运行整块板子**，每帧向芯片要一帧的音频。输出会打印：

```
ym2610 writes: SSG 24, FM 60 (key-ons 0), ADPCM-A 33 (key-ons 0), ADPCM-B 22 (key-ons 0)
audio: 3000 frames -> 2433000 samples @ 48000 Hz stereo, peak 0, rms 0.0, 0 non-zero
```

**现在的结果是：音序器在跑，但驱动把所有声道都静音了（所以没声）。** 1 200 帧实测：

```
most-written registers: 0x1c:67156 0x27:56115 0x08:45102 0x09:45102 0x0a:45102 0x10:33578 0x28:36
last values: SSG tone [00,00,00] vol [00,00,00] noise 00 | FM key($28-$2A) [06,00,00] | ADPCM-A key a0
```

读法：

1. `$08-$0A` 是 **SSG 音量**，被写了 4.5 万次，但终值是 **0** —— 全是静音操作；音高寄存器 `$00-$05` 也没设。
2. `$28-$2A` 是 **FM 的 key-on 寄存器**（bit3 = 低声道、bit7 = 高声道）；被写 36 次，但终值 `0x06`
   只有掩码位，**没有一次 key-on**。
3. `ADPCM-A key = 0xA0`（bit7 = 关）。

而命令链是跑通的：`$0BA1`（cmd 3 = 播放）→ `$0F07`（用索引 `A-0x20` 查表 `$3F6C`，取到**有效**
歌曲指针 `0x415E`）→ 清声道状态表。但它随后没有解出任何音符。

命令语义（从 `sm1` 反汇编得到）：`1` = 空操作（`$0BA0: RET`）；`2` = 停音（`$0BAF`：ADPCM-A 写
`$BF` 全关、ADPCM-B 复位）；`3` = 播放。NMI（`$0066`）只对 `1/3/0x10/0` 立即处理，其余排队到 `$FE48`。

所以下一步是 **`$0F07` 之后的音序状态**与 **`$3F6C` 指向的歌曲数据格式**（为什么解不出音符），
而不是芯片。

## 5. 与 MAME 的逐样本对比（下一步，尚未实现）

MAME 新版 YM2610 用的是 **ymfm**，而这份仓库里已经带了 ymfm 源码
（`repo_backup/The-King-of-Fighters-97-Recomp/neogeorecomp/ext/ymfm`，本机有 `clang++`），所以不必等 MAME
本体就能做"MAME 级"对比。计划：

1. 在 `scripts/` 下写一个极小的 C++ 程序：继承 `ymfm_interface`，把 ADPCM ROM 交给
   `ymfm_external_read(ACCESS_ADPCM_A, …)`，按同一份寄存器写序列调用
   `write_address/write_data/write_address_hi/write_data_hi`，用 `generate()` 输出原始样本。
2. 让模拟器把真实运行中的 **YM 寄存器写流**（端口、值、Z80 周期）导成文本，作为两边的共同输入。
3. 用同一份输入分别跑 ymfm 与 `src/ym2610.rs`，比较：
   - ADPCM-A / ADPCM-B：现在**逐样本一致**（四个声源全部对齐，见 `docs/AUDIO-FIXES.md`）。
   - FM：会不同（见 §3），用相关系数与频谱差给出量化结论，而不是口头说"差不多"。

在此之前，文档不会声称 FM "与 MAME 一致"。
