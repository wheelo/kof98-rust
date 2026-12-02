# GitHub 仓库设置清单

推上去之后，在 GitHub 网页上按这份清单点一遍即可（每一项都说明了**为什么**）。

## 1. 基本信息

| 位置 | 填什么 |
|---|---|
| Description | `A readable Neo Geo MVS board model in Rust, with a native macOS/iOS 4K presentation pipeline. Ships no game data.` |
| Website | 留空，或指向 README 里的文档入口 |
| Topics | `neogeo` `mvs` `kof98` `emulator` `rust` `metal` `4k` `macos` `ios` |

Topics 决定别人能不能搜到：`neogeo` 与 `mvs` 是领域词，`rust`/`metal`/`4k` 是技术词，两者都要有。

## 2. License

- 仓库根已有 `LICENSE`（MIT）。GitHub 会自动在侧栏识别为 **MIT license**。
- `Cargo.toml` 里 `license = "MIT"` 必须与 `LICENSE` 一致（本仓库已改一致；之前写的是
  `MIT OR Apache-2.0` 但没有 Apache 文本，属于不一致，容易被 review 挑出来）。

## 3. 首个 Release

```sh
git tag -a v0.1.0 -m "first public cut"
git push --tags
```

然后在 Releases 里写三条：**这是什么**、**支持什么**（macOS 14+ / iOS 17+、4K/120）、
**不包含什么**（无 ROM / 无 BIOS / 无存档）。推荐在 asset 里只放源码归档，不要附 `.app`，
避免有人以为里面带了游戏数据。

## 4. 分支保护（main）

- 勾选 *Require a pull request before merging*（至少 1 个 review）。
- 勾选 *Require status checks* → 选 `ci / test`（见 `.github/workflows/ci.yml`）。
- 勾选 *Do not allow force pushes*。

这个项目的每个 bug 都有地址级记录，所以「PR 必须带证据」是值得强制执行的（见 `CONTRIBUTING.md`）。

## 5. 安全/合规

- **不要在 Releases / Wiki / Discussions 里分享 ROM 或 BIOS**：这是仓库被 DMCA 的最常见原因。
- 在 *Settings → Moderation* 打开 *Interaction limits*（可选）。
- 可选：加 `SECURITY.md`，说明「请勿在 issue 里贴游戏数据」。

## 6. 社交预览图（可选但值得）

*Settings → General → Social preview* 上传 `docs/compare-nearest-vs-lanczos3.png`
（左右对比最能一眼说明「4K 不是拉伸」）。

## 7. 两个仓库的关系

`portable-kof98` 是板子，`portable-kof97` 依赖它。**先发 98 并打 `v0.1.0` 标签，97 才能用 git
依赖编过**（细节见 `PUBLISHING.md`）。在 98 的 README 顶部放一句指向 97 的链接，反之亦然。
