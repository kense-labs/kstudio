--- baseline/share/kstudio-workflow-tools/README.md
+++ current/share/kstudio-workflow-tools/README.md
@@ -3,11 +3,36 @@
 复制到任意项目的 `.kstudio/workflow/`：
 
 ```bash
-cp sitrep.py progress-scan.py wiki-site.py load-config.py sync-k-skills.py verify-ai-eng.py print-paste.sh tty-fmt.py clean-kstudio.py review.py \
-  /path/to/repo/.kstudio/workflow/
+cp ./*.py ./*.sh /path/to/repo/.kstudio/workflow/
 cp -R wiki-assets /path/to/repo/.kstudio/workflow/
 chmod +x print-paste.sh tty-fmt.py
 ```
+
+新项目优先用 `/k-init` 或从 KStudio 仓根执行初始化器：
+
+```bash
+python3 share/kstudio-workflow-tools/init-kstudio.py --root /path/to/project
+python3 share/kstudio-workflow-tools/init-kstudio.py --root /path/to/project --apply
+```
+
+默认只输出 JSON 预览；`--apply` 仅创建缺失文件，保留已有配置、目标、波次、
+证据与 `AGENTS.md`。缺失的权威技能与 Cursor 镜像会创建，自定义内容保留并报告
+冲突，不自动调用同步器覆盖。空目录无需 Git；新机队、智能体与模型均为空，
+角色停在未绑定 `planned`，产品目标等待 `/k-goal`。项目清单中的检查仅列候选，
+不运行脚本、不安装依赖、不创建 Git 仓库或分支。
+
+出厂脚本默认相对自身查找 `share/`。下游安装工具不携带来源仓的真实历史或
+私有绝对路径；从下游初始化另一项目时显式提供可携带的出厂包位置：
+
+```bash
+python3 .kstudio/workflow/init-kstudio.py --root /path/to/another-project \
+  --factory /path/to/kstudio/share --apply
+```
+
+输出 `planned`、`created_pending_verification` 或 `partial` 均不代表验收通过。
+补缺后先审冲突，再运行项目的 `sync-k-skills.py --check` 与 L3；缺 Git/HEAD 时，
+`/k-review` 的版本回执仍会拒绝执行。修改初始化器后运行
+`python3 scripts/test_k_init.py`，用真实临时项目验证，不重置既有项目。
 
 `/k-progress` → `progress-scan.py`（只吐 GOALS/refs，不发明%）。  
 `/k-wiki` → `wiki-site.py`（DeepWiki 风格静态站 → `wiki/site/index.html`）。  
