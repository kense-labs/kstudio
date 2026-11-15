# D0014 — 项目 `config.kcl`（P16）

- **状态：** accepted
- **日期：** 2026-11-15
- **产品权威：** `docs/project-config-kcl.md`

## 决策

1. `.kstudio/config.kcl` + `config.kcl.example`；可选 `config.local.kcl`（gitignore）。  
2. Kense KCL；`schema = "kstudio.project-config.v1"`。  
3. `load-config.py`；sitrep / print-paste 可读偏好机。  
4. prefer_* 不静默绑定 lineage。

## 否决

- 明文密钥入库。  
- 用 config 假装已绑定。  
- JSON/YAML 方言当权威。
