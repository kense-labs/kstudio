# Overall goals (k-goal · S)

Updated: 2026-11-16 · by: S via /k-goal

## Overall goal

KStudio 成为用户机队上的 **默认 AI 工程控制台**：席位 · 证据 · 斜杠（`/k-*`）把工程做到**真实用户日常可装可用**；规范可复制到下游仓，而不绑死单仓路径。门禁绿是必要证据，**不是**总体达标。

## Stretch (within product)

- 指挥一句话 → 多机并行 → 证据可会合 → 无神话 Pass。  
- `/k-goal` 一题一原生表单；不扩产品边界；对用户不说「北辰」。  
- 本机可装可用之后，再抬双端/下游同一产品门禁可复跑的质量条（仍绿≠Pass）。

## Near-term hard goals

1. **本机 macOS：真实用户日常可装可用**（安装、启动、核心控制台路径可用；有证据可复跑）。  
2. 本仓 + 示范下游 inkstone：`verify-ai-eng.py --level L3` 持续绿（必要，不单独算总体达标）。  
3. 出厂 `share/kstudio-skills` / `share/kstudio-workflow-tools` 与产品 docs §4.1 一致。  
4. %≠Pass；77≠Pass；无口令不推。  
5. **Companion 浏览器对齐：** 按 [docs/browser-ux-alignment.md](../../docs/browser-ux-alignment.md) + **[KUI](https://github.com/kense-labs/KUI)** 壳（[docs/browser-kui-chrome.md](../../docs/browser-kui-chrome.md)）。spawn-only；≠整产品 Pass；不嵌 GPUI。**P0/P1 功能壳已落**；**W93–W110：KUI iframe chrome + chip/⌘L 编辑；Developer ID 签名 DMG（未公证）**。仍≠总体 Pass；公证停放。

## Non-goals

- 把下游业务产品面改写成 KStudio 产品面  
- 聊天贴 JSON 冒充用户表单  
- 用聊天涂绿 / 仅 L3 绿代替「日常可装可用」  
- 本阶段扩产品边界（新平台/邻接产品）

## Real constraints (not self-doubt)

- 部分闸门必须在真实 Windows / macOS 主机；文档仓不能假装。  
- 合 main 需用户口令。  
- 近端先打穿本机 macOS 日常可装；下游 L3/share 对齐并行保留但不冒充总体达标。

## Open turtle-soup

- Q: `/k-goal` 是否允许扩产品边界？ → A: **否**
- Q: 对用户是否说「北辰」？ → A: **否**（用总体目标/硬目标）
- Q: 表单是否可聊天贴 JSON？ → A: **否**（必须原生表单工具或一句明文）
- Q: 「默认控制台/生产可用」是日常可装可用，还是门禁绿即可？ → A: **A · 日常可装可用**
- Q: 日常可装可用才算达标；L3/门禁绿必要但不充分（绿≠Pass）？ → A: **是**
- Q: 近端先打穿本机 macOS 日常可装；下游 L3/share 仍做但不单独算总体达标？ → A: **是**

## Sources

- product docs conductor-skills §4.1 · D0017 · user纠偏 2026-11-15
- /k-goal 2026-11-16 · A → 是 → 是（日常可装；绿≠Pass；macOS 近端刀口）
