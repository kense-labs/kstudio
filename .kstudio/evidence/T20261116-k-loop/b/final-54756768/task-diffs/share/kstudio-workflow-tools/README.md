--- baseline/share/kstudio-workflow-tools/README.md
+++ current/share/kstudio-workflow-tools/README.md
@@ -38,6 +38,7 @@
 `/k-wiki` → `wiki-site.py`（DeepWiki 风格静态站 → `wiki/site/index.html`）。  
 `/k-clean` → `clean-kstudio.py`（默认 dry-run，导出精确计划；删除须用 `--apply --plan <已审计划.json>`）。  
 `/k-review` → `review.py`（默认只采集；`--run` 执行项目声明的检查；`--verify <receipt.json>` 核对回执）。  
+`/k-loop` → `loop-kstudio.py`（由技能驱动同一任务持续实现与验证；helper 不启动模型、Agent 或后台进程）。  
 短报样例 → `tty-fmt.py report <席> --machine … --result … --cost …`（无值参数省略；首行聚合席位·机器·结果·代价）。
 
 每个项目须提供 `.kstudio/workflow/review-checks.json`，声明适用检查的 argv。
@@ -61,6 +62,19 @@
 清理计划可用 `--plan <新计划.json>` 指定保存位置；应用前重核内容、Git 状态和引用。
 helper 只处理可确认的生成垃圾，源码错误和无用代码由执行席审查后修改。
 
+`/k-loop` 从 `/k-task` 的具体目标、相关角色、写域与检查验收定义生成 spec。
+用 `loop-kstudio.py --root <repo> start --spec <task.json> --controller <stable-id>` 开始；
+同 task-id 再 start 会恢复原累计预算，不创建绕限的新 run。
+每次外部执行先查 `status --run <task-id>`，timeout 不得大于 `remaining_seconds`。
+用 `advance --run <task-id> --controller <id> --receipt <review-receipt.json>` 消费真实检查；
+`ready_for_review` 是评审检查点，source-bound `feedback` 拒绝后沿同 run 修复，接受后
+仅标 `task_accepted`。默认 20 次推进/反馈、7200 秒、连续 5 次无证据改善或同类失败。
+预算、seen signatures 和历史跨恢复保留；日志时间或源哈希单变不算进展。
+blocked、取消、预算与振荡停止后不会自动重启，也不提交、合并或推送。
+状态在 `.kstudio/local/loops/`；独立日志与回执在 `.kstudio/evidence/k-loop/`。
+精确 spec、feedback 与退出语义见 `docs/task-engineering-loop.md`；
+改动控制器后运行 `python3 scripts/test_k_loop.py`。
+
 `wiki-assets/` 须完整复制。生成器复用原 KRun `styles.css` 与资源，保留白色三栏、
 基础字体、颜色与间距；使用原组件优化菜单分组、标签和内容层级。若包含少量 wiki
 补充样式，复用项目 `runtime/docs/assets/` 的基础样式时也须复制。
