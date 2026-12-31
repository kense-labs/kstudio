// Kense Domain Layer: Built-in Skills (13 Kburn/Klang Skills), 12 Agent Harnesses,
// and 7-Billet Command Orchestration Write-Policy Matrix (from KCode).
// Zero I/O — formally verified with `k verify --solver builtin`.

namespace skills_catalog;

import std;

// 13 Built-in KCode/Klang skills. KTrade is maintained as a separate project.
const SKILL_COUNT: i32 = 13;

// 12 Built-in Coding Agent Harnesses (parity with KCode)
const HARNESS_COUNT: i32 = 12;

// 7-Billet Command Orchestration Roles
const BILLET_O: i32 = 0; // Commander (orchestrate_only)
const BILLET_B: i32 = 1; // Assault (code_ok)
const BILLET_R: i32 = 2; // Recon (code_ok)
const BILLET_M: i32 = 3; // Integrator (glue_ok)
const BILLET_S: i32 = 4; // Chief of Staff (docs_ok)
const BILLET_I: i32 = 5; // Intel Specialist (code_ok)
const BILLET_D: i32 = 6; // Archivist (docs_only)

// Write policy classes
const WRITE_ORCHESTRATE_ONLY: i32 = 0;
const WRITE_DOCS_ONLY:        i32 = 1;
const WRITE_GLUE_OK:          i32 = 2;
const WRITE_CODE_OK:          i32 = 3;

// Access & Sandbox permission modes (parity with KCode)
const ACCESS_SUPERVISED:        i32 = 0;
const ACCESS_AUTO_ACCEPT_EDITS: i32 = 1;
const ACCESS_AUTO:              i32 = 2;
const ACCESS_FULL:              i32 = 3;

const SANDBOX_READ_ONLY:        i32 = 0;
const SANDBOX_WORKSPACE_WRITE:  i32 = 1;
const SANDBOX_DANGER_FULL:      i32 = 2;

// Formally verified: child subagent access can NEVER exceed parent access (KCode accessCapped invariant)
fn cap_child_access(parent_access: i32, requested_access: i32) -> i32
    requires valid_p: parent_access >= ACCESS_SUPERVISED && parent_access <= ACCESS_FULL
    requires valid_r: requested_access >= ACCESS_SUPERVISED && requested_access <= ACCESS_FULL
    ensures valid_out: result >= ACCESS_SUPERVISED && result <= ACCESS_FULL
    ensures never_escalates: result <= parent_access
    ensures respects_lower: !(requested_access <= parent_access) || (result == requested_access)
{
    if requested_access > parent_access { return parent_access; }
    return requested_access;
}

// Formally verified: child subagent sandbox can NEVER exceed parent sandbox
fn cap_child_sandbox(parent_sb: i32, requested_sb: i32) -> i32
    requires valid_p: parent_sb >= SANDBOX_READ_ONLY && parent_sb <= SANDBOX_DANGER_FULL
    requires valid_r: requested_sb >= SANDBOX_READ_ONLY && requested_sb <= SANDBOX_DANGER_FULL
    ensures valid_out: result >= SANDBOX_READ_ONLY && result <= SANDBOX_DANGER_FULL
    ensures never_escalates: result <= parent_sb
{
    if requested_sb > parent_sb { return parent_sb; }
    return requested_sb;
}

// Formally verified 7-Billet write policy assignment
fn billet_write_policy(billet: i32) -> i32
    requires valid_billet: billet >= BILLET_O && billet <= BILLET_D
    ensures valid_policy: result >= WRITE_ORCHESTRATE_ONLY && result <= WRITE_CODE_OK
    ensures commander_no_code: !(billet == BILLET_O) || (result == WRITE_ORCHESTRATE_ONLY)
    ensures archivist_docs_only: !(billet == BILLET_D) || (result == WRITE_DOCS_ONLY)
{
    if billet == BILLET_O { return WRITE_ORCHESTRATE_ONLY; }
    if billet == BILLET_D || billet == BILLET_S { return WRITE_DOCS_ONLY; }
    if billet == BILLET_M { return WRITE_GLUE_OK; }
    return WRITE_CODE_OK;
}

