# 架构：一个可读的 MVS 板级模型

> 这份文档讲的是**代码怎么组成**，以及一帧画面从卡带 ROM 到 4K 屏幕上经历了什么。
> 硬件行为（寄存器、地址、时序）的证据在 [`BIOS-BOOT.md`](BIOS-BOOT.md) 与
> [`../README.md`](../README.md) 的「How far the real BIOS gets today」。

## 1. 分层

```mermaid
flowchart TB
    subgraph 输入["输入：你自己的文件"]
        ROM["卡带 ROM<br/>p1/m1/s1/v1..v4/c1..c8<br/>（MAME 或 ACA 布局）"]
        BIOS["系统 ROM (BIOS)<br/>sp-s2.sp1 + sfix + sm1 + 000-lo.lo"]
    end

    subgraph 板子["板级模型（Rust，无外部依赖）"]
        ROMS["roms.rs<br/>加载 / 校验 / KOF98 解密 / 保护"]
        CPU["cpu.rs<br/>68000 解释器"]
        BUS["bus.rs<br/>内存映射 · 分页 · 系统锁存 · 看门狗 · 日历"]
        LSPC["video.rs<br/>LSPC：FIX 文字 + 精灵 + 调色板"]
        SND["sound.rs + z80.rs + ym2610.rs<br/>Z80 驱动 + YM2610"]
    end

    subgraph 输出["输出"]
        NATIVE["320×224 RGBA<br/>街机原生帧"]
        UP["upscale.rs / gpu/filters.metal<br/>nearest · bilinear · lanczos3 · directional"]
        SCREEN["3840×2160 @120 Hz<br/>线性光 · letterbox"]
    end

    ROM --> ROMS
    BIOS --> BUS
    ROMS --> BUS
    CPU <--> BUS
    BUS --> LSPC
    BUS --> SND
    LSPC --> NATIVE
    NATIVE --> UP --> SCREEN
```

| 文件 | 职责 | 关键点 |
|---|---|---|
| `src/roms.rs` | 认卡带、校验大小、读 BIOS | KOF'98 的 P ROM 是**加密**的，`decrypt_kof98` 是 MAME `prot_kof98.cpp` 的逐条移植 |
| `src/cpu.rs` | 68000 解释器 | 只实现 MVS 真正用到的指令，但标志位（尤其 `ORI #imm,SR`、`MOVEM`、`ADDX`、`BCD`）按硬件精确 |
| `src/bus.rs` | 24 位地址空间 | 分页 `$2FFFF0`、系统锁存 `$3A0000`、看门狗 `$300001`、uPD4990A 日历、开总线 `unmapped_r` |
| `src/video.rs` | LSPC | FIX 平面列优先（`col*32+row`，VRAM `$7000`）、精灵直接按编号寻址、逐扫描线渲染 |
| `src/sound.rs` | 声音板 | `$F800-$FFFF` 2 KiB RAM、M1 四窗口分页、`$320000` 命令/应答锁存 |
| `src/z80.rs` | Z80 | 主表 + `CB/ED/DD/FD`；`LDIR/CPIR` 的 S/Z/H/PV 语义是 BIOS 驱动自检能否通过的关键 |
| `src/ym2610.rs` | 音源 | SSG + 4 算子 FM（6 ch / 8 算法）+ ADPCM-A/B |
| `src/upscale.rs` | 4K 上采样 | 线性光、可分离、多线程；是 GPU 着色器的参考实现 |
| `src/capi.rs` | C ABI | Rust 出帧，平台层做窗口与 4K；崩溃日志与「板子为何空闲」都写在这里 |
| `gpu/filters.metal` | GPU 版滤镜 | 与 `upscale.rs` 同一套四滤镜，逐项对照 |

## 2. 一帧的数据流

```mermaid
sequenceDiagram
    participant DL as 显示器节拍 (CADisplayLink)
    participant App as 呈现层 (presenter.m)
    participant C as capi.rs
    participant CPU as 68000
    participant L as LSPC
    participant GPU as Metal

    DL->>App: 下一帧
    App->>C: kof98_render_native(out)
    C->>CPU: 跑满一帧预算 (~200,000 周期)
    CPU->>CPU: 读写 VRAM / 调色板 / 卡带
    C->>L: render(vram, visible_palette, fix, sprites)
    L-->>C: 320×224 RGBA
    C-->>App: 拷贝到 out
    App->>GPU: 上传 320×224 纹理
    GPU-->>DL: 全屏三角 + 滤镜 → 4K
```

一帧的预算是 **200,000 个 68k 周期**（12 MHz ÷ 59.19 Hz）。这也是「游戏帧」与「显示帧」的分界：
显示可以是 120 Hz，游戏逻辑只按街机速率推进。

## 3. 为什么是「原生帧 + GPU 放大」而不是「GPU 直接画游戏」

- **可验证**：CPU 路径产出的 320×224 帧是唯一真相，`compare` / `selftest` 拿它做参考；
  GPU 只做「把这张图放大」这一件事，出错范围小。
- **可移植**：GPU 层换 Metal / D3D11 / WGSL 都不影响板子；板子换语言也不影响呈现层。
- **诚实**：4K 是**放大**，不是重绘。真要「重绘」需要 HD 图集（见 `HD-ATLAS.md` 的 L3 骨架）。

## 4. C ABI（唯一跨语言边界）

```c
Kof98 *kof98_create(const char *roms);          // 夹具：目录里有 ROM，可选 bios/
void   kof98_free(Kof98 *);
int    kof98_render_native(Kof98 *, uint8_t *out);   // 320*224*4
void   kof98_set_pad(Kof98 *, uint16_t bits);        // MVS 低有效位
int    kof98_cartridge(Kof98 *);                     // 0='98, 1='97
void   kof98_set_speed(Kof98 *, float);
const char *kof98_idle_reason(Kof98 *);              // 「为什么是黑的」永远有一句话
int    kof98_audio_second(Kof98 *, int16_t *out);    // 48 kHz 立体声
```

没有任何头文件生成、没有 Rust 类型跨界：平台层只需要这 8 个符号。

## 5. 构建产物

| 目标 | 命令 | 产物 |
|---|---|---|
| CLI / 测试 | `cargo build --release --offline` | `target/release/portable-kof98` |
| 静态库（给 app 链接） | 同上（`crate-type` 含 `staticlib`） | `target/release/libportable_kof98.a` |
| macOS app | `app/macos/build.sh` | `dist/macos/kof98-rust.app` |
| iOS app | `app/ios/build.sh` | 需你自己的签名 |
| Windows | `app/windows/build.ps1` | D3D11 呈现层 |
