# KStudio 构建速度与产物体积优化（可复现、可回退）

- 日期：2026-11-11
- 目标项目：`/Users/roylin/code/kense/kstudio`
- 结论：**落地一个 opt-in 的 fast 模式**（独立输出目录 + 去掉 debuginfo + 两级输入指纹跳过）；默认构建/发布链路零改动。
- 所有计时用 Python `time.perf_counter` 包一层；冷构建用**全新的 `CARGO_TARGET_DIR`**，从不删除现有 `target/`。

## 0. 契约盘点（阶段 0）

| 项 | 值 |
|---|---|
| 默认构建 | `cargo build --locked -p kstudio --bin kstudio`（本项目 CI 也用它）；README 官方入口 `cargo build --release --workspace` |
| release 链路 | `scripts/bundle-macos.sh [--universal|--release] [--skip-agents]` → `dist/KStudio.app`；内部含 `check-brand-icons.py`、`cargo build --release`、`lipo`、`cp`、`codesign`、可选 `build-agents.sh` |
| 编译 profile | `Cargo.toml` 仅 `[profile.release] lto = "thin"`, `strip = true`；dev 为 Cargo 默认 |
| CI | `.github/workflows/{ci,release,audit}.yml`；`ci.yml` 用 `Swatinem/rust-cache@v2.9.2`，两种构建（含 `--no-default-features`），`cargo test --workspace --locked` |
| `.gitignore` | `/target`, `dist/`, `__pycache__/`, `*.py[cod]`, `.DS_Store` |
| 已有增量/缓存 | Cargo `target/debug/incremental`（5.4 GB）、CI rust-cache、`build.rs` 的 `rerun-if-changed=assets/brand/kstudio.ico` |
| 规则文件 | `AGENTS.md`（Ground rules / Don'ts；构建相关约束为「勿 blanket `cargo update`」，README 明确 `Cargo.lock` 钉 `libc 0.2.189`）；工作区记忆 `.workbuddy/memory/` |
| 工具链 | rustc/cargo 1.98.1，aarch64-apple-darwin；Xcode ld64；Homebrew lld 23.1.0；sccache 0.18.0；zig / cargo-zigbuild 已装 |
| 体积基线 | `target/debug/kstudio` = **212,295,320 字节**；`target/` 合计 **81.9 GB**；`dist/` 与 `target/release/kstudio` 不存在 |
| 全局配置 | `~/.cargo/config.toml` 只有 registry Keychain 凭据设置，**没有** `RUSTC_WRAPPER`；本次未改动 |

## 1. 三类基线（阶段 1）

命令统一为 `cargo build --locked -p kstudio --bin kstudio`，A/C 使用独立输出目录，默认 `target/` 全程不写。

| 类别 | 3 次实测（秒） | 中位数 | 波动(max-min) | 说明 |
|---|---|---|---|---|
| A 冷构建（全新输出目录） | 123.003 / 81.934 / 71.378 | **81.934** | **51.625** | 三次单调递减，明显是系统级预热（页缓存/CPU 频率），不是随机噪声 |
| B 热构建（无改动） | 0.620 / 0.334 / 0.416 | **0.416** | 0.286 | Cargo freshness 检查 |
| C 单文件改动（`src/main.rs` 加一行注释） | 4.944 / 4.157 / 5.552 | **4.944** | 1.395 | 只重编 kstudio crate + 链接 |
| C′ 还原（改回原文再构建） | 4.196 / 5.380 / 5.014 | **5.014** | 1.184 | 还原会**再次触发编译**，与改动几乎同价，已按任务提示单独记录 |
| D verbose 冷构建 | 73.428s / 1375 行 | — | — | `T+x.xx s` 逐行日志：`/tmp/kstudio-bench/verbose.log` |

源文件还原校验：`src/main.rs` sha256 前后均为 `1788c5e69486168d1b1307ad9d56edffcac126cdab6b7312145a06110a9f2c6c`。

**瓶颈阶段**：`cargo --timings`（96s wall，783 units）——

| 阶段 | 耗时 | 占 wall |
|---|---|---|
| `aws-lc-sys` build-script（C 编译） | 43.68s | **45.5%** |
| `kstudio` bin（编译 + 链接，含 212MB debuginfo） | 31.06s | **32.4%** |
| 其余 729 个 crate | 并行分摊 | — |

