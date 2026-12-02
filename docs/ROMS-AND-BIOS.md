# 需要 ROM 吗？—— 需要，而且必须是**你自己的**

本项目**不包含**任何游戏 ROM、系统 ROM（BIOS）、密钥、存档或商标素材。仓库里没有任何受版权保护的数据；
`git log` 里也不会出现。

## 1. 必需的两样东西

| 需要 | 说明 | 没有会怎样 |
|---|---|---|
| **卡带 ROM** | KOF '98 的 P/M/S/V/C ROM 集 | 启动时弹「No usable KOF '98 ROM set」，然后退出 |
| **系统 ROM（BIOS）** | MVS 的 `sp-s2.sp1` 等，`sfix.sfix` + `sm1.sm1` + `000-lo.lo` | 板子无法执行卡带：窗口显示**卡带美术预览 + 音频自检**，标题栏写明原因（`kof98_idle_reason`） |

**BIOS 不是可选项**：MVS 上电后从系统 ROM 的复位向量开始跑（`$C00402`），BIOS 自检通过后才把控制权交给卡带。

## 2. 卡带 ROM 的两种布局（都支持）

```
# (a) MAME romset（推荐，名字原样）
242-p1.p1  242-p2.sp2  242-m1.m1  242-s1.s1
242-v1.v1 ... 242-v4.v4
242-c1.c1 ... 242-c8.c8
000-lo.lo            # 缩放表，来自 BIOS 集也可以

# (b) Arcade Archives 重打包（p1.bin 这种短名）
p1.bin  m1.bin  s1.bin  v1.bin  c1.bin        # 大小按 '98 规格校验
```

加载器两种都认，**按大小和头部校验**，认不出来就报清楚哪个文件不对。

## 3. BIOS 放哪

三种方式，按优先级：

```sh
# 1) 环境变量（目录或单个文件都行）
KOF98_BIOS=/path/to/neogeo dist/macos/kof98-rust.app/Contents/MacOS/kof98-rust /path/to/kof98

# 2) ROM 目录旁的 bios/ —— 最省事
/path/to/kof98/bios/sp-s2.sp1
/path/to/kof98/bios/sfix.sfix
/path/to/kof98/bios/sm1.sm1
/path/to/kof98/bios/000-lo.lo

# 3) app 的默认位置
~/Library/Application Support/kof98-rust/roms/
```

CLI 也一样：

```sh
portable-kof98 run /path/to/kof98 --bios /path/to/neogeo --instructions 5000000
```

## 4. 一次完整的自检（确认你手里的文件是好的）

```sh
portable-kof98 verify /path/to/kof98                 # 大小/头部/解密是否对得上
portable-kof98 frame  /path/to/kof98 --out f.png     # 卡带美术（无需 BIOS）
portable-kof98 run    /path/to/kof98 --bios /path/to/neogeo --instructions 120000000 \
                      --shot boot.png                # 有 BIOS：应看到 BIOS 自检/NEO-GEO 开机画面
```

跑出来的图对得上 `docs/kof97-bios-boot.png` 那种形态（`MAX 330 MEGA / PRO-GEAR SPEC`）就说明
ROM + BIOS + 板子三件事都对了。

## 5. 合法边界（务必读）

- 只在你**自己拥有**的街机板 / 卡带 / 合法备份上使用；ROM 与 BIOS 的合法性由使用者负责。
- **不要**把 ROM、BIOS、`*.zip`、解密后的 P ROM 提交到 issue、PR 或仓库里（`.gitignore` 已挡掉常见后缀）。
- 本项目不提供、不引导、不协助获取任何受版权保护的数据。
- *The King of Fighters* / *Neo Geo* 是 SNK 的商标；本项目与 SNK、HAMSTER 无关联。
