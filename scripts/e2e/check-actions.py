#!/usr/bin/env python3
"""Wiring gate for the action contract, with a negative self-test.

    python3 scripts/e2e/check-actions.py

The Rust value table (src/ops/action_contract.rs) is only useful if every
handler actually delegates to it. This binds each hop to source text, then
mutates every hop in memory: a gate that would still pass after its hop is
removed is itself reported as a failure. Pairs with gen-actions.py --check
(manifest drift) and the in-process Rust tests (behaviour).
"""

from __future__ import annotations

import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
MANIFEST = Path(__file__).with_name("action-contract.json")
RUST_TABLE = ROOT / "src" / "ops" / "action_contract.rs"

CONTRACTS = [
    ("src/ui/mod.rs", "NSApp().setActivationPolicy_(NSApplicationActivationPolicyAccessory)",
     "background test launches keep the LSUIElement activation policy after GPUI initialization"),
    ("src/ui/mod.rs", "if takes_focus {\n            window.activate_window();\n        }",
     "background reopen must respect the window focus policy"),
    ("src/ops/mod.rs", "pub(crate) mod action_contract;",
     "动作契约模块已接入编译"),
    ("src/ops/action_contract.rs", "pub const ACTIONS: &[ActionSpec]",
     "动作值表存在"),
    ("src/ops/action_contract.rs", "pub fn plan_action(",
     "决策纯函数存在"),
    ("src/ops/action_contract.rs", 'ActionSpec::new("schedule.delete"',
     "删除动作已登记"),
    ("src/ops/action_contract.rs", 'ActionSpec::new("service.stop"',
     "服务停止动作已登记"),
    ("src/ui/schedules.rs", "crate::ops::action_contract::{notice_spec, spec}",
     "定时任务页委托动作表"),
    ("src/ui/schedules.rs", "notify_spec(notice, cx)",
     "定时任务结果走统一通知 spec"),
    ("src/ui/schedules.rs", '"schedule.delete", cx)',
     "删除按钮传的是已登记动作 id"),
    ("src/ui/services.rs", "action_contract::needs_confirm",
     "服务页确认策略委托动作表"),
    ("src/ui/services.rs", "ActionPlan::Confirm",
     "服务动作走完整决策计划，而非只查布尔值"),
    ("src/ui/root.rs", "pub sticky: bool", "通知支持常驻"),
    ("src/ui/root.rs", 'format!("notice-dismiss-{index}")', "常驻通知有手动关闭入口"),
    ("src/ui/root.rs", "fn notify_spec(", "通知单一 spec 入口"),
    ("src/ui/root.rs", "n.sticky || n.at.elapsed()", "常驻通知不会被定时清掉"),
    ("src/ui/dialogs.rs", "confirm_icon(self.confirm_label)",
     "通用确认弹窗图标由动词决定"),
    ("src/ui/services.rs", "super::kit::confirm_inline",
     "服务页内联确认走共享组件"),
    ("src/ui/services.rs", "confirm_icon(yes)", "服务页确认图标来自契约"),
    ("src/ui/runtime.rs", "pub use crate::ops::action_contract::NoticeLevel",
     "运行时通知复用单一级别类型"),
    ("src/ui/schedules.rs", "schedule_confirm", "删除动作需二次确认"),
    ("src/ui/kit.rs", "pub fn empty_state_with_cta", "空态有 CTA 版本"),
    ("src/ui/kit.rs", "pub fn confirm_inline", "确认条有共享实现"),
    ("src/ui/logs.rs", "InputEvent::Cancel", "日志搜索支持 Esc"),
    ("src/ui/github.rs", "InputEvent::Cancel", "仓库搜索支持 Esc"),
    ("src/demo.rs", "KSTUDIO_DEMO_FROZEN", "demo 时间可冻结"),
    ("src/ui/activity.rs", "const MAX_ENTRIES: usize = super::limits::MAX_LOG_ENTRIES;",
     "日志上限已统一到共享常量"),
    ("src/ui/root.rs", '"overview" => self.navigate(Route::Overview',
     "概览页有显式深链"),
    ("src/ui/root.rs", '"ipads" => SettingsTab::Ipads', "iPads 设置可直达"),
    ("src/ui/root.rs", '"about" => SettingsTab::About', "关于设置可直达"),
    ("src/ui/root.rs", '"state" => {', "三态视图有状态预置入口"),
    ("src/ui/root.rs", "self.notify_spec(", "旧通知入口委托新语义"),
    ("src/ui/root.rs", "fn notify_hint(", "提示性错误有非 sticky 入口"),
    ("src/ui/root.rs", "self.schedule_confirm = None;", "切页时清除待确认删除"),
    ("src/ui/schedules.rs", "self.schedule_confirm = None;", "执行动作时清除待确认删除"),
    ("scripts/e2e/collect.py", "ax_retries", "AX 快照有有限重试"),
    ("scripts/e2e/collect.py", '"attempts"', "抢前台逐次记录已落盘"),
    ("scripts/e2e/collect.py", "KSTUDIO_DEMO_FROZEN", "采集支持冻结 demo"),
    ("scripts/e2e/collect.py", "state:empty", "三态视图已登记"),
    ("src/ui/root.rs", "!self.notices.is_empty()", "Esc 可关闭常驻通知"),
    ("scripts/check-runtime-icons.py", "SCAN_FILES = tuple(",
     "图标门禁覆盖全部 UI 页面"),
    ("scripts/check-runtime-icons.py", "CALL_SITES_BY_FILE",
     "act() 图标规则按文件限定，避免误报"),
    ("src/ui/limits.rs", "pub const NOTICE_TTL", "通知时长有单一常量"),
    ("src/ui/limits.rs", "pub const MAX_LOG_ENTRIES", "日志上限有单一常量"),
    ("src/ui/mod.rs", "mod limits;", "共享常量模块已接入"),
    ("src/ui/root.rs", "super::limits::NOTICE_TTL", "全局通知引用共享常量"),
    ("src/ui/runtime.rs", "super::limits::MAX_LOG_ENTRIES", "运行时日志引用共享常量"),
    ("src/ui/activity.rs", "super::limits::MAX_LOG_ENTRIES", "活动时间线引用共享常量"),
    ("src/ui/root.rs", '"power" | "monitor-password" => {', "电源与密码弹窗可直达"),
    ("src/ui/root.rs", "self.snapshot.machines.first()",
     "深链使用真实机器而非硬编码 demo 机器"),
    ("src/ui/root.rs", '"runtime-image-detail" => {', "镜像详情 Route 可直达"),
    ("src/ui/root.rs", '"runtime-build-detail" => {', "构建详情 Route 可直达"),
    ("scripts/e2e/collect.py",
     "stable, stability_rounds, stability_diff = None, 0, None",
     "稳定检测明确标记未检测而非伪造结果"),
    ("scripts/e2e/collect.py", "blank_screen", "黑屏自动判定已接入 shot_ok"),
    ("scripts/e2e/collect.py", "pixels.swift", "像素采样器已编译"),
    ("scripts/e2e/collect.py", '"84-dialog-power"', "新增弹窗已纳入采集"),
    ("src/ui/runtime_probe.rs", "pub fn apply(", "运行时机制预置层存在"),
    ("src/ui/runtime_probe.rs", "fn seed(", "机制视图有确定性注入数据"),
    ("src/ui/runtime_probe.rs", "probe_frozen = true", "注入数据会冻结后台刷新"),
    ("src/ui/runtime.rs", "pub probe_frozen: bool", "RuntimeUi 支持冻结"),
    ("src/ui/runtime.rs", "if self.probe_frozen {", "reducer 尊重冻结标志"),
    ("src/ui/root.rs", '"runtime-state" => {', "运行时机制有深链入口"),
    ("src/ui/mod.rs", "mod runtime_probe;", "机制预置模块已接入"),
    ("scripts/e2e/collect.py", '"mechanisms", False', "机制分组已纳入采集"),
    ("src/ui/kit.rs", "pub fn checkbox_box(", "共享复选框组件存在"),
    ("src/ui/runtime.rs", "kit::checkbox_box(theme, is_checked, 20.)",
     "容器表格复用共享复选框"),
    ("src/ui/runtime.rs", ".flex_row()", "通知卡为横向一行布局"),
    ("src/ui/runtime.rs", '.icon("arrow-left")', "搜索收起按钮有独立图标"),
    ("src/ui/runtime.rs", 'BoxFilter::Running, "circle-check"',
     "状态筛选图标与批量动作图标区分"),
    ("src/ui/runtime.rs", '"image_cta_clear"', "搜索无匹配空态有清除 CTA"),
    ("src/ui/runtime.rs", '"cta-build_cta_go"', "最近构建空态有跳转 CTA"),
    ("src/ui/runtime.rs", "显示 {}/{} 个镜像", "过滤态显示匹配数与总数"),
    ("src/ui/runtime.rs", "runtime-modal-scroll", "弹窗滚动区与固定 footer 分离"),
    ("src/ui/runtime.rs", "sections.insert(", "通知卡置于页面顶部"),
    ("src/ui/runtime.rs", "fn runtime_action_id(", "运行时 argv 映射到动作契约"),
    # The keyboard loop lives in root.rs, not runtime.rs: these bindings must
    # never be dropped silently (a regression would be invisible to screenshots).
    ("src/ui/root.rs", 'KeyBinding::new("escape", Dismiss', "Esc 分级关闭"),
    ("src/ui/root.rs", 'KeyBinding::new("secondary-shift-f", FocusRuntimeSearch',
     "⌘⇧F 聚焦运行时搜索"),
    ("src/ui/root.rs", 'KeyBinding::new("alt-down", RuntimeNextPage',
     "⌥↓ 运行时翻页"),
    ("src/ui/root.rs", "fn dismiss(&mut self", "Esc 分级处理器存在"),
    ("src/ui/runtime.rs", "fn validate_run_form(", "Run 表单字段级校验"),
    ("src/ui/root.rs", "pub(super) notices: Vec<Notice>", "窗口 Toast 队列"),
    ("src/ui/runtime.rs", "个当前不可见", "批量跨页勾选提示"),
    ("src/ui/runtime.rs", "matches_query(&query, &[key.as_str(), value.as_str()])",
     "系统页响应共享搜索"),
    ("src/ui/runtime.rs", "fn commit_tag_draft(", "多值字段提交单一路径"),
    ("src/ui/runtime.rs", "pub fn tag_error(", "多值字段格式校验"),
    ("src/ui/runtime.rs", 'format!("tag-add-{key}")', "多值字段显式添加按钮"),
    ("src/ui/runtime.rs", 'id("runtime-batch-bar")', "底部悬浮批量操作条"),
    ("src/ui/root.rs", "fn batch_bar_visible(", "Toast 避让悬浮条"),
    ("src/ui/runtime.rs", "d.pb(px(96.))", "悬浮条可见时页面底部留白"),
    ("src/ui/dialogs.rs", 'id(("ns-crumb", i))', "目录面包屑逐级可点"),
    ("src/ui/dialogs.rs", "ns-use-here", "使用当前文件夹动作"),
    ("src/ui/dialogs.rs", "ns-use-now", "首屏使用当前位置动作"),
    ("src/ui/dialogs.rs", "fn folder_browser_message(", "目录浏览器所有状态统一外壳"),
    ("src/ui/dialogs.rs", 'label(&theme, "最近使用")', "最近使用分组标题"),
    (".github/workflows/ci.yml", "gen-actions.py --check", "CI 跑清单漂移门禁"),
    (".github/workflows/ci.yml", "check-actions.py", "CI 跑连线门禁"),
]