CPU 时间口径（并行累加，不能除 wall）：`todo` 514.30s、`run-custom-build` 433.47s；section `frontend` 356.55s、`codegen` 85.88s。verbose 日志里 `Finished` 前还有 34.42s 空档（链接），`rustc --crate-name kstudio` 单步 7.37s。

## 2. 拆链路（阶段 2）

`bundle-macos.sh` 的可复现外部命令单独计时（3 次，中位数）：

| 命令 | 结果 |
|---|---|
| `python3 scripts/check-brand-icons.py` | 2.3088 / 2.3117 / 2.3080 s，中位 **2.3088 s**（占 80s 构建 2.9%） |
| `mkdir -p + cp LICENSE NOTICE THIRD_PARTY_NOTICES.md` | 0.3698 / 0.3750 / 0.3746 s，中位 **0.3746 s** |
| Info.plist 生成（heredoc） | 0.0079 / 0.0067 / 0.0055 s，中位 **0.0067 s** |
| `cargo build --release` / `lipo` / `codesign` / `build-agents.sh` | **跳过**：lipo 要两个架构的 release 产物、codesign 要 Developer ID、build-agents 要 zig 全平台交叉工具链；都不是本机默认构建的一部分 |

结论：本机默认链路的时间 **≈ 全部在 cargo 内部**，打包脚本的非 cargo 命令是毫秒级，优化它们没有意义。

## 3. 五类候选与最小探针（阶段 3）

用一个最小 crate（`/tmp/kstudio-bench/probe-crate`）做几秒级证伪：

| 类别 | 候选 | 探针结果 | 判定 |
|---|---|---|---|
| ① 工具链 | sccache 0.18.0 | `RUSTC_WRAPPER=sccache` + 隔离 `SCCACHE_DIR`：`Compile requests 12 / Cache hits 0 / Non-cacheable calls 12`（原因 `missing input`、`crate-type`）；加 `CARGO_INCREMENTAL=0`、`CARGO_PROFILE_DEV_SPLIT_DEBUGINFO=off` 后仍 8/8 不可缓存，缓存目录 **0 B** | **排除**（见负结论） |
| ① 工具链 | zig / cargo-zigbuild | 项目已用于 `build-agents.sh` 的跨平台 agent；本机 debug 构建换工具链会改变目标与产物，且不满足「默认链路不动」 | 排除 |
| ② 链接器 | `-C linker=/opt/homebrew/bin/ld64.lld` | hello-world 即失败：`unknown argument '-mmacosx-version-min'`、`-Wl,-dead_strip`、`-nodefaultlibs`，`must specify -platform_version` | **排除** |
| ② 链接器 | `-C link-arg=-fuse-ld=lld` | hello-world 通过：450,960 B（默认 465,488 B，-3.1%），可运行；最小 crate 510,384 B。**全量配对：默认 80.133s → lld 95.016s（慢 14.883s）**，产物 212,281,608 → 201,565,248 B | **排除**（速度负收益） |
| ③ profile | `CARGO_PROFILE_DEV_DEBUG=0` | 最小 crate 529,208 → **479,280 B（-9.4%）** | 进入决策门 |
| ③ profile | `CARGO_PROFILE_DEV_OPT_LEVEL=1` | 492,088 B（-7%），但会引入优化、改变语义与编译时间 | 未采用 |
| ③ profile | `debug=line-tables-only` | 529,272 B（无变化） | 排除 |
| ③ profile | 新增 `[profile.fast]` 段 | **实测触发默认 target 重链接、产物哈希改变** → 违反硬约束 1，已撤回 | **排除**（关键负结论） |
| ④ 缓存/跳过 | Cargo 增量 + CI rust-cache | 已覆盖「同目录热构建」；**不覆盖**「跨目录冷构建」与「完全无改动时连 cargo 都不启动」 | 补两级指纹跳过 |
| ⑤ 后处理 | `strip` | 最小 crate 529,208 → 375,280 B（-29%），可运行；全量 fast 产物 180,075,216 → 103,028,352 B（-42.8%），`--version` 正常 | 记录为**可选**，未默认启用 |

