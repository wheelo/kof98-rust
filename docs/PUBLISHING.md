# 发布到两个 GitHub 仓库：怎么拆、怎么推

目标：`portable-kof98` 与 `portable-kof97` **各自一个独立仓库**，都能单独 `cargo build`。

## 1. 关键约束：kof97 依赖 kof98 的 crate

`portable-kof97/Cargo.toml` 现在是本地相对路径：

```toml
[dependencies]
portable-kof98 = { path = "../portable-kof98" }
```

拆成两个仓库后，这条路径不存在。两种做法：

### 做法 A（推荐）：git 依赖 + 标签

在 kof97 仓库里执行：

```sh
tools/use-git-dependency.sh https://github.com/<你>/portable-kof98 v0.1.0
```

脚本会把上面那行换成：

```toml
[dependencies]
portable-kof98 = { git = "https://github.com/<你>/portable-kof98", tag = "v0.1.0" }
```

以后 kof98 发新版就打新标签、改 kof97 里的 `tag`。

### 做法 B：把板子作为 workspace 的一部分

不适合「两个仓库」的场景，仅在你想要单一仓库时使用。

## 2. 推送顺序（必须先 kof98）

```sh
# ---- 仓库 1：板子 ----
cd portable-kof98
git init -b main
git add .
git commit -m "portable-kof98: readable MVS board model + 4K pipeline"
git remote add origin git@github.com:<你>/portable-kof98.git
git tag -a v0.1.0 -m "first public cut"       # kof97 的 git 依赖要用这个标签
git push -u origin main --tags

# ---- 仓库 2：'97 卡带 ----
cd ../portable-kof97
tools/use-git-dependency.sh https://github.com/<你>/portable-kof98 v0.1.0
git init -b main
git add .
git commit -m "portable-kof97: KOF '97 on the shared board"
git remote add origin git@github.com:<你>/portable-kof97.git
git push -u origin main
```

## 3. 推之前必须确认（`.gitignore` 已挡，但请再核一遍）

```sh
git status --short          # 不应出现任何 ROM / BIOS / zip / target / dist
git ls-files | grep -Ei '\.(zip|bin|p1|p2|c[0-9]|v[0-9]|m1|s1)$' && echo "有游戏数据，停"
du -sh .git                 # 应该只有几 MB
```

**绝对不要提交**：`*.zip`、`.roms-local/`、BIOS（`sp-s2.sp1` 等）、`out/*.png`（你自己跑的截图）、
`*.hdat`（HD 图集）、`*.wav`。

## 4. 建议的仓库元信息

| 项 | portable-kof98 | portable-kof97 |
|---|---|---|
| 名称 | `portable-kof98` | `portable-kof97` |
| 描述（GitHub Description） | `A readable Neo Geo MVS board model in Rust, with a native macOS/iOS 4K presentation pipeline. Ship none of the game data.` | `The King of Fighters '97 on a readable Rust MVS board model — native macOS 4K, no game data included.` |
| Topics | `neogeo` `mvs` `kof98` `emulator` `rust` `metal` `4k` `macos` `ios` | `neogeo` `mvs` `kof97` `emulator` `rust` `metal` `4k` `macos` |
| 语言 | Rust / Objective-C / Metal | Rust / Objective-C |
| License | MIT | MIT |

## 5. 发布前的最后三道关

```sh
cargo test --offline            # 90 项（kof98）/ 依赖 crate 的测试
cargo build --release --offline
app/macos/build.sh              # 出 .app（不放 dist/ 进仓库）
```

## 6. 常见坑

- **`Cargo.lock` 被 `.gitignore` 忽略**：库 crate 忽略 lock 是惯例；但 app 想要可复现构建，可以反过来
  （删掉 `.gitignore` 里那行）。两个仓库建议保持一致。
- **kof97 的 `app/macos/build.sh` 会构建 `../portable-kof98`**：用 git 依赖后，它会去
  `$CARGO_HOME/git/checkouts/...` 找 staticlib。若报 `missing libportable_kof98.a`，
  改成先在 kof97 里 `cargo build --release`（Cargo 会把依赖编到 `target/release/deps`），
  或直接把 `lib=` 指向 `cargo metadata` 报告的路径。
- **`Info.plist` 里的 bundle id 决定卡带**：`org.portablekof97.rust` → 优先 '97；
  其它 → 优先 '98。两个 app 因此不会互串存档/配置。
