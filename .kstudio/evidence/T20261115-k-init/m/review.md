# M 独立验收：/k-init 与当前任务派工

**结论：初始化与派工切片可接受，无未修的新实现阻断。** 原 T20261115-k-review 验收未改写。正式结论见 [acceptance.json](acceptance.json)，最终来源见 [source-manifest.json](source-manifest.json)。

M 按项目初始化契约实际使用工具：空且无 Git、中文与空格的目标预览零写入，apply 后 sync/L3/config 皆 0；没有创建 Git，review 缺 Git 时退出 2，不冒充版本通过。已有项目的 AGENTS、目标、配置、活动 HEAD/wave、源文件与历史证据逐文件保留；候选 package 脚本未运行；重复执行零新增；原生自定义冲突被保留并报告。独立流程见 [命令结果](independent-results.json) / [保护快照摘要](independent-summary.json)。

验收发现并已修复两项：额外已有自定义技能没有 native skill/command 镜像，导致初始化后同步检查失败；坏 factory lineage 为合法 JSON [] 时未校验形状，抛 AttributeError 且 stdout 无计划。B 已将项目技能、资源与规则纳入补缺镜像，并在来源边界验证对象形状。前后证据见 [自定义技能旧红](custom-project-skill-before.json)、[新完整流程](independent-results.json)、[坏包旧红](malformed-factory-before.json)、[坏包新拒绝](malformed-factory-after.json)。

[20 项 supplied 回归](regressions.json) 独立实跑退出 0。M 另从真实 subprocess 验证 `/k-task` helper 显式选 B 只打印 B；已读 `/k-task` 当前任务与 `/k-plan` 全项目边界，没有用无参全席默认充当任务选席，也没有启动真实模型任务。

[最终集成](integration-final.json)：三工具、九技能 factory/两仓同字节；两仓 sync 为 0；KStudio L3 为 0。Inkstone L3 为 1，保留现行业务角色 R/M/I/S 四项指引缺失，未改角色或弱化规则。较早 integration-checks.json 的 KStudio drift 是最终同步前的历史状态，已由新记录取代；保留原始证据。

未对真实项目重新初始化；未写 Tasks/MANIFEST/业务源码、HOME 或原生设置；未开分支、提交、推送、运行 App/VM 或安装依赖。仅 macOS 临时目录验收；初始化/L3不代表产品验收。全局发现另见 [激活验收](/Users/roylin/code/kense/kstudio/.kstudio/evidence/T20261115-agent-skill-activation/m/review.md)。生成/验证 token 和美元成本未知，台账由 root 统一写入。
