---
name: k-clean
description: >-
  Merge-seat (M) cleanup: tidy project and .kstudio AI-eng files, remove
  outdated orphans, re-sync k-* skills, keep the tree merge-ready. Use when
  the user runs /k-clean, or asks to clean, declutter, 整理, 清过时文件, or
  make the repo tidy before merge. Prefer dry-run first. Does not delete
  evidence of Pass or rewrite business features. Never force-push.
---

# k-clean

Slash: **`/k-clean`**  
Norm: `docs/conductor-skills.md` (P15) · seat **M**（会合：收口前场地干净）· P9 / P14.  
Helper: `python3 .kstudio/workflow/clean-kstudio.py`（默认 dry-run）。

## Stance (MUST)

1. Act as **M** this turn: inventory → propose → clean → re-verify.  
2. **Dry-run first** unless the user said「直接删 / apply / 执行清理」.  
3. Prefer deleting **orphans / duplicates / deprecated aliases / junk** over rewriting history.  
4. MUST NOT delete: lineage.json、timeline、有证据引用的 handoff、`GOALS.md` 总体目标正文、已入库的 Pass 证据索引所指向且仍被引用的路径（可标「归档建议」）。  
5. MUST NOT: `git push --force`、改业务功能逻辑、无确认的大规模 `rm -rf`。  
6. O still does not write business source; M MAY touch `.kstudio/**`、明显垃圾、与权威 skill 漂移的 `.cursor` 副本。

## Scope

| 区 | 清理什么 |
| --- | --- |
| AI 工程 | 废弃 skill 名（历史别名）、`.cursor/skills|commands` 与权威漂移、空 `__pycache__`、重复 migration 草稿、过期 HOLD 已关闭且 STATUS/lineage 已吸收的副本（先列表） |
| 项目树 | 明显临时文件（`*.orig`、编辑器备份、空 `.DS_Store` 堆积）、明确标注 obsolete 的 stub；**不要**误删 `src/` 产品代码 |
| 同步 | 跑 `sync-k-skills.py` 使 `/k-*` 与 `.kstudio/skills` 一致 |
| 闸门 | 清理后 `verify-ai-eng.py --level L3` |

## Steps (MUST)

1. Sitrep + dry-run:

```bash
python3 .kstudio/workflow/sitrep.py
python3 .kstudio/workflow/clean-kstudio.py
# or: python3 .kstudio/workflow/clean-kstudio.py --apply   # only after user OK
```

2. In the same reply, show a **清理清单**（保留 / 删除 / 归档建议 / 风险）.  
3. If user has not approved deletes: stop after dry-run and ask one yes/no：「按清单 apply？」  
4. On apply: run cleaner with `--apply`, then:

```bash
python3 .kstudio/workflow/sync-k-skills.py
python3 .kstudio/workflow/verify-ai-eng.py --level L3
```

5. Append a short receipt under `.kstudio/migration/`（日期-k-clean.md）or note in wave STATUS：删了什么、保留了什么。  
6. Reply TTY: 结论 → 已删/保留 → verify 结果 → 是否还需 `/k-plan` 收口。勿贴「发给 O」。

## Safe defaults (cleaner)

- Remove: `.kstudio/**/__pycache__`、权威外的废弃 `k-progress`、与 `.kstudio/skills` 不一致的可再生成 `.cursor/skills|commands`（先 sync 重建）  
- Flag only: closed HOLD 全文、旧波次 roles、大证据目录（只报路径，默认不删）  
- Never touch: `.git/`、密钥文件、`config.local.kcl` 内容（可提示移出误入库）

## Not this skill

- 定总体目标 → `/k-goal`  
- 下一任务派工 → `/k-plan` / `/k-task`  
- 只看进度 → `/k-status`  
- 疑难根因 → **I**
