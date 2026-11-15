# 机器环境提示（P12）

**状态：** accepted  
**日期：** 2026-11-15  
**总控：** [product-design-plan.md](product-design-plan.md)  
**配套：** [agent-report-copy-format.md](agent-report-copy-format.md) · [ddd-product-design.md](ddd-product-design.md) · [agent-role-id-law.md](agent-role-id-law.md)

## 原则

**不同任务若需在机器环境上执行，必须向用户明示。**

编排可以晚绑定具体主机（P1），但 **不能** 让用户自己猜「这段派工该贴到哪台机器上的会话」。

## MUST

1. 指挥/规划回复里：凡任务依赖主机能力（OS、GPU、远端、专用盘），**先口头点名机器类**，再贴「发给 X」。  
2. 每块「发给 X」便签内：有一行 **`机器：…`**（人话能力类，不是协议键）。  
3. 缺机器则写清：**「先选定机器再开本会话」**。  
4. 短报可补一行 **`机器：实际用了哪台/哪类`**（便于会合）。

## MUST NOT

- 把具体 `machine_id` / 主机名写进席位模板当**默认绑定**（仍属 P1 禁止）  
- 只写席位字母、不说环境（「发给 R」却不提 Windows）  
- 用「随便哪台」掩盖真实依赖（如必须 Windows DistroVm）  
- 假装本机会话能跑异地门禁

## 怎么写（人话）

用 **能力类 / 站点类**，让用户对照舰队点选：

| 写法 | 说明 |
| --- | --- |
| `机器：需 macOS 本机（libkrun / krun-vm）` | 能力类 |
| `机器：需 Windows 主机（DistroVm 闸门）` | 能力类 |
| `机器：任意可写仓的工作机即可` | 文档席常如此 |
| `机器：与出证据的 B/R 同一可达环境，或能 checkout 其 sha 的会合机` | 会合席 |
| `机器：待你选定 — 先挑舰队里的 Win 机再粘贴` | 未绑定时 |

用户若已口头指定某机，指挥可在结论里复述：「R 贴到你说的那台 Win」。  
仍 **不要** 把主机名写进 roles 模板当永久默认。

### 与 `config.kcl`（P16）

用户在 `.kstudio/config.kcl` 为每台机填写 **`connect`（怎么连）** 与 **`use`（怎么用）** 后：

- 派工便签可追加 **`连接：`** ← `connect.command`  
- 派工便签可追加 **`用法：`** ← `use.open_session`（或 `use.summary`）  
- 私人 `host` / `workdir` 放 `config.local.kcl` + `env()`，勿明文入库  

细则与字段表：[project-config-kcl.md](project-config-kcl.md)。

## 席位文件

角色提示词 SHOULD 含简短「机器环境」说明，或 HTML 注释供脚本读取：

```html
<!-- environment: 需 macOS 本机（libkrun / krun-vm） -->
```

`print-paste.sh` 若读到该注释，须打进「发给 X」块的 `机器：` 行。

## 指挥回复顺序（叠在 P10c 上）

1. 一句结论（含：**谁要在哪类机器上跑**）  
2. 贴「发给 X」（块内含 `机器：`）  
3. 可选态势 / 代价  

## 修订记录

| 日期 | 变更 |
| --- | --- |
| 2026-11-15 | 首版 P12 |
