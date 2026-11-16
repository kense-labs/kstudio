# 项目 AI 工程初始化（/k-init）

**状态：** accepted  
**日期：** 2026-11-15  
**总控：** [product-design-plan.md](product-design-plan.md) · [技能](conductor-skills.md)（P15）· [合规](ai-engineering-conformance.md)

`/k-init` 将 KStudio 已有工程能力安装到当前项目或指定空目录。
它只建立 `.kstudio` 工程根和可发现入口，不创建业务产品、不更改产品边界。

## 项目事实与空项目

先检查 AGENTS、README、构建/依赖清单、现有 CI 与 `.kstudio`。
记录实际项目来源及候选检查，区分已有事实和待澄清项。
候选命令未经执行，不能写成通过；不能凭依赖名编造业务愿景。
空目录保留未澄清的总体目标，需要目标分析时使用 `/k-goal`。
机队、智能体、模型和运行绑定默认留空；用户配置与环境探测另计。

## 预览与补缺契约

通用工具位于 `share/kstudio-workflow-tools/init-kstudio.py`。

```bash
python3 <initializer-path>/init-kstudio.py --root <target> --factory <factory-share>
python3 <initializer-path>/init-kstudio.py --root <target> --factory <factory-share> --apply
```

默认仅输出 JSON 预览，不创建文件。`--apply` 只创建缺失内容。
出厂包只从工具真实路径旁的 share 发现，或由 `--factory` 显式指定。
不能把当前产品仓的实际 `.kstudio`、历史证据或角色绑定复制给新项目。

已有项目保留配置、自定义技能、总体目标、HEAD/活动波次、绑定及历史。
已存在文件列为 retained，冲突列为 conflicts；不提供静默覆盖或 force 初始化。
用户已要求初始化时，预览检查后的安全补缺可直接执行，无需重复确认。
用户只要求看方案时，交付预览；需要替换已有内容的冲突另作具体说明。
初始化不运行项目命令、不安装依赖、不初始化 Git、不启动应用/VM，也不提交推送。

## 发现与权威

项目建立后，`.kstudio/skills` 是项目技能权威，镜像应与保留的项目正文一致。
出厂包包含 `/k-go`、`/k-yolo`、`/k-loop` 在内的十二个工程技能；初始化只安装其能力，不启动任务循环、`/k-go` 或 `/k-yolo` 战役。
空项目尚无项目技能，可由本机原生技能目录中的全局 bootstrap 指针进入 `/k-init`。
全局入口指向出厂权威，不存放项目波次或另一份可漂移的产品正文。
技能按自身解析后的真实位置寻找 factory；共享内容不写个人机器路径。
本机各 coding agent 的发现目录由对应适配器安装；安装成功不等于原生 picker 已即时刷新。

全局入口从 factory 加载时，先读取当前项目同名权威一次；已在该项目正文中则直接继续，避免递归。
缺工程根时，仍可做已授权的只读源码分析，但须说明工具和证据限制，不自动初始化项目。

本机全局发现单独使用激活工具，默认只清点已安装且有适配器的 coding agent：

```bash
python3 <factory-share>/kstudio-workflow-tools/activate-k-skills.py
python3 <factory-share>/kstudio-workflow-tools/activate-k-skills.py --apply
python3 <factory-share>/kstudio-workflow-tools/activate-k-skills.py --check
```

项目安装副本可用 `--factory <factory-share>` 指定权威；`--agent` 可限制检测目标。
`--apply` 创建可追溯 symlink，保留已有自定义冲突，不改全局 system prompt 或 AGENTS。
原生调用形式遵守宿主：例如 Codex 的 `$k-init` / `/skills`，Cursor 的 `/k-init`。
全局激活与某个项目的 `/k-init` 分开授权，不因调用初始化技能而顺带修改所有 agent 设置。

## 结论与证明边界

工具状态为 `planned`、`created_pending_verification` 或 `partial`。
随后实际运行 sync 检查与 L3，分开记录结构验证结果和冲突。
已有自定义冲突不能通过无授权覆盖来换绿；需保留现状并说明影响。
没有 Git 的空目录可以初始化工程根，但不能伪造 `/k-review` 的版本证据。
初始化、技能可发现、L3 与产品验收分别报告，均不替代用户流程验证。
任务证据独立保存，按既有 Tasks 规则登记，不覆盖先前验收。