FORBIDDEN = [
    ("src/ui/services.rs", 'matches!(action, "stop" | "restart"',
     "确认集合不得硬编码在页面里"),
    ("src/ui/schedules.rs", '"delete", cx)', "删除动作用裸字符串"),
    ("src/ui/schedules.rs", '"run", cx)', "运行动作用裸字符串"),
    ("src/ui/root.rs", ".is_some_and(|n| n.at.elapsed() > Duration::from_secs(6))",
     "通知不得无条件 6s 清除"),
    ("src/ui/root.rs", "text: text.into(),", "通知不得绕过 spec 单一入口"),
    ("src/ui/dialogs.rs", '.icon("trash-2")', "确认按钮不得固定垃圾箱图标"),
    ("src/ui/services.rs", ".icon(yes_icon)", "服务页不得用散落的图标字面量"),
    ("src/ui/activity.rs", "MAX_ENTRIES: usize = 300", "日志上限不得回退"),
    ("src/ui/activity.rs", "const MAX_ENTRIES: usize = 200;", "日志上限不得硬编码"),
    ("src/ui/root.rs", "Duration::from_secs(6) && !n.sticky", "通知时长不得硬编码"),
    ("src/ui/runtime.rs", "len() > 200", "运行时日志上限不得硬编码"),
    ("src/ui/root.rs", '"forge" } else { arg }', "深链不得硬编码 demo 机器"),
    ("src/ui/input.rs", "word_start(t, t.len()),\n            14,", "词边界测试期望不得回退到过时值"),
    ("src/ui/runtime_probe.rs", "runtime_execute(", "机制预置不得执行真实命令"),
    ("src/ui/runtime_probe.rs", "load_detail(", "机制预置不得触发真实 kbox 查询"),
    ("src/ui/runtime_probe.rs", "select_image(", "机制预置不得触发真实镜像查询"),
    ("src/ui/runtime.rs", 'child(if is_checked { "✓" } else { "" })',
     "不得回退到看不见勾的手写复选框"),
    ("src/ui/runtime.rs", '("运行中", BoxFilter::Running, "play")',
     "状态筛选不得复用启动动作图标"),
    ("src/ui/runtime.rs", '"输入后回车添加（可逗号分隔）"',
     "多值字段不得回退到四个相同占位"),
    ("src/ui/runtime.rs", "sections.push(self.box_batch_bar(",
     "批量条不得回退到内容流中"),
    ("src/ui/dialogs.rs", 'format!("{here} 中的文件夹")',
     "文件夹选择器不得回退到单行标题加向上箭头"),
    ("src/ui/runtime.rs", '"{} 个镜像 · {}"', "过滤态不得只显示库存总数"),
    ("src/ui/runtime.rs", 'if !searching {\n                body = body.child(self.empty_cta(theme, "拉取镜像"',
     "搜索无匹配空态不得没有下一步动作"),
]