// Formally verified: can a given billet write production source code?
fn billet_can_write_code(billet: i32) -> bool
    requires valid_billet: billet >= BILLET_O && billet <= BILLET_D
    ensures commander_blocked: !(billet == BILLET_O) || (!result)
    ensures docs_blocked: !(billet == BILLET_S || billet == BILLET_D) || (!result)
    ensures builders_allowed: !(billet == BILLET_B || billet == BILLET_R || billet == BILLET_I) || result
{
    return billet == BILLET_B || billet == BILLET_R || billet == BILLET_M || billet == BILLET_I;
}

fn skill_slug(idx: i32) -> const u8[:] {
    if idx == 0 { return "k-init"; }
    if idx == 1 { return "k-goal"; }
    if idx == 2 { return "k-plan"; }
    if idx == 3 { return "k-task"; }
    if idx == 4 { return "k-go"; }
    if idx == 5 { return "k-loop"; }
    if idx == 6 { return "k-yolo"; }
    if idx == 7 { return "k-status"; }
    if idx == 8 { return "k-progress"; }
    if idx == 9 { return "k-review"; }
    if idx == 10 { return "k-wiki"; }
    if idx == 11 { return "k-clean"; }
    if idx == 12 { return "klang"; }
    return "";
}

fn skill_desc(idx: i32, zh: bool) -> const u8[:] {
    if idx == 0 { return if zh { "初始化 Kense 项目骨架与规范" } else { "Initialize Kense project skeleton & rules" }; }
    if idx == 1 { return if zh { "设定并追踪自主工程目标与预算" } else { "Define & track autonomous engineering goal" }; }
    if idx == 2 { return if zh { "生成分阶段架构与实施计划" } else { "Draft phased architecture & execution plan" }; }
    if idx == 3 { return if zh { "拆解并分配可执行任务清单" } else { "Decompose & track actionable tasks" }; }
    if idx == 4 { return if zh { "按计划执行当前里程碑" } else { "Execute the active plan milestone" }; }
    if idx == 5 { return if zh { "持续循环迭代直到验证通过" } else { "Iterate continuously until checks pass" }; }
    if idx == 6 { return if zh { "全自动端到端交付模式" } else { "Autonomous end-to-end delivery loop" }; }
    if idx == 7 { return if zh { "生成当前项目态势简报" } else { "Generate repository & workspace sitrep" }; }
    if idx == 8 { return if zh { "汇总里程碑进度与阻塞项" } else { "Summarize milestone progress & blockers" }; }
    if idx == 9 { return if zh { "深度代码审查与缺陷/风险分析" } else { "Deep code review & defect analysis" }; }
    if idx == 10 { return if zh { "维护架构文档与知识库" } else { "Maintain architecture wiki & docs" }; }
    if idx == 11 { return if zh { "清理死代码、冗余依赖与构建垃圾" } else { "Clean dead code & stale artifacts" }; }
    if idx == 12 { return if zh { "纯 K 语言规范、形式化验证与工具链" } else { "Pure K language rules, k verify & toolchain" }; }
    return "";
}

