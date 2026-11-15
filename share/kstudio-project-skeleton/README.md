# `.kstudio` 项目骨架（产品参考）

打开空仓时可复制本树为起点。稳定核可空文件占位；扩展带可选。

```text
.kstudio/
  MANIFEST.json
  skills/                 # P15: copy from share/kstudio-skills/
    k-status/
    k-plan/
    k-task/
  config.kcl.example      # P16: copy from share/kstudio-config/
  config.kcl              # optional committed prefs (no secrets)
  workflows/
    prefs.toml
    instances/
    templates/
  workflow/               # copy scripts from share/kstudio-workflow-tools/
    HEAD
    billets.json
    print-paste.sh
    sitrep.py
    load-config.py
    sync-k-skills.py
    verify-ai-eng.py
    waves/
  evidence/
  wiki/
  lanes/
  extensions/
  contexts/
  local/                  # gitignore
  config.local.kcl        # gitignore overlay
```

```bash
cp -R share/kstudio-skills/k-* <repo>/.kstudio/skills/
cp share/kstudio-config/config.kcl.example <repo>/.kstudio/
cp share/kstudio-workflow-tools/* <repo>/.kstudio/workflow/
python3 <repo>/.kstudio/workflow/sync-k-skills.py
python3 <repo>/.kstudio/workflow/verify-ai-eng.py --level L3 --root <repo>
```

每次最终完成短报前，按 [wiki/Tasks.md](wiki/Tasks.md) 登记任务、实际产物与验证；并行时由指定台账写入者汇总，分任务保留旧验收。此处仅提供空台账，不复制 KStudio 历史。

语义与扩展规则见 `docs/product-design-plan.md` §4 · `docs/ddd-product-design.md` §5 · `docs/ai-engineering-conformance.md`。