# Wired actions must never silently disappear: losing a production handler
# that delegates to the contract is a real regression, even though the pure
# function tests would still pass.
MIN_WIRED = 25


def violations(texts: dict[str, str]) -> list[str]:
    errors = []
    for path, needle, why in CONTRACTS:
        if needle not in texts[path]:
            errors.append(f"{path}: {why} (missing: {needle!r})")
    for path, needle, why in FORBIDDEN:
        if needle in texts[path]:
            errors.append(f"{path}: {why} (found: {needle!r})")
    try:
        rows = json.loads(texts[str(MANIFEST.relative_to(ROOT))])["actions"]
        table = texts["src/ops/action_contract.rs"]
        for row in rows:
            if f'ActionSpec::new("{row["id"]}"' not in table:
                errors.append(f"清单中的 {row['id']} 不在 Rust 动作表里")
            if not row["verb"]:
                errors.append(f"{row['id']} 缺少具体动词")
        wired = sum(1 for r in rows if r.get("wired"))
        if wired < MIN_WIRED:
            errors.append(f"动作接入回退: {wired} < {MIN_WIRED} 个已接入 UI")
    except (KeyError, json.JSONDecodeError) as exc:
        errors.append(f"动作清单无法解析: {exc}")
    return errors


def self_test(texts: dict[str, str]) -> str | None:
    """Delete or inject every hop; the gate must notice each mutation."""
    for path, needle, why in CONTRACTS:
        mutated = dict(texts)
        mutated[path] = texts[path].replace(needle, "")
        if not any(why in e for e in violations(mutated)):
            return f"负向测试失效：删掉「{why}」后门禁没有报警"
    for path, needle, why in FORBIDDEN:
        mutated = dict(texts)
        mutated[path] = texts[path] + "\n" + needle
        if not any(why in e for e in violations(mutated)):
            return f"负向测试失效：加入「{why}」后门禁没有报警"
    return None