fn skill_markdown(idx: i32) -> const u8[:] {
    if idx == 0 { return "---\nname: k-init\ndescription: Initialize a pure-K Kense workspace with k.kcl, AGENTS.md, and verification gates.\n---\n# k-init\nUse pure K (klang >= 0.8.3), declare all dependencies in `k.kcl` (zero `vendor/`), and add `k verify` contracts.\n"; }
    if idx == 1 { return "---\nname: k-goal\ndescription: Define a measurable engineering goal with explicit verification criteria and token budget.\n---\n# k-goal\nState objective, invariants, exit criteria, and verification commands before editing.\n"; }
    if idx == 2 { return "---\nname: k-plan\ndescription: Produce a minimal, phased architectural plan before implementation.\n---\n# k-plan\nRead touched code first, list all callers/tests, and break work into verifiable steps.\n"; }
    if idx == 3 { return "---\nname: k-task\ndescription: Track granular implementation and verification tasks.\n---\n# k-task\nKeep tasks atomic, testable, and anchored to exact files and commands.\n"; }
    if idx == 4 { return "---\nname: k-go\ndescription: Execute the approved plan and verify every step fail-closed.\n---\n# k-go\nImplement cleanly, run `k verify --solver builtin --stats`, unit tests, and live E2E.\n"; }
    if idx == 5 { return "---\nname: k-loop\ndescription: Run edit-verify-fix cycles until all build, proof, and test gates pass.\n---\n# k-loop\nNever weaken invariants or skip failing checks; fix root causes until green.\n"; }
    if idx == 6 { return "---\nname: k-yolo\ndescription: End-to-end autonomous execution from plan to verified delivery.\n---\n# k-yolo\nExecute all phases autonomously while preserving security, validation, and formal proofs.\n"; }
    if idx == 7 { return "---\nname: k-status\ndescription: Report current git status, open tasks, test health, and build readiness.\n---\n# k-status\nSummarize verified state concisely with file paths and command results.\n"; }
    if idx == 8 { return "---\nname: k-progress\ndescription: Summarize completed milestones and next concrete actions.\n---\n# k-progress\nDistinguish verified deliverables from remaining work.\n"; }
    if idx == 9 { return "---\nname: k-review\ndescription: Perform adversarial code review covering logic, safety, perf, and proofs.\n---\n# k-review\nInspect connected callers, boundary validation, and formal contract coverage.\n"; }
    if idx == 10 { return "---\nname: k-wiki\ndescription: Keep architecture docs and parity specifications synced with code.\n---\n# k-wiki\nDocument real behavior verified from source files.\n"; }
    if idx == 11 { return "---\nname: k-clean\ndescription: Remove dead code, unused assets, and obsolete scaffolding safely.\n---\n# k-clean\nVerify zero remaining callers and re-run full tests after deletion.\n"; }
    if idx == 12 { return "---\nname: klang\ndescription: Pure K (klang) engineering discipline, zero vendor copies, and native k verify proofs.\n---\n# klang\nWrite pure K, run `k verify <entry.k> --solver builtin --stats`, and never vendor dependencies.\n"; }
    return "";
}

fn harness_name(idx: i32) -> const u8[:] {
    if idx == 0 { return "Claude Code"; }
    if idx == 1 { return "Codex"; }
    if idx == 2 { return "Cursor"; }
    if idx == 3 { return "OpenCode"; }
    if idx == 4 { return "Devin"; }
    if idx == 5 { return "Grok"; }
    if idx == 6 { return "Hermes"; }
    if idx == 7 { return "Pi"; }
    if idx == 8 { return "Oh My Pi"; }
    if idx == 9 { return "Muse"; }
    if idx == 10 { return "fx"; }
    return "Antigravity";
}

fn harness_binary(idx: i32) -> const u8[:] {
    if idx == 0 { return "claude"; }
    if idx == 1 { return "codex"; }
    if idx == 2 { return "cursor-agent"; }
    if idx == 3 { return "opencode"; }
    if idx == 4 { return "devin"; }
    if idx == 5 { return "grok"; }
    if idx == 6 { return "hermes"; }
    if idx == 7 { return "pi"; }
    if idx == 8 { return "omp"; }
    if idx == 9 { return "muse"; }
    if idx == 10 { return "fx"; }
    return "antigravity";
}

fn billet_code(idx: i32) -> const u8[:] {
    if idx == 0 { return "O"; }
    if idx == 1 { return "B"; }
    if idx == 2 { return "R"; }
    if idx == 3 { return "M"; }
    if idx == 4 { return "S"; }
    if idx == 5 { return "I"; }
    return "D";
}

fn billet_name(idx: i32, zh: bool) -> const u8[:] {
    if idx == 0 { return if zh { "指挥官" } else { "Commander" }; }
    if idx == 1 { return if zh { "突击手" } else { "Assault" }; }
    if idx == 2 { return if zh { "侦察手" } else { "Recon" }; }
    if idx == 3 { return if zh { "集成官" } else { "Integrator" }; }
    if idx == 4 { return if zh { "参谋长" } else { "Chief of Staff" }; }
    if idx == 5 { return if zh { "情报专家" } else { "Intel Specialist" }; }
    return if zh { "归档官" } else { "Archivist" };
}