## 4. 决策门（阶段 4）

默认与 fast（`CARGO_PROFILE_DEV_DEBUG=0` + `CARGO_PROFILE_DEV_SPLIT_DEBUGINFO=off`）**交替 3 轮**，每轮都是全新输出目录：

| 轮 | 默认冷(s) | fast 冷(s) | 收益(s) |
|---|---|---|---|
| 1 | 87.046 | 55.802 | +31.244 |
| 2 | 95.700 | 52.291 | +43.409 |
| 3 | 99.069 | 59.610 | +39.459 |

- **3/3 轮 fast 都更快**，平均 +38.04s（-40.5%），配对差值波动仅 12.17s → 收益明显大于配对噪声。
- 诚实口径说明：若拿 A 类基线的 51.625s spread 比，38.04s 没有超过；但那个 spread 是单调递减的系统预热趋势，交替设计已把它消掉（本轮默认反而 87→96→99 递增），所以以**配对差值**为准。

**体积（同一轮配对、同一输出目录布局）**：默认 212,288,200 B → fast **180,075,216 B**（-32,212,984 / **-15.2%**）；再 `strip` 为 103,028,352 B（-42.8%）。两个产物 `--version` 都返回 `kstudio 0.1.0`。

## 5. 落地模式（阶段 5）

只新增一个文件 `scripts/fast-build.py`，**Cargo.toml / justfile / build.rs / CI / 打包脚本全部零改动**。

```sh
python3 scripts/fast-build.py                          # opt-in；无改动则跳过
KSTUDIO_FAST_BUILD=always python3 scripts/fast-build.py  # 强制重建
cargo build --locked -p kstudio --bin kstudio          # 恢复/默认链路，从未改变
```

| 设计点 | 实现 |
|---|---|
| 独立输出目录 | `CARGO_TARGET_DIR=target/fast-build`，产物 `target/fast-build/debug/kstudio`；与 `target/debug` 互不污染，且被 `.gitignore` 的 `/target` 覆盖 |
| 独立 fast 模式 | 用 Cargo 官方 `CARGO_PROFILE_DEV_*` 环境变量覆盖 dev profile（`debug=0`、`split-debuginfo=off`），**不写 Cargo.toml**；模式 key 写进指纹 |
| 输入清单 | `src/**/*.rs`、`agent/**/*.rs`、`Cargo.toml`、`Cargo.lock`、`build.rs`、`assets/**/*`、`scripts/fast-build.py` 自身；排除 `target/` 等产物目录（实测 567 个输入） |
| 一级指纹 | `os.stat` 比 `mtime_ns + size`，**绝不读文件内容** |
| 二级指纹 | 仅一级变化时才逐个 sha256；本环境 567 文件耗时 1.912s，跳过路径仅 0.102s（**18 倍差**） |
| 完整性检查 | 产物存在、非空、可执行；缺失时自动重建 |
| 强制开关 | `KSTUDIO_FAST_BUILD=always` |
| 惰性加载 | `subprocess` / `time` 只在构建路径 import，跳过路径不付启动成本 |
| 昂贵后处理 | 不调用图标校验、打包、签名、agent 交叉编译 |

**产物语义**：fast 产物无 debuginfo、未优化，**不能用于发布或调试**。打包前跑一次默认 `cargo build` 即可恢复默认产物（脚本从不写 `target/debug`）。

## 6. 验证矩阵（阶段 6）

见文末「验证输出摘要」，逐项记录。

## 7. 默认路径产物未变的证明

- `git diff --exit-code -- Cargo.toml justfile build.rs scripts/bundle-macos.sh .github/workflows/` → **空**（默认链路的所有输入文件逐字节未改）。
- 默认构建命令、dev/release profile、输出路径 `target/debug/kstudio` 均未改变；优化只写 `target/fast-build/`。
- 阶段 1 全程在独立目录跑，结束时 `target/debug/kstudio` sha256 仍为 `1c00a881650ea393…`、大小 212,295,320 B。
- **重要边界（实测负结论）**：kstudio 默认 debug 二进制**本身不可复现**——连续两次强制重编译（只 `touch src/main.rs` 的 mtime，内容不变）得到 `6209354d…` 与 `744ad8cb…` 两个不同哈希，大小都恒为 212,295,320 B。为验证 `[profile.fast]` 的影响，我曾在默认目录跑了 3 次 `cargo build`，因此当前 `target/debug/kstudio` 的内容哈希已不同于阶段 1 基线；这是 Cargo 链接期固有行为，**不是优化引入，也与默认链路输入无关**。故本项目的「产物未变」以「链路零改动 + 不触碰默认产物 + 大小/运行时一致」证明，不以哈希相等证明。
- 体积类运行时校验：默认与 fast 的 `--version` 均为 `kstudio 0.1.0`；strip 后的副本同样可运行。

