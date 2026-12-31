# 工作区和线程验收记录

本轮在 macOS 原生环境执行，K 编译器为 `k v0.9.3 (runtime 2cc3ef25422c)`。每个测试使用临时的个人配置、扩展目录和工作区。运行环境需可执行 K、Node.js 和 LLDB 调试适配器。未验证 Windows 或 Linux，也未在本记录中对 598 条记录逐项签收。

## test_settings

`tests/workspace_safety_test.k` 的同名函数通过。读取优先级从低到高为 `.vscode`、`.vsrustium`、`.rscode`、`.kstudio`。验证了继承、点分键、保存后未知嵌套字段和数字原文、注释与换行的保留，历史配置原文未更改。测试还验证了未授权时的 Shell 保护、授权后应用先前的配置，以及遇到损坏的 JSONC、无效值类型和符号链接时拒绝覆盖。

`tests/trust_controller_test.k` 中的 `test_scope_isolation` 使用实际文件核对个人字号 13、缩进 4 和工作区字号 18、缩进 2。自动写入时工作区文件未改变。将个人缩进设为 8 后，个人字号和格式化开关未被项目值替换。切换到无配置目录时恢复个人值，重开项目后恢复修改过的工作区字号 17。

## test_workspace_trust

`tests/workspace_safety_test.k` 创建仅用于测试的 JS 扩展。未授权时工作区代码无法激活且自定义语言服务器不可用。授权只适用于规范化后的当前目录，不传给子目录。真实 Node.js 宿主命令返回受信任状态，撤权后再次激活被拒且旧宿主已停止。`tests/worker_transport_e2e_test.k` 还验证了撤权并重建线程后，不能再调用旧命令或重新激活该扩展。

## test_backups

`tests/workspace_safety_test.k` 写入并枚举 40 条未命名缓冲区备份，覆盖空内容和 8 MiB 加 1 字节的文档。逐字节比较大文档，核对初始磁盘摘要，拒绝空键。此用例仅验证存储接口，窗口恢复和磁盘并发修改需另行验收。

## dap_worker

`tests/dap_worker_e2e_test.k` 读取工作区 launch.json，经真实工作线程和 LLDB 启动测试子进程。子进程核对参数中的空格、中文、引号和命令行选项，并将收到的值写回临时目录。证明断点快照可跨线程往返的用例在启动线程后添加一个已禁用断点，入队后清空发送端，再校验回传的路径、行号和禁用状态。子进程运行期间，测试按顺序发送断点新增、改名和清空请求，等每次回复后再进行下一步。检查调试适配器的路径、断点数量、状态和请求序号。使用临时源码路径，未验证实际断点命中。attach 仅验证请求字段映射，未连接外部进程。

LLDB 的子进程启动存在间歇性失败。初始等待 15 秒的测试未收到全部结果，调整为覆盖协议各阶段的 30 秒后仍曾复现。此时工作线程已返回断点并报告运行中，调试进程的参数和目录正确，但没有输出文件。独立向 LLDB 发送同一组请求成功，随后使用同一测试程序连续五次启动均成功。测试保留启动回执、断点、子进程实际写出的参数三类断言，没有自动重试。根因仍待确认，不能据最后一次通过推断启动已稳定。

接入扩展图标主题时，在外接盘 `GXF-Q-8T` 上再次复现。分别经 KStudio 调试线程和独立脚本直接调用 `lldb-dap` 启动同一测试文件。两次采样都停在 `dyld` 加载可执行文件时的 `__open`，均未写出 `child.txt`。把相同二进制复制到系统临时目录后，原测试连续三次通过，随后在全套测试中也通过。独立脚本使用临时目录的副本时，子进程写出文件并以 0 退出。采样不足以判定系统调用阻塞的根因，未调整默认测试路径、断言或等待时间。

本机证据在 `build/audit/` 下。`theme-dap-child.sample` 和 `theme-dap-direct.sample` 分别是调试线程和独立脚本的进程采样。`theme-dap-independent.log`、`theme-dap-independent-local.log` 是直接调用 LLDB 的两组日志，`theme-dap-local.log` 记录三次独立的调试线程测试。

最新文件关联回归使用原外接盘的隔离目录，隔离测试中的实际 LLDB 会话、断点变更和子进程参数均通过。见 `build/audit/assoc-suite.log`。此前偶发超时仍需跟踪。

## test_language

`tests/worker_transport_e2e_test.k` 通过实际的 K 语言服务器打开一份与磁盘内容不同的文档，连续更改并请求符号。两次请求在取回结果前复用相同槽位，两个版本的符号名均正确。独立的 test_tool 还通过 `k --jit` 验证了 4096 字节输出可以越过 2 KiB 预览长度。

## test_extension

`tests/worker_transport_e2e_test.k` 在已授权临时工作区激活真实 JS 扩展，向宿主同步 147456 个 ASCII 字符，命令返回正确长度。格式化器在正文前插入一个字符，结果超过响应队列容量，消费后逐字节校验完整内容通过。该用例还验证未作答的警告、快速选择和输入请求均返回取消，普通通知仍能传到工作线程。扩展市场联网下载未包含在此用例中。

## test_reset

`tests/worker_transport_e2e_test.k` 让自动化线程执行一个写入启动标记后等待 20 秒的子进程，在其后排队写入另一标记的命令。撤权并重建工作区线程后，运行中的命令被中止，排队标记未产生，新线程执行新命令成功。一次运行耗时 72 毫秒，测试阈值 5 秒。该用例未覆盖任务依赖编排、所有网络请求、系统级阻塞写入或并发交错。

## profile_path_test

[相对配置根测试](../tests/profile_path_test.k) 使用三个实际宿主核对配置根、扩展修改当前目录、全局与工作区持久化以及扩展自有文件与宿主记录分离。该入口会自行移除测试进程中的配置根覆盖，并在临时启动目录中运行。

## 复现

```sh
set -eu
out="$(mktemp -d)"
k verify src/domain/workspace_policy.k --solver builtin --stats
for t in workspace_safety_test dap_worker_e2e_test worker_transport_e2e_test profile_path_test
do
    k verify "tests/$t.k" --solver builtin --stats
    k build --locked --offline "tests/$t.k" -o "$out/$t"
    python3 scripts/run_isolated.py "$out/$t"
done
```

| 入口 | 函数 | 总义务 | 编译器证明 | 内置 SMT | FFI 假设 |
| --- | ---: | ---: | ---: | ---: | ---: |
| workspace_policy | 6 | 14 | 0 | 14 | 0 |
| profile_path_test | 216 | 266 | 123 | 143 | 43 |
| workspace_safety_test | 355 | 445 | 269 | 176 | 43 |
| dap_worker_e2e_test | 675 | 1335 | 1069 | 266 | 91 |
| worker_transport_e2e_test | 680 | 1325 | 1059 | 266 | 95 |

各入口均无反例、空证、弱规格、未知或失败，入口间的义务有重叠。生产契约覆盖扩展代码授权条件、Shell 长度与授权条件、备份键边界、替换区间顺序与长度，以及请求派发前的取消、关闭和退出条件。系统调用、文件持久性、线程活性及实际协议交互需依靠运行测试等其他证据。