def main() -> int:
    paths = {p for p, _, _ in CONTRACTS} | {p for p, _, _ in FORBIDDEN}
    paths |= {"src/ops/action_contract.rs", str(MANIFEST.relative_to(ROOT))}
    texts = {}
    for rel in sorted(paths):
        path = ROOT / rel
        if not path.is_file():
            print(f"FAIL  missing file: {rel}")
            return 1
        texts[rel] = path.read_text(encoding="utf-8")

    errors = violations(texts)
    problem = self_test(texts)
    if problem:
        errors.append(problem)

    drift = subprocess.run(
        [sys.executable, str(Path(__file__).with_name("gen-actions.py")), "--check"],
        cwd=ROOT, capture_output=True, text=True, timeout=60,
    )
    if drift.returncode != 0:
        errors.append(f"动作清单与 Rust 表漂移: {drift.stderr.strip() or drift.stdout.strip()}")

    if errors:
        for error in errors:
            print(f"FAIL  {error}")
        return 1
    rows = json.loads(MANIFEST.read_text(encoding="utf-8"))["actions"]
    wired = sum(1 for r in rows if r.get("wired"))
    print(f"OK  {len(CONTRACTS)} wiring contracts, {len(FORBIDDEN)} forbidden hooks, "
          f"{len(rows)} contracts ({wired} wired into UI, "
          f"{len(rows) - wired} contract-only), negative self-test passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