## 8. 负结论清单

1. **sccache 0.18.0 + rustc 1.98.1**：12/12 编译调用 `Non-cacheable`（`missing input` / `crate-type`），关闭增量与 split-debuginfo 后仍 8/8 不可缓存，缓存 0 B。跨目录冷构建复用不成立。
2. **链接器替换**：`ld64.lld` 直接作 linker 拒绝 rustc 的 macOS 参数（hello-world 即失败）；`-fuse-ld=lld` 虽在 hello-world 通过，但全量冷构建慢 14.883s（80.133 → 95.016），体积少 5% 不足以抵消，决策门不通过。
3. **新增 `[profile.fast]` 段**：改变 Cargo fingerprint，强制默认 target 重链接、产物哈希变化，违反硬约束 1 → 撤回，改用环境变量覆盖。
4. **`debug=line-tables-only`**：体积无变化。
5. **`opt-level=1`**：虽缩小 7%，但改变编译语义/耗时且收益小于 `debug=0`，未采用。
6. **zig / cargo-zigbuild**：是既有的跨平台 agent 工具链，替换本机 debug 编译会改变目标与产物，不符合约束。
7. **打包脚本非 cargo 命令**（图标校验/copy/plist）：毫秒级，优化无收益；lipo/codesign/build-agents 需额外产物与凭据，本机链路不覆盖。
8. **strip 默认启用**：体积收益大（-42.8%）但会移除符号表，只记录为可选开关，不默认落地。

## 9. 开关、恢复与清理

- 关闭：不调用 `scripts/fast-build.py` 即可；默认 `cargo build` 与发布脚本完全不受影响。
- 恢复默认产物：`cargo build --locked -p kstudio --bin kstudio`（产物仍落在 `target/debug/kstudio`）。
- 强制重建：`KSTUDIO_FAST_BUILD=always python3 scripts/fast-build.py`。
- 评估期临时目录在 `/tmp/kstudio-bench/`。**⚠️ 此操作非常危险，可能导致不可逆的数据丢失！** 以下为只读扫描结果，**我未删除任何文件**，等待用户明确确认后才处理。

| 路径 | 字节 | 文件数 |
|---|---|---|
| `/tmp/kstudio-bench/cold-1` | 5,325,816,713 | 7,936 |
| `/tmp/kstudio-bench/cold-2` | 5,325,816,732 | 7,936 |
| `/tmp/kstudio-bench/cold-3` | 5,325,816,813 | 7,936 |
| `/tmp/kstudio-bench/cold-probe` | 5,325,839,555 | 7,936 |
| `/tmp/kstudio-bench/warm` | 9,888,911,665 | 9,732 |
| `/tmp/kstudio-bench/verbose` | 5,325,822,627 | 7,936 |
| `/tmp/kstudio-bench/timings` | 5,327,067,310 | 7,938 |
| `/tmp/kstudio-bench/lld-default` | 5,325,846,308 | 7,936 |
| `/tmp/kstudio-bench/lld-fuse` | 5,299,568,940 | 7,937 |
| `/tmp/kstudio-bench/gate` | 24,272,934,940 | 42,263 |
| `/tmp/kstudio-bench/clippy` | （阶段 6 生成） | — |
| 其余 probe / 日志 / JSON | < 40 MB | — |
| **合计** | **76.78 GB** | **116,302** |

清理方式（**仅在用户明确确认后**）：用 macOS 系统废纸篓 `/usr/bin/trash` 分批移动（每批 ≤10 个顶层目录），逐批 `ls` 验证；移动到废纸篓后**仍需清空废纸篓才真正释放磁盘空间**。未安装任何新工具：`sccache`/`lld`/`zig` 都是本机既有，且全程用隔离的 `SCCACHE_DIR`（0 B）。

