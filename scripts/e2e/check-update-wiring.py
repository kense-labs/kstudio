#!/usr/bin/env python3
"""Static wiring contract for the KStudio update check.

    python3 scripts/e2e/check-update-wiring.py

The GUI half (About card, gear dot, settings switch) cannot be asserted from a
headless process, so this binds every hop of the chain to source text. Every
contract is also negated in memory, so a check that would pass even when its hop
disappears is itself reported as a failure.

Pairs with update_e2e.py, which drives the real CLI binary against a local mock
of the kense-labs/kense releases API.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

CONTRACTS = [
    ("src/update.rs", "https://api.github.com/repos/kense-labs/kense/releases?per_page=100",
     "检查 kense 主仓 release 列表，取满一页"),
    ("src/update.rs", 'strip_prefix("kstudio-v")',
     "只认 kstudio-v tag，不会被 kbox release 干扰"),
    ("src/update.rs", "fn is_local(",
     "本地 mock 走直连，不被系统代理接管"),
    ("src/update.rs", "#[cfg(not(debug_assertions))]\nfn releases_url()",
     "release 构建忽略环境变量覆盖"),
    ("src/update.rs", "#[cfg(debug_assertions)]\nfn releases_url()",
     "debug 构建可注入本地 mock"),
    ("src/main.rs", "Command::Updates(args)", "CLI 注册 updates 命令"),
    ("src/main.rs", "update::check()", "CLI 调用后台检查"),
    ("src/ui/mod.rs", "updates::start(engine.clone(), cx)", "GUI 启动时开启定时检查"),
    ("src/ui/updates.rs", "crate::update::check()", "定时检查走缓存路径"),
    ("src/ui/updates.rs", "crate::update::check_force()", "手动检查走强制路径"),
    ("src/ui/updates.rs", "engine.settings().check_updates", "设置开关生效"),
    ("src/ui/about.rs", "fn update_card(", "关于页有更新卡片"),
    ("src/ui/about.rs", '"KStudio {} 已发布"', "卡片显示新版本"),
    ("src/ui/about.rs", 'Button::new("update-download", "下载")', "卡片有下载按钮"),
    ("src/ui/about.rs", 'Button::new("update-notes", "更新内容")', "卡片有发布页链接"),
    ("src/ui/about.rs", "super::updates::check_now(", "检查更新按钮触发手动检查"),
    ("src/ui/activity_bar.rs", "super::updates::get(cx).latest.is_some()",
     "有新版本时齿轮显示红点"),
    ("src/ui/settings.rs", "s.check_updates = *on", "设置页可开关"),
    ("src/config.rs", "check_updates: true", "默认开启检查"),
    ("src/ui/root.rs", "super::updates::check_now(", "命令面板的检查更新动作"),
    ("RELEASING.md", "kstudio-v<version>", "发布文档保留主仓 tag 前缀约定"),
    (".github/workflows/ci.yml", "scripts/e2e/update_e2e.py", "CI 跑更新 E2E"),
    (".github/workflows/ci.yml", "scripts/e2e/check-update-wiring.py", "CI 跑连线契约"),
]

FORBIDDEN = [
    ("src/update.rs", 'header("Authorization"', "更新检查不得携带凭据"),
    ("src/update.rs", 'header("Cookie"', "更新检查不得携带 Cookie"),
]


def ttl_seconds(text: str) -> int:
    match = re.search(r"const TTL: u64 = (\d+)\s*\*\s*(\d+);", text)
    assert match, "src/update.rs 里找不到 TTL"
    return int(match.group(1)) * int(match.group(2))


def poll_seconds(text: str) -> int:
    match = re.search(
        r"const EVERY: Duration = Duration::from_secs\((\d+)\s*\*\s*(\d+)\s*\*\s*(\d+)\);",
        text,
    )
    assert match, "src/ui/updates.rs 里找不到轮询周期"
    return int(match.group(1)) * int(match.group(2)) * int(match.group(3))


def violations(texts) -> list[str]:
    errors = []
    for f, needle, why in CONTRACTS:
        if needle not in texts[f]:
            errors.append(f"{f}: {why} (missing: {needle!r})")
    for f, needle, why in FORBIDDEN:
        if needle in texts[f]:
            errors.append(f"{f}: {why} (found: {needle!r})")
    ttl, poll = ttl_seconds(texts["src/update.rs"]), poll_seconds(texts["src/ui/updates.rs"])
    if ttl != poll:
        errors.append(f"TTL ({ttl}s) 与 UI 轮询周期 ({poll}s) 不一致")
    return errors


def self_test(texts) -> str | None:
    """Remove (or inject) each hop in memory; the gate must notice every time."""
    for f, needle, why in CONTRACTS:
        mutated = dict(texts)
        mutated[f] = texts[f].replace(needle, "")
        if not any(why in e for e in violations(mutated)):
            return f"负向测试失效：删掉「{why}」后门禁没有报警"
    for f, needle, why in FORBIDDEN:
        mutated = dict(texts)
        mutated[f] = texts[f] + "\n" + needle
        if not any(why in e for e in violations(mutated)):
            return f"负向测试失效：加入「{why}」后门禁没有报警"
    return None


def main() -> int:
    files = sorted({f for f, _, _ in CONTRACTS} | {f for f, _, _ in FORBIDDEN}
                   | {"src/ui/updates.rs"})
    texts = {}
    for f in files:
        path = ROOT / f
        if not path.is_file():
            print(f"FAIL  missing file: {f}")
            return 1
        texts[f] = path.read_text(encoding="utf-8")

    errors = violations(texts)
    problem = self_test(texts)
    if problem:
        errors.append(problem)
    if errors:
        for error in errors:
            print(f"FAIL  {error}")
        return 1
    print(f"OK  {len(CONTRACTS)} wiring contracts, {len(FORBIDDEN)} forbidden hooks, "
          f"TTL = poll interval ({ttl_seconds(texts['src/update.rs'])}s), "
          "negative self-test passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
