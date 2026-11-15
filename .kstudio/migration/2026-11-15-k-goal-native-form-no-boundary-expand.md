# Migration · `/k-goal` 纠偏落地（2026-11-15）

## 变更

- 产品 docs：`conductor-skills.md` §4.1 · `product-design-plan.md` · `ai-engineering-conformance.md` · `full-seat-utilization.md`
- ADR：**D0017** 升格为「一题一原生表单 / 不扩产品边界 / 禁聊天 JSON / 禁对用户说北辰」
- 出厂：`share/kstudio-skills/k-goal|k-clean|k-progress|k-wiki` · `GOALS.template.md`
- 工具：`share/kstudio-workflow-tools/{progress-scan,sitrep}.py` 认 `## Overall goal`（兼容 legacy North star）
- 本仓 `.kstudio`：skills sync · `GOALS.md` · Decisions 索引

## 闸门

```bash
python3 .kstudio/workflow/sync-k-skills.py
python3 .kstudio/workflow/verify-ai-eng.py --level L3
```

结果：L3 PASS（本回执写入时）。
