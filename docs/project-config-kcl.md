# 项目配置 `config.kcl`（AI 工程）

**状态：** accepted  
**日期：** 2026-11-15  
**原则编号：P16**  
**总控：** [product-design-plan.md](product-design-plan.md)  
**语法：** [Kense KCL](https://github.com/kense-labs/kcl)（块 / 属性 / `env()`）  
**配套：** [environment-prompt.md](environment-prompt.md)（P12）· [ddd-product-design.md](ddd-product-design.md)（晚绑定）

## 1. 问题

用户需要在**任意启用 `.kstudio` 的仓库**里声明自己常用的 **机器（舰队）**、**怎么连上**、**连上后怎么用**、**智能体 / 模型**，以及席位偏好，供指挥派工（`机器：` / `连接：` / `用法：`）与绑定提示使用。  
不得把密钥写进模板默认；不得静默 fallback 成「未配置也假装已绑定」（P1 / D0003）。

## 2. 原则 P16

**项目 `.kstudio` MUST 支持 `config.kcl`（Kense KCL），供用户配置机队（含连接与用法说明）、模型与席位偏好；密钥 MUST 经 `env()`；模板仍晚绑定。**

| MUST | MUST NOT |
| --- | --- |
| 路径 `.kstudio/config.kcl`（权威） | 把 API Key / 密码明文写进入库配置 |
| 语法为 Kense KCL；`schema = "kstudio.project-config.v1"` | 另造不兼容方言当权威 |
| 每台常用机 SHOULD 写 `connect` + `use`（人话可跟做） | 只写 `class` 却让用户猜 SSH/路径 |
| 出厂 `config.kcl.example` 无密钥、无下游业务硬路径 | 用 config 静默填模板 `agent_id`/`environment_ref` |
| 可选 `.kstudio/config.local.kcl` 覆盖（本机 host/workdir，宜 gitignore） | 把 local 覆盖当唯一真相且无 example |
| 指挥/skill/`sitrep`/`print-paste` 可读配置生成人话 | 配置缺失时假装已绑定 |

## 3. 文件布局

```text
.kstudio/
  config.kcl              # 项目共享（可入库；无密钥）
  config.kcl.example      # 出厂样例（MUST 有一份可复制）
  config.local.kcl        # 可选本机覆盖（SHOULD gitignore；放私人 host/workdir）
  local/                  # 其它本机垃圾；勿把唯一配置只放这里
```

出厂复制：[`share/kstudio-config/config.kcl.example`](../share/kstudio-config/config.kcl.example)。  
合并顺序（后者覆盖同名键）：`config.kcl.example`（仅当无 `config.kcl`）→ `config.kcl` → `config.local.kcl`。

## 4. 文档形状（逻辑 schema）

```kcl
schema = "kstudio.project-config.v1"

fleet {
  machine "mac-dev" {
    class = "macos-desktop"          # 能力类（P12）
    label = "macOS 本机开发机"       # 派工「机器：」人话
    notes = "主实现 / 本地 verify"

    # —— 怎么连上（给人 / 给智能体照做）——
    connect {
      via = "local"                  # local | ssh | tailscale | rdp | kstudio | other
      # host / user / port：远端才需要；敏感值用 env() 或放 config.local.kcl
      # host = env("DEV_HOST")
      # user = "me"
      # port = 22
      command = "本机终端；仓根即此仓库"   # 一条可复制的「打开通道」说明或命令
      workdir = "."                      # 该机上的仓库路径（相对或绝对）
    }

    # —— 连上后怎么用 ——
    use {
      summary = "在仓根开 Agent 会话，跑本地测试与 verify"
      open_session = "Cursor 打开本仓 → 新 Agent；或终端 cd 到 workdir"
      typical = "python3 .kstudio/workflow/verify-ai-eng.py --level L3"
      verify = "短报贴证据路径；会合机能 checkout 的 sha"
      dont = "无口令不推 main；不要假装已绑远端机"
    }
  }

  machine "win-gates" {
    class = "windows-desktop"
    label = "Windows 开发 / 闸门机"
    notes = "侧翼；按你的真实 SSH 别名改 connect"

    connect {
      via = "ssh"
      host = "win-gates"                 # ~/.ssh/config Host 别名，或 Tailscale 名
      user = "you"
      command = "ssh win-gates"
      workdir = "C:/code/your-repo"      # 远端仓根；私人路径可挪到 config.local.kcl
    }

    use {
      summary = "SSH 上去后在 workdir 开终端 / Remote Agent"
      open_session = "先 ssh → cd workdir → 开 Cursor Remote-SSH 或本机 Agent"
      typical = "按席位脚本 / accept 闸门执行（项目自定）"
      verify = "证据落到会合机可达路径或回传 handoff"
      dont = "密码勿写进本文件；用 ssh-agent / 系统凭据"
    }
  }
}

agents {
  agent "cursor" {
    kind = "cursor"
    label = "Cursor Agent"
  }
}

models {
  model "default" {
    id = "default"
    label = "日常实现"
  }
  model "investigate" {
    id = "strong"
    label = "疑难强模型"
  }
}

prefs {
  role "B" {
    prefer_machine = "mac-dev"
    prefer_model = "default"
  }
  role "R" {
    prefer_machine = "win-gates"
  }
}

# secrets — only via env(), never literals
# providers "openai" {
#   api_key = env("OPENAI_API_KEY")
# }
```

### 字段语义

| 块 / 字段 | 含义 |
| --- | --- |
| `fleet.machine.<id>` | 舰队条目 id（稳定短名，供 `prefer_machine` 引用） |
| `class` | 能力类（P12）；如 `macos-desktop` / `windows-distrovm` / `any-writable` |
| `label` | 派工「机器：」主文案 |
| `notes` | 给人看的备注（≠ 连接步骤） |
| `connect.via` | 通道类型：`local` / `ssh` / `tailscale` / `rdp` / `kstudio` / `other` |
| `connect.host` | 主机名、SSH Host 别名、Tailscale 名；可 `env("…")` |
| `connect.user` / `port` | 可选登录用户与端口 |
| `connect.command` | **一条**打开通道的命令或人话（派工「连接：」优先用它） |
| `connect.workdir` | 该机上的仓库根路径 |
| `use.summary` | 一句话：这台机干什么 |
| `use.open_session` | 如何开 Agent / 终端会话 |
| `use.typical` | 典型命令或脚本入口 |
| `use.verify` | 如何收证据 / 何算跑通 |
| `use.dont` | 禁止事项（口令、误用能力类等） |
| `agents` / `models` / `prefs` | 智能体种类、模型标签、席位 `prefer_*` |

`prefer_*` 只是**用户偏好提示**：指挥写「发给 X」时可引用 `label` / `connect` / `use`；**不得**在未获用户确认时写成 lineage 已绑定。

### 本机覆盖示例（`config.local.kcl`）

```kcl
fleet {
  machine "win-gates" {
    connect {
      host = env("WIN_GATES_HOST")
      user = env("WIN_GATES_USER")
      workdir = "D:/work/inkstone"
      command = "ssh win-gates"
    }
  }
}
```

## 5. 工具面

| 工具 | 行为 |
| --- | --- |
| `workflow/load-config.py` | 解析合并 → JSON；`--machine <id>` 打机器卡片；`--role` 含连接/用法摘要 |
| `workflow/sitrep.py` | `fleet` 摘要含 `via` / `command` / `use.summary` |
| `print-paste.sh` / **k-task** | `机器：` ← label；有则追加 `连接：` / `用法：` |
| `verify-ai-eng.py` L3 | MUST 有 `config.kcl.example`；配置可解析且 `schema` 正确 |

完整 schema 入院（Rust `kense-kcl`）由 KStudio App 后续接入；Python 加载器承认本文档形状子集即可。

## 6. 修订

| 日期 | 说明 |
| --- | --- |
| 2026-11-15 | 首版 P16：`config.kcl` 机队/模型/席位偏好 |
| 2026-11-15 | **机器 `connect` + `use`：** 怎么连、怎么用写入配置与派工便签 |
