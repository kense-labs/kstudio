---
name: kstudio
description: 通过带 --json 的 `kstudio` 命令行管理 KStudio，即用户的机器与智能体控制台。用户询问本机或其他机器及其上运行的任务时使用，包括检查机器；管理 Claude Code、Codex、OpenCode 等智能体会话，回答会话问题，审查拉取请求、处理评论和冲突、提交、推送或创建 PR；任务箱；工作区；自托管 GitHub Actions 运行器与排队任务；GitHub 收件箱、议题和检出；日志、服务、进程、文件与桌面；计划任务；云机器和虚拟机。
license: Apache-2.0
compatibility: 需要 PATH 中存在 KStudio 的 `kstudio` 命令（设置 › 通用 › 命令行，或运行 `kstudio shell-command install`）。
metadata:
  source: https://github.com/LumaryLabsLLC/kstudio/tree/main/skills/kstudio
---

# KStudio

KStudio 是用户的机器与智能体控制台，可通过 ssh 连接机器（本机则直接连接），统一管理智能体会话、任务箱、工作区、桌面、文件、GitHub、云机器、虚拟机及自托管 GitHub Actions 运行器。`kstudio` 命令与应用和 MCP 服务器提供相同能力。

每条命令都加 `--json`。此时 stdout 只输出 JSON，进度和日志写入 stderr；失败时输出 `{"error": {"code", "message", "hint"}}`。若已连接 KStudio 的 MCP 工具（`kstudio mcp`），其功能和数据结构与命令行一致。

## 基本规则

1. **先运行 `kstudio status --json`**，首先阅读 `attention`。其中按严重程度列出问题及其 `machine_id` 或 `runner_id`。
2. **状态可能过期。** `status` 使用最近一次机器检查的结果：查看 `last_check_at` 和各机器的 `checked_at`。`kstudio status --refresh --json` 会先检查所有机器。检查本身只读。
3. **更改真实环境前先确认。** 读取始终安全。向会话输入、回答会话问题、启动或停止任务、安装、删除、推送及产生费用的操作，必须得到用户明确授权，除非用户已经要求执行该具体操作。完成后说明做了什么。
4. **原样转达提示。** 错误包含 `code`：`not_found`、`invalid`、`busy`、`github`、`unreachable`、`operation_failed` 或 `internal`。很多错误还包含 `hint`，通常是 `gh auth refresh -h github.com -s admin:org` 之类的命令。原样提供给用户，不要自行猜测权限问题的解决方法。
5. **让长命令等待完成。** 安装、复制、任务箱和虚拟机默认等待，并向 stderr 输出进度。操作 ID 属于启动它的进程，后续 `kstudio` 调用无法查询，因此不要传 `--no-wait`。耗时任务（Windows 虚拟机需 15–30 分钟）应在 shell 工具后台运行。
6. **退出码：** `0` 成功，`1` 操作失败，`2` 输入错误或不存在。`kstudio workspace exec` 返回所执行命令的退出码（超时为 124）。
7. **给以 `~` 开头的远程路径加引号**（`--cwd '~/code/api'`），避免本地 shell 将其展开为本机主目录。
8. **`busy` 表示等待后重试。** 一台机器同时只执行一个变更操作。

## 标识

- **机器：** 名称的 slug，如 `mac-studio`，也可使用显示名称。
- **会话：** `<machine-id>/<name>`，如 `beelink/claude-3f9a`，唯一名称也可直接使用。
- **任务箱：** `box-7k2m9q`；**工作区：** `ws-7f3a2c`；**计划任务：** `s-ab12cd`。
- **运行器：** `<machine-id>/<runner-name>`，如 `mac-studio/mac-studio-01`。GitHub 中存在但未归属任何机器的运行器为 `github/<name>`。

## 只读查看

```sh
kstudio status --json                    # 数量、GitHub、所有机器和待处理事项
kstudio machine beelink --json           # 单台机器：资源、运行器、诊断及不可达原因
kstudio session ls --json                # 智能体会话、Git 改动、拉取请求和检查
kstudio box ls --json                    # 任务箱：运行、等待或暂停状态及 Git 信息
kstudio github inbox --json              # 审查请求、分配的议题、用户打开的 PR
kstudio checkouts --repo acme/api --json # 仓库的检出位置及状态
kstudio jobs --json                      # 排队和运行中的 GitHub Actions 任务
```

## 常见请求

**“审查 PR 142”或“修复我的 PR 的冲突”**（从已位于该分支的会话开始）：

1. 运行 `kstudio session ls --json`，找到 `git.pull.number` 为 142，或 `git.branch` 对应该 PR 分支的会话。
2. 运行 `kstudio session do beelink/claude-3f9a review --json`。操作可为 `commit`、`commit_push`、`pull_request`、`review`、`fix_comments`、`conflicts` 或 `recap`，会将用户配置的对应提示词输入智能体。
3. 随后用 `kstudio session read beelink/claude-3f9a --json` 跟进。等待选择时参阅[会话与任务箱](references/sessions-and-boxes.md)。

如果该分支没有会话，可在仓库检出中启动一个（`kstudio checkouts --repo acme/api --json` 可找到检出），或交给任务箱处理。详见[会话与任务箱](references/sessions-and-boxes.md)。

**“beelink 上的智能体在做什么？”** `kstudio session read beelink/claude-3f9a --json` 返回屏幕文本；`kstudio session question beelink/claude-3f9a --json` 返回正在等待的回答。

**“机器 X 为什么离线？”** 运行 `kstudio machine X --json`。当 `status` 为 `offline` 时，`unreachable` 会说明原因。`kind: "offline"` 表示未响应（关机、睡眠或断网）：告知用户及 `last_seen_at`；可尝试 `kstudio wake X`。其他类型通常附有应转达的 `hint`。

## 更多参考

按任务阅读对应文档：

- [会话与任务箱](references/sessions-and-boxes.md)：启动、读取、回答和引导智能体会话；审查、冲突、PR 等操作；交接；任务箱。
- [GitHub 与 Git](references/github.md)：收件箱、仓库、议题、PR、检出和机器上的 Git 配置。
- [工作区](references/workspaces.md)：在用户机器上使用持久目录执行命令、读写文件及同步代码。
- [运行器与任务](references/runners.md)：自托管 GitHub Actions 运行器、安装以及无法启动的任务。
- [机器](references/machines.md)：添加机器、服务、容器、日志、进程、端口、文件、桌面、批量命令和计划任务。
- [云机器与虚拟机](references/cloud-and-vms.md)：DigitalOcean 云机器（会产生费用）和用户机器上的虚拟机。

每条命令均有 `--help`。`--demo` 使用模拟机器，可安全练习，不会触碰真实机器。
