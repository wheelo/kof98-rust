# portable-kof98

> **English: [`README.md`](README.md)** ・ 中文（本文件）

> **用 Rust 从零实现的 Neo Geo MVS 板级模型，配一条 macOS / iOS 原生的 4K 呈现管线。**
> 仓库不含任何游戏数据：卡带 ROM 与系统 ROM（BIOS）都需要你自己提供。

**《拳皇'98》用 Rust 重写，并把 320×224 的街机光栅带到 4K 画面。**

这是一个从零重写的 Neo Geo 板级实现：68000 解释器、MVS 内存映射、LSPC 视频芯片、YM2610 采样播放，
以及一条专职于「把 71,680 个街机像素变成 8,294,400 个现代像素、同时不把像素画糊掉」的呈现管线。

零依赖、无 C 代码、无构建脚本：干净机器上 `cargo build --offline` 即可；每一行接触 ROM 数据或像素的
代码都在本仓库里。

| 想了解 | 去哪看 |
|---|---|
| 快速构建与使用 | 下面的 [构建与使用](#构建与使用) |
| 需要 ROM / BIOS 吗（怎么做） | [`docs/ROMS-AND-BIOS.md`](docs/ROMS-AND-BIOS.md) |
| 代码分层、一帧的数据流、C ABI | [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) |
| 价值 / 定位 / 与 MAME、FBNeo、ACA 的对比 | [`docs/VALUE.md`](docs/VALUE.md) |
| BIOS 启动逐阶段说明 | [`docs/BIOS-BOOT.md`](docs/BIOS-BOOT.md) |
| 4K 管线细节 | [`docs/PICTURE-4K.md`](docs/PICTURE-4K.md) |
| 音频（YM2610）现状 | [`docs/AUDIO.md`](docs/AUDIO.md) |
| HD 图集（替换美术资产） | [`docs/HD-ATLAS.md`](docs/HD-ATLAS.md) |
| 拆成两个 GitHub 仓库并推送 | [`docs/PUBLISHING.md`](docs/PUBLISHING.md) |
| GitHub 仓库设置清单 | [`docs/GITHUB-SETUP.md`](docs/GITHUB-SETUP.md) |
| 变更记录 | [`CHANGELOG.md`](CHANGELOG.md) |
| 贡献指南（不改游戏数据、证据要求） | [`CONTRIBUTING.md`](CONTRIBUTING.md) |

> **状态：可用的地基，不是完成的模拟器。** 板子、CPU 与整条 4K 管线都是真的、有单测；
> 距离「可玩」还缺什么，在 [状态](#状态) 里如实列出。这里不会把没做到的说成已实现。

![最邻近（左）与 Lanczos-3（右），4× 放大](docs/compare-nearest-vs-lanczos3.png)

---

## 画面：一台街机是怎么变成 4K 的

街机画面是 **320×224**。这不是原画的缺陷，而是 LSPC 的输出光栅；但在 65 寸 4K 屏上，如果只是简单
放大，每个源像素会变成 **12×9.6** 的方块，看起来就像把像素画当墙纸拉满一面墙。

把这件事做成现代画面，靠的是按顺序的四步。完整推导（采样数学与滤波核）在
[`docs/PICTURE-4K.md`](docs/PICTURE-4K.md)。

1. **原生画面严格按硬件生成。** `src/video.rs` 从 VRAM、调色板和卡带 tile ROM 渲染 320×224。
   渲染层完全不知道 4K 的存在：不滤波、不缩放、没有任何「HD」。这很重要，因为下游每一个画质决策
   从此都有了评判基准，而且同一张画面可以原样拿到 1080p、4K 或 720p 掌机上，不必改动游戏画的图形。

2. **在线性光空间重采样。** 这是「好放大」与「洗白发灰的放大」之间最大的差别。sRGB 字节不是光：
   128 大约是白色的 **21%**，而不是 50%。直接对字节插值会让每条边缘变暗、每个渐变偏色。
   `src/upscale.rs` 先 sRGB → 线性、在线性空间重采样、再转回，所以黑到白的渐变在视觉上是均匀的
   （中点落在 sRGB **188**，正是眼睛的预期）。

3. **滤波核是为像素画挑的，不是为照片挑的。** 一共四种：

   | 滤镜 | 核 | 用途 |
   |---|---|---|
   | `nearest` | 盒式 | 街机原味；其他滤镜的评判基准 |
   | `bilinear` | 三角，2×2 | 便宜的平滑；保留颜色、柔化轮廓 |
   | `lanczos3` | 窗化 sinc，6×6，可分离 | 参考级重采样；既保住精灵边缘**也**保住原始抖动 |
   | `directional` | 4 抽头，边缘感知 | 沿边缘插值而非跨边缘，所以 1 像素宽的 HUD 线条仍是线条 |

   Lanczos-3 可分离且查表：每个输出列/行的权重只算一次，所以一整帧 3840×2160 只需几百毫秒，
   而不是几分钟。

4. **4K 意味着 3840×2160，且保持街机比例。** 320×224 是 10:7；硬拉成 16:9 会让每个角色宽 23%。
   `Scaling::destination_rect` 改用 letterbox：满 2160 行、两侧黑边，并保留裁剪或拉伸的选项。
   默认永不扭曲游戏自己的美术。

下图是卡带自带的 FIX（文字）图块，从 `s1.bin` 读出后用 Lanczos-3 放大 —— 用来验证 ROM 解码与
4K 路径是一致的：

![卡带 FIX 图块，512 张](docs/fix-tiles.png)

### 这**不是**什么

它不是「AI 放大」，也不是凭空造细节的着色器。KOF '98 的美术本来就是按正确的形状画的；4K 管线的
任务是忠实地重现这些形状，不带锯齿、色带和色度偏移。在 320×224 的精灵上做锐化或幻觉细节会毁掉
原味，本项目刻意不做。

基于同样的经典滤镜做**逐精灵**放大今天已经可用（`tiles --sprites`）。神经网络/AI 精灵管线作为
**可选、离线**的一步写进了技术文档（`games/kof/ACA-NEOGEO-Mac-native-port.md` 第 12 节）：
它只对每个 16×16 的 C-ROM 图块做一次超分，保留原始精灵表与动画帧，且在启用前需要逐帧人工审核。
默认关闭，对参考路径零影响。

---

## 状态

| 部件 | 状态 | 说明 |
|---|---|---|
| ROM 集加载 + CRC-32 报告 | **可用** | MAME `kof98` 布局与 Arcade Archives 重打包（`p1.bin` 等） |
| 68000 解释器 | **可用；长时段游玩中未见缺口** | 算术/逻辑/MOVE/移位/分支/JSR/RTS/MOVEM/LEA/PEA/TRAP/STOP；未实现的指令**会报出来**，绝不猜。一次 20,000 帧的脚本化运行（投币、开始、约 5.6 分钟带周期按键的游玩）结束时：**零未实现指令、零未映射访问**，Z80 `last_error` 为空，四个声源全部在工作 |
| MVS 内存映射、分页、调色板、VRAM | **可用** | P1/P2 窗口、工作 RAM、调色板 RAM、LSPC 寄存器 |
| LSPC FIX 层 | **可用** | 8×8 4bpp 图块、调色板 bank |
| LSPC 精灵 | **可用，已按硬件校验** | 16×16 图块、4×4 矩形、翻转、缩放。C-ROM 字节序（右半在前，平面顺序 `p[3],p[1],p[2],p[0]`）取自同芯片的一份可运行 C 实现，并逐像素交叉核对：**真实精灵 ROM 的 4,096 个图块共 1,048,576 像素，两套独立解码器，零分歧** |
| 4K 上采样（4 滤镜，线性光） | **可用** | 对尺寸、端点、gamma、权重归一化有单测 |
| YM2610（SSG / FM / ADPCM-A / ADPCM-B） | **与 `ymfm` 逐样本 bit-exact，可用** | `src/ym2610.rs`：MAME 自带 `ymfm` 的忠实移植 —— 4 算子 FM（6 通道、8 算法、log-sine/exp 衰减表、ADSR、TL、反馈、detune/multiple、**LFO PM/AM**）、SSG（音调/噪声/包络 + 2:9 重采样器）、与两个 ADPCM 引擎（ADPCM-A 6 通道；ADPCM-B 是**重采样**解码器，独立音高/上限/循环）。`portable-kof98 audio` 渲染板子真实产出的声音，对局 BGM 能放 |
| 各声源与 `ymfm` 的比对 | **实测：100% 一致** | `scripts/ymfm-bit-exact.py` 把同一份寄存器序列同时喂给 MAME 自带的 `ymfm` 与本 crate，并逐样本比较原始数据：FM（`$A0`/`$A4` 两种写入顺序）、LFO（PM、AM、两者、以及 LFO 关闭的边界）、SSG、ADPCM-A、ADPCM-B（四档 `delta-n`、循环、pan、音量 0、复位、重启）与四者同时发声 —— **最大绝对差 0**。不一致的是与 MAME 的寄存器*时序*，所以整场 WAV 包络只是相关（r ≈ 0.36） |
| 角色调色板 | **从卡带读取** | `src/palettes.rs`：14 个 KOF '98 / 8 个 KOF '97 调色板地址取自本项目参考笔记里的社区调色板表，并**与 ROM 字节核对** —— KYO 的 15 个字逐字节一致，其余 13 个检查了首字合理且非全黑。因此颜色在构造上就是校准过的；运行期由游戏自己从 `P2` 写调色板 RAM |
| 崩溃 / 诊断日志 | **可用** | `KOF98_LOG`（app 设在 `Application Support/kof98-rust/log.txt`）；panic 会被捕获并附 backtrace，第一条「板子为何空闲」的原因只记录一次 |
| 运行游戏 | **BIOS 完整启动；投币 + 开始能打到真实对局** | 加密的 P ROM 先解密（`decrypt_kof98`），再加上一长串模拟 bug 的修复，所以配一份真正的 `sp-s2.sp1`，BIOS 能通过**全部**自检、校验头部并**跳进卡带**。板子有了**看门狗**之后反盗版检查也过了（延时循环里复位一次，`$D00100` 保持 0）。卡带随后跑自己的 **attract 模式**（FIX 文字、头像、KOF logo 精灵）；投币 + 开始可进 MODE / 选人 / 排序，然后进入**真实对局**（`$10A786` 非 0、回合计时从 59 走到 23、血条与音效都在）。最后这一步靠的是 v0.2.0 修掉的 `BTST Dn,Dm` 解码错误（见下文 2026-12-07 的说明）。**对局 BGM 现在也能放了**：v0.2.17 的分页选择修复（`docs/AUDIO-EVENTS.md` §19）终结了「所有 `$8000-$FFFF` 窗口都从偏移 0 读」的问题，歌谱指针表得以正确解码，六个 FM 声道会在整场对局和赛后曲中发声（实测：101 秒运行全程有声，而不只是前 24 秒）。仍未完成：与 MAME 的寄存器时序（我们的混音平均更轻，不是增益问题——每个声源都逐样本精确，见 `docs/AUDIO-FIXES.md`），以及画面比对中剩下的内容差异（`docs/PICTURE-4K.md` §8：静态标题帧与 MAME **99.20% 逐字节相同**；残余是一行我们没画的 FIX 文字，加上两个模拟器在片头序列上的推进速度不同）。本仓库不含任何游戏数据或 BIOS |
| GPU 呈现层（Metal） | **可用** | `gpu/filters.metal`，四种滤镜全为着色器；`app/macos` 可构建可跑，两张卡带都行，连续 20–90 秒运行无崩溃 |
| GPU 呈现层（wgpu/WGSL） | **下一步** | 着色器按 1:1 映射到 WGSL 编写；CPU 路径是它们的比对基准 |
| iOS 呈现层 | **已构建，需自行签名** | `app/ios`（UIKit + CAMetalLayer + 120 Hz display link + 触屏摇杆） |

ROM 集**不包含**、也永远不会包含。`verify` 会打印每一部分的尺寸与 CRC-32，这样你在不附带数据的前提下
也能说明自己跑的是哪张卡带。

**ROM 是什么、为什么必须有。** 这里的 ROM 指卡带自身的数据镜像 —— 程序（`P1`/`P2`）、精灵
（`C1..C8`）、FIX 文字图块（`S1`）、ADPCM 采样（`V1..V4`）、Z80 声音程序（`M1`）—— 外加系统 ROM
（BIOS）。本项目不是把游戏重画一遍，而是一台 MVS 板子的 Rust 模型，**执行你自己的卡带**：解码真实
指令、图块、调色板与采样都需要真实的字节。`.roms-local/` 是被 git 忽略的私有缓存
（`p1.bin` = P1+P2、`c1.bin`、`s1.bin`、`v1.bin`、`m1.bin`），供单测与离线工具使用；运行期请用
`--roms` / `KOF98_ROMS` / app 的 `Application Support` 目录指向**你自己**的目录。

**有 ROM 就保证 4K 画面吗？** 解码与放大是保证的：一份**匹配**的集合（尺寸/CRC 校验通过）会被解码成
真实的 320×224 帧，并确定性地在线性光里放大到 3840×2160。而且合成的帧是真实内容：投币 + 开始能进入真实对局，
`KOF98_SHOTS` 会把这些帧渲染出来，并与 MAME 逐像素比对（`scripts/frame-compare.py`）：标题帧
**99.20% 逐字节相同**，`BATTLE IN` 左侧面板 **100%**。见 `docs/PICTURE-4K.md` §8 与
`games/kof/BIOS-BOOT.md` 的完整启动流程。

## 4K @ 120 fps：是量出来的，不是声称的

`portable-kof98 bench` 用真实卡带素材渲染 3840×2160 并报告帧时间。14 核 Apple silicon 笔记本、release
构建、**CPU 参考路径**（14 个 worker）：

| 滤镜 | 4K 单帧 | fps | 占 8.33 ms 一帧的比例 |
|---|---|---|---|
| `nearest` | 2.3 ms | ≈440 | 27% |
| `bilinear` | 5.1 ms | ≈195 | 62% |
| `lanczos3` | 7.6 ms | ≈132 | 91% |
| `directional` | 7.0 ms | ≈143 | 84% |

四种滤镜**不用 GPU** 就都能守住 **4K120**；1080p 下同样四种分别是 1656 / 691 / 435 / 501 fps。

两张卡带各自用其 MAME 集合跑 `selftest --require-4k120`（两边都是 28/28）：

| 滤镜 | KOF '98（中位） | KOF '97（中位） |
|---|---|---|
| `nearest` | 2.3 ms / 440 fps | 2.28 ms / 439 fps |
| `bilinear` | 5.1 ms / 195 fps | 5.21 ms / 192 fps |
| `lanczos3` | 7.6 ms / 132 fps | 7.35 ms / 136 fps |
| `directional` | 7.0 ms / 143 fps | 7.06 ms / 142 fps |

GPU 呈现层用 Metal 着色器跑同样四种滤镜，余量更大。复现：

```sh
portable-kof98 bench . --frames 120                 # 4K，全部滤镜
portable-kof98 bench . --frames 120 --threads 1     # 单核（用于估算扩展性）
portable-kof98 selftest . --report report/          # 24 项：ROM、音频、4K 几何
portable-kof98 selftest . --require-4k120           # 28 项：再加四条帧预算门禁
```

## 按键

键盘默认值沿用 ACA 版街机面板的布局。可在 **Settings…（⌘,）** 里重绑；下列组合键/别名是固定的。

| 键 | 动作 | MVS |
|---|---|---|
| `W` `A` `S` `D` | 上 / 左 / 下 / 右 | 摇杆 |
| `U` `I` `O` `P` | A / B / C / D | 轻拳 / 轻脚 / 重拳 / 重脚 |
| `8` | A+B+C | （固定组合） |
| `9` | A+B+C+D | （固定组合） |
| `2` | 投币 | 加分 |
| `3` | 开始 | 1P 开始 |
| `4` | **打开设置** | — |
| `5` | **关闭设置** | — |
| `=`（及小键盘 `+`） | 菜单 + | 前端「+」 |
| `-`（及小键盘 `-`、`Esc`） | 菜单 − | 前端「−」/ 选项 |
| `1` | **显示 / 隐藏信息面板** | — |

`1` 面板是 Metal 层之上的半透明 AppKit 覆盖层：FPS（板子速率 59.19 Hz）、画布尺寸、滤镜、运行速度、
帧数与快捷键表。隐藏时零开销，也不需要 GPU 工作。`KOF98_HUD=1` 启动即显示；`KOF98_SHOT_UI=<png>`
用 AppKit 把窗口视图树（含面板）写成 PNG，不需要录屏权限 —— 面板就是这样被检查的。

**手柄**：macOS 通过 GameController 暴露的任何手柄都可用 —— Switch Pro Controller、Joy-Con、
Xbox / DualSense、MFi。d-pad 或左摇杆（过半即算）→ 方向，A/B/X/Y → A/B/C/D，Menu（Switch `+`）→
前端 `+`，Options（Switch `-`）→ 前端 `−`，L1/R1 → 投币/开始，Home → 投币+开始。启动时自动开始无线发现。

## 应用：`kof98-rust`（macOS 与 iOS）

```sh
app/macos/build.sh          # -> dist/macos/kof98-rust.app
```

这个 app 不含游戏数据；用 `KOF98_ROMS`、第一个命令行参数，或把文件放进
`~/Library/Application Support/kof98-rust/roms` 指定你自己的 ROM 集。

设置文件 `~/Library/Application Support/kof98-rust/config.json` 是**带版本号**的
（`{"version": 2, "bindings": {…}, "filter": 2, "linear_light": true}`）。旧版本 app 写下的文件会被
**忽略并重写**，所以升级后不会出现「键全死了」—— 这曾是真 bug：存档里的旧绑定覆盖了新默认值，
导致 `2`（投币）/`3`（开始）无反应。

## 测试纪律

- `cargo test --offline` —— 105 项，覆盖 CPU 标志位、BCD、MOVEM、精灵布局（在真实 ROM 上逐像素对
  另一套解码器）、FIX 布局、调色板写入时机、看门狗、日历、按键位（投币/开始/select 必须出现在
  `$320001`/`$380001`）等。
- `selftest` —— 24 项正确性检查；加 `--require-4k120` 后 28 项，含四条帧预算门禁。
- 每个修过的 bug 都写了「错在哪、怎么发现的」（见下文的启动记录）。

### 在一台忙碌机器上读 4K120 门禁

`selftest --require-4k120` 的阈值按「最差帧」定。跑门禁时别同时编译或录屏，否则 `lanczos3` 的 91%
占用会被别人抢走而偶发失败 —— 这是测量噪声，不是管线回归。

## 没有系统 ROM 时 app 显示什么

板子无法执行卡带：窗口显示**卡带美术预览**（用卡带自己的 FIX/精灵素材与真实调色板拼出来的画面）
加上与游戏无关的**音频自检**旋律，标题栏与日志写明原因（`kof98_idle_reason`）。这样「没有 BIOS」
是一个可解释的状态，而不是一块黑屏。

## 真实 MAME 集合可直接使用

`<roms>` 目录可以是两种布局之一：

* **MAME `kof98`**：`242-p1.p1`、`242-p2.sp2`、`242-s1.s1`、`242-m1.m1`、`242-v1.v1` … `242-v4.v4`、
  `242-c1.c1` … `242-c8.c8`
* **Arcade Archives 重打包**：`p1.bin`（P1+P2）、`m1.bin`、`s1.bin`、`v1.bin`（V1…V4）、
  `c1.bin`（C1…C8）

## 启动真机板：你自己的系统 ROM

```sh
# 一个解开的 neogeo.zip 目录，或单个 BIOS 镜像
portable-kof98 run /path/to/kof98 --bios /path/to/neogeo --instructions 5000000

# app：KOF98_BIOS=<目录|文件>，或 ROM 旁的 bios/ 目录
KOF98_BIOS=/path/to/neogeo dist/macos/kof98-rust.app/Contents/MacOS/kof98-rust /path/to/kof98
```

加载器会找 `sp-s2.sp1`、`sp-s1.sp1`、`sp-e.sp1`、`sp-u2.sp1`、`bios.bin`、`neogeo.bin`，以及
`sfix.sfix`（文字 ROM）、`sm1.sm1`（声音程序）、`000-lo.lo`（精灵纵向缩放表）。

### MVS 内存映射（本实现的写法）

| 范围 | 内容 |
|---|---|
| `$000000-$1FFFFF` | 卡带固定窗 + 分页窗（`$2FFFF0` 选择 1 MiB 页） |
| `$100000-$10FFFF` | 工作 RAM（64 KiB） |
| `$200000-$2FFFFF` | 卡带分页区 |
| `$300000` | 看门狗（写任意值即踢） |
| `$320000` | Z80 命令/应答锁存、`status_a`（投币） |
| `$380000` | `status_b`（开始/select、MVS 位）、日历位敲 |
| `$3A0000` | 系统锁存 `(addr>>1)&7`：SWPBIOS/SWPROM、BRDFIX、SRAMLOCK、PALBANK |
| `$3C0000-$3DFFFF` | LSPC 寄存器窗口（MAME `mirror(0x01fff8)`） |
| `$400000-$401FFF` | 调色板 RAM（两个 bank，由锁存位选） |
| `$C00000-$CFFFFF` | 系统 ROM（每 128 KiB 镜像） |
| `$D00000-$DFFFFF` | 备份 RAM（64 KiB 镜像） |

### BIOS 现在能走到哪（摘要）

加密 P ROM 先解密；配真 `sp-s2.sp1` 后 BIOS 依次跑工作 RAM 测试、备份 RAM 与两块色 RAM 测试、
VRAM 测试、清 FIX 平面并写启动文字，然后交给卡带。反盗版检查靠**看门狗**通过。

完整的逐条修复记录（每条都带地址/寄存器证据，例如 `ORI #imm,SR` 少解析两字节会死锁、
`MOVEM` 方向位错会把返回地址写进栈、`$300001` DIP 读到开总线会进 SETUP 菜单、`$3C0006` 两侧语义、
调色板 bank 极性、`$3C0000-$3DFFFF` 镜像、`capi` 里 `unmapped` 粘住导致画面冻结等）见
[`README.md`](README.md) 的 "How far the real BIOS gets today" 一节，以及
[`docs/BIOS-BOOT.md`](docs/BIOS-BOOT.md)。

## 诊断画面：`KOF98_SHOT`

一块一直黑的窗口不会告诉你*为什么*。所以 macOS app 有一个不需要录屏权限的截图：

```sh
KOF98_SHOT=/tmp/frame.png dist/macos/kof98-rust.app/Contents/MacOS/kof98-rust /path/to/roms
```

它通过**窗口用的同一个编码器**渲染一帧到离屏纹理，读回（先 `synchronizeResource` —— 不然读到的是
陈旧的零）并写成 PNG。`KOF98_FILTER=0..3` 选择滤镜，这就是命令行对比四种滤镜的方式。

### 这个工具抓出的三个 bug，它们都表现为「黑窗口」

1. **Metal 层从未被合成。** `view.layer = [CAMetalLayer layer]` 再加 `wantsLayer = YES` 不行：
   AppKit 会自己建 `NSViewBackingLayer`，手工的层不是被显示的那个 —— 每帧都画进没人合成的层。
   改为把 `CAMetalLayer` 作为视图 backing layer 的**子层**。
2. **device 是 nil**，因为赋值时 `view.layer` 还是 nil，着色器库加载失败、渲染器根本没建起来。
   现在 app 会带着明确信息拒绝启动，而不是显示一个空窗口。
3. **「板子空闲吗」的判据把近黑当成了已绘制。** 调色板仍为零时每个像素都是 DAC 黑 `(4,4,4)` ——
   *非零*，于是按字节计数的启发式认为板子画了东西，卡带美术兜底永远不触发。现在直接问板子：
   「VRAM 被写过吗？」

## Windows

`app/windows/` 与 macOS 宿主同样的分层：Win32 + Direct3D 11，四种滤镜为 HLSL
（`gpu/filters.hlsl`，运行期编译，不需要着色器工具链），同样的按键（`1..4` 滤镜、`L` 线性光、
`F5..F8` 运行速度）与同样的日志位置。

```powershell
powershell -ExecutionPolicy Bypass -File app\windows\build.ps1 -Roms C:\path\to\kof98
# -> dist\windows\kof98-rust\kof98-rust.exe  （filters.hlsl 放在旁边）
```

**状态：已提供，尚未编译。** 本仓库在 macOS 上编写、没有 Windows 工具链，所以 `presenter.c` 与脚本
没有构建过。已知的差距：**Windows 上音频输出还没接**（WASAPI）；Rust 侧已经能产出采样
（`kof98_audio_selftest`），剩下的只是播放循环。其他一切 —— 4K GPU 放大、滤镜、速度、日志、
空闲画面 —— 都与 macOS 一致。

## 文档

* [`docs/PICTURE-4K.md`](docs/PICTURE-4K.md) —— 320×224 → 4K 管线细节。
* [`docs/HD-ATLAS.md`](docs/HD-ATLAS.md) —— **L3**：用更高分辨率的索引图替换卡带图块、`HDT1` 容器、
  输入脚本格式、逐帧审核清单。
* [`docs/AUDIO.md`](docs/AUDIO.md) —— YM2610 模型：寄存器映射，以及四个声源 + LFO 现在为何与 `ymfm`
  **逐样本一致**（`scripts/ymfm-bit-exact.py`）。
* [`docs/neogeo-colors-animation-shaders.md`](docs/neogeo-colors-animation-shaders.md) —— **Neo Geo 颜色**
  （真实 DAC 格式，不是 5:5:4）、**角色动画**（逐帧精灵表、SCB1–4、sticky、缩放表、调色板技巧）、
  **着色器设计**。
* [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) / [`docs/VALUE.md`](docs/VALUE.md) /
  [`docs/ROMS-AND-BIOS.md`](docs/ROMS-AND-BIOS.md) —— 架构、价值定位、ROM/BIOS 说明。

## 构建与使用

```sh
cargo build --release --offline          # CLI
cargo test --offline                     # 单测
app/macos/build.sh                       # macOS app（dist/macos/kof98-rust.app）

# 描述这套 ROM（每一部分的尺寸与 CRC-32）
./target/release/portable-kof98 verify /path/to/kof98

# 卡带 FIX 图块的 4K 图集（Lanczos-3）
./target/release/portable-kof98 tiles /path/to/kof98 --out sheet-4k.png --tiles 1024

# 同一画面 4× 对比：左边 nearest、右边 Lanczos-3
./target/release/portable-kof98 compare /path/to/kof98 --out compare.png --tiles 128

# 精灵 ROM 同理（验证精灵解码）
./target/release/portable-kof98 tiles /path/to/kof98 --out sprites.png --sprites

# 让 68000 跑到板子模型允许的最远处，并说明为什么停下
./target/release/portable-kof98 run /path/to/kof98 --instructions 300000

# L3：4× 最邻近图集，然后逐帧轮廓审核
./target/release/portable-kof98 hd-atlas /path/to/kof98 --out hd.hdat --scale 4 --sprites
./target/release/portable-kof98 hd-check /path/to/kof98 --bios /path/to/bios --atlas hd.hdat \
    --frames 1200 --stride 50 --input scripts/review-demo.txt --out review.md
```

## 目录

```
src/cpu.rs      68000 解释器（总线 trait、有效地址、标志位、异常）
src/bus.rs      板子：内存映射、VRAM/调色板寄存器、手柄端口、Z80 连接
src/video.rs    LSPC：FIX 层、精灵、调色板、图集
src/hd.rs       L3：HD 图块图集（索引图、HDT1 容器）
src/review.rs   输入脚本与 hd-check 审核清单
src/upscale.rs  320×224 → 4K：nearest / bilinear / Lanczos-3 / directional，线性光
src/audio.rs    YM2610：ADPCM-A、SSG、混音、WAV 导出
src/roms.rs     ROM 集发现与校验（MAME 与 ACA 布局）
src/util.rs     CRC-32、PNG 与 WAV 写出（所以项目能离线构建）
src/cli.rs      命令行
src/main.rs     二进制入口
```

## 路线图

1. **呈现层**：`wgpu` 窗口，四种滤镜作为着色器（CPU 路径仍保留为参考实现），整数缩放与过扫描模式。
2. **画面与硬件对齐**：用参考帧验证 C-ROM 交错，然后是逐行滚动、帧中改色等光栅效果。*（声音 CPU——M1（Z80）执行、驱动 YM2610——已完成：四个声源加 LFO 都已与 `ymfm` 逐样本 bit-exact。）*
3. **然后是最枯燥也最必需的部分**：时序、与 MAME 的寄存器时序对齐，以及长尾指令。

## 调色板与参考美术

`docs/` 里的图集故意用中性灰阶：卡带真实调色板在**工作 RAM** 里，由游戏运行时写入，所以任何随工具
发布的调色板都是猜的。离线预览可以另给一张调色板表 —— 社区色表就是干这个的。那些是*参考数据*归档；
本项目在构建期与运行期都不读取它们，也不转发其中任何内容。代码需要的是 16 项 `0x0GBR` 调色板表
（`Palette RAM`，见 `src/bus.rs`），由 `--palette <file>` 载入；游戏内颜色永远来自游戏自己。

## 法律

本仓库**不含任何游戏数据、BIOS 与密钥**。它是一份对一个 30 年前板子的技术研究，为了被阅读而写。
要运行它，你需要自己合法获得的游戏副本与 Neo Geo 系统 ROM。*The King of Fighters* 与 *Neo Geo*
是 SNK 的商标；本项目与 SNK 无关联，也未获其背书。

## 摘要

用 Rust 从零实现的《拳皇'98》Neo Geo 板级实现：68000 解释器、MVS 内存映射、LSPC 视频芯片
（FIX 文字层 + 精灵）、YM2610 采样播放，以及一条把 **320×224 街机画面变成 3840×2160** 的现代上采样管线。

画质升级的关键不是「AI 放大」，而是三件事：**原生画面严格按硬件生成**（渲染层完全不知道 4K 的存在）、
**在线性光空间做重采样**（sRGB 字节直接插值会把画面洗白发灰）、以及**为像素画挑选的滤波核**
（nearest / bilinear / Lanczos-3 / 边缘感知四种，可对比、可复现）。默认保持 10:7 的街机比例，
不把角色拉胖。

目前可直接使用：ROM 校验、FIX 层与**精灵层**渲染（真机寻址 + `000-lo.lo` 缩放表 + 自动动画）、
4K 上采样与 PNG 输出、YM2610 的 SSG/FM/ADPCM-A/ADPCM-B 合成（`src/ym2610.rs`，有单测）、
68000 解释器（覆盖 MVS 实际用到的全部指令，含 BCD/MOVEP/位操作组）、看门狗与中断模型。
已端到端跑通：BIOS 全自检 → 反盗版检查 → attract 与演示对战 → 投币进 MODE SELECT（KOF '97）→
真实对局。声音全程可闻，四个声源与 LFO 都与 `ymfm` 逐样本 bit-exact；画面已与 MAME 逐像素比对
（标题帧 99.20%，`BATTLE IN` 左侧面板 100%，见 `docs/PICTURE-4K.md` §8）。
详见[状态](#状态)表 —— 文档里不会把没做到的说成已实现。