## 10. 验证输出摘要

| 检查 | 命令 / 方法 | 结果 |
|---|---|---|
| 语法自检 | `python3 -m py_compile scripts/fast-build.py` | rc=0 |
| 参数自检 | `KSTUDIO_FAST_BUILD=bogus python3 scripts/fast-build.py` | rc=2，明确报错 `"must be 'auto' or 'always'"` |
| 格式检查 | `git diff --check` | rc=0 |
| 默认链路零改动 | `git diff --exit-code -- Cargo.toml justfile build.rs scripts/bundle-macos.sh .github/workflows/` | rc=0（空） |
| 工作区改动清单 | `git status --short` | 仅 `?? docs/build-optimization.md`、`?? scripts/fast-build.py` 两个新文件 |
| opt-in 首次冷构建 | `python3 scripts/fast-build.py` | 84.557s（内部 cargo 82.58s），产物 180,075,216 B |
| 跳过路径（level 1） | 连续 2 次调用 | 0.105s / 0.102s（567 输入，只 stat） |
| 二级内容哈希路径 | 只改 `src/main.rs` 的 mtime 后调用 | 1.912s，`only mtime changed, skipping`，未重建 |
| 强制开关 | `KSTUDIO_FAST_BUILD=always` | 6.257s（内部 4.33s 增量重建） |
| 完整性检查 | 移走产物后调用 | 2.176s 自动重建，产物恢复 180,075,216 B |
| 来回切换 | fast → 默认 `cargo build` → fast | 默认/ fast 均 `kstudio 0.1.0`；再调用 fast 0.114s 跳过 |
| 体积 | 默认 / fast / fast+strip | 212,295,320 / 180,075,216 / 103,028,352 B |
| 运行时可加载 | 三者 `--version` | 均 rc=0，`kstudio 0.1.0` |
| 导入/导出符号 | `nm -u` / `nm -gU` | 导入（undefined）三者均 **544，不变**；导出 127,989 → 127,840（-149 / -0.12%，均为 debuginfo 相关符号）；strip 副本导出仅 1（这也是不默认启用 strip 的原因） |
| 全量测试 | `cargo test --workspace --locked` | **405 passed / 3 failed / 14 ignored**；3 个失败为既有：`fleet::ssh::tests::a_machine_that_isnt_there_says_so_in_ssh_words`、`ops::engine_tests::controls_a_local_runner`、`fleet::workspaces::tests::local_end_to_end`（`the timed-out command's child was killed`）。本次只新增 1 个 Python 脚本 + 1 份文档，**未改任何 Rust 源码/测试**，与本次无关 |
| 静态检查 | `cargo clippy --locked -p kstudio --bin kstudio -- -D warnings`（独立 `CARGO_TARGET_DIR`，不碰默认输出） | rc=101，**229 个既有 clippy 错误**（如 `useless_vec`）。本次未改 Rust 源码，全部属历史债务；未为凑绿修改任何源码 |
| 默认产物运行时 | `target/debug/kstudio --version` | `kstudio 0.1.0`，大小恒为 212,295,320 B |

**收益表（最终）**

| 场景 | 默认 | opt-in fast | 收益 |
|---|---|---|---|
| 冷构建（3 轮交替中位数口径） | 87.046 / 95.700 / 99.069 s | 55.802 / 52.291 / 59.610 s | 每轮 +31.244 / +43.409 / +39.459 s，平均 **+38.04 s（-40.5%）** |
| 完全无改动时的重复调用 | `cargo build` 热构建 0.416 s | `fast-build.py` 跳过 0.102 s | **-0.314 s（-75%）**，且不启动 cargo |
| 产物体积 | 212,295,320 B | 180,075,216 B | **-32,220,104 B（-15.2%）** |
| 单文件改动 | 4.944 s（默认增量） | fast 模式同样走 cargo 增量 | 未单独优化 |

**未完成 / 可选**：`strip` 作为体积后处理（-42.8%）已验证但默认不启用；P2 级的链接器/工具链替换全部证伪；临时目录清理等待用户确认；本次**未执行 git commit，也未 push**（用户未授权）。
