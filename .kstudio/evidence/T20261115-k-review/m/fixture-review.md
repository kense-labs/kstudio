# 新技能 forward-test：隔离 notes 项目

本记录来自 M 按 `.kstudio/skills/k-review/SKILL.md` 与 `k-clean/SKILL.md` 实际执行，不将工具回执当成语义结论。项目完全位于临时目录，未把下面的模拟漏洞归到 KStudio 或 Inkstone。

## 范围与来源

- 临时项目：`/var/folders/3d/0pn3wn612t7cs79b5ml89x440000gn/T/k-review-m-fixture-gvgsp5xj`；保留小型文件快照于 `fixture-snapshot/`。
- 默认范围：`notes_api.py` 的当前本地改动、未跟踪自定义命令与用户备份；同时读实际 `cli.py` 调用者、正例测试、重复 helper 和 AGENTS 中的 notes 根目录契约。
- `fixture-collector` = 77 / not_run；`fixture-review-run` = 0 / checks_passed；`fixture-review-verify` = 0，review_status 始终 pending。
- 全部原始 argv、退出码、日志在 `subprocess-results.json`，回执在 `fixture-snapshot/.kstudio/evidence/m-forward/`。

## 真正的评审发现（仅模拟项目）

**P1：用户 note ID 可越出 notes 根目录。** `notes_api.py:4` 直接把 note_id 拼到目录后读取；`cli.py:3` 把用户参数交给该 API。通过真实入口运行 `python3 -B cli.py ../private.txt`，退出 0 且输出 FIXTURE_PRIVATE_DATA。已有 `test_notes.py` 只检验 welcome.txt，故声明检查全绿没有覆盖拒绝路径。用户可读取服务根目录内不属于 notes 的私有文件。建议将允许根目录与解析/包含关系校验集中到现有 read_note API，在实际调用入口补 `../private.txt` 与绝对路径负例；单纯追加文字禁令无法阻止错误。

**重复实现清理建议：** `old_notes_reader.py:3` 与实际使用的 notes_api.read_note 重复；`rg` 调用者结果只有 cli.py 和 test_notes.py 导入 notes_api。这个小项目没有动态加载、反射、生成器、公开插件配置；因此可把旧 helper 列入可复核的重复清理项，执行时仍由 B/R/I 修改并跑正例/拒绝路径，M 本轮不修源码。未把“无 rg 命中”单独当成证据。

## `/k-clean` 的可审方案与实际行为

| 路径 | 证据、风险与预期 | 验证 |
| --- | --- | --- |
| notes_api.py | 已复现 P1；在共享 API 修边界，改变非法 note ID 的行为 | welcome 正例 + 越界拒绝负例 + 实际 CLI |
| old_notes_reader.py | 完整小项目调用/配置核查后的重复实现；低风险 | 调用搜索 + 同上回归 |
| .kstudio/workflow/__pycache__/orphan.pyc | 工具缓存，可重建，helper 精确计划列 delete | 仅临时仓 apply 后消失 |
| .cursor/commands/k-removed.md | 有未发布用户正文；只列 flag，保留 | apply 后仍存在 |
| user-note.orig | 未提交用户备份；只列 flag，保留 | apply 后仍存在 |
| .kstudio/evidence/historical/__pycache__/keep.pyc | 历史证据，无删除权限 | apply 后仍存在 |

临时仓的精确 plan / apply 返回 0，既有证据和用户内容都保留；没有执行任何真实仓 apply。因为这次仅删被 Git 忽略的生成 cache，源码快照没有改变，随后旧回执仍可完整性验证。原始日志标签 `fixture-source-drift-verify` 对此不准确，它不证明源码漂移；真正的改源码拒绝证据另存 `receipt-negative-results.json` 的 changed-source-refused，返回 1 / stale。

## 边界与成本

这验证技能能引导源码 + 调用者 + 正负例评审，并能把代码修复与安全垃圾计划分开。它不证明模型对任意仓库都能找全问题，也不证明实际 App 用户流程。未修改模拟项目漏洞源码，未构建真实 App/VM，未网络变更、提交或推送。没有本会话用量和已验证模型单价，成本未知。
