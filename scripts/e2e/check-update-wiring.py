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
    ("src/update.rs", "https://api.github.com/repos/kense-labs/kense/releases?per_page=100", "主仓产品列表"),
    ("src/update.rs", 'strip_prefix("kstudio-v")', "稳定产品 tag"),
    ("src/update.rs", "fn is_local(", "mock直连范围"),
    ("src/update.rs", "#[cfg(not(debug_assertions))]\nfn releases_url()", "生产源固定"),
    ("src/update.rs", "#[cfg(debug_assertions)]\nfn releases_url()", "debug本地源"),
    ("src/update.rs", "Source::Fallback", "历史来源可识别"),
    ("src/update.rs", "Verdict::Unconfirmed", "无法核实不能报最新"),
    ("src/update.rs", "semver::Version::parse", "严格版本比较"),
    ("src/main.rs", "Command::Updates(args)", "CLI更新命令"),
    ("src/main.rs", "update::check()", "CLI共享检测"),
    ("src/ui/mod.rs", "updates::start(engine.clone(), cx)", "启动调度"),
    ("src/ui/updates.rs", "crate::update::check_profile(&profile, force)", "手动自动共享实际配置路径"),
    ("src/ui/updates.rs", "u.gate.begin(force, Instant::now())", "共享并发槽"),
    ("src/ui/updates.rs", "u.gate.finish(generation)", "旧结果拒绝"),
    ("src/ui/updates.rs", "engine.settings().check_updates", "设置开关"),
    ("src/ui/settings.rs", "super::updates::settings_changed(*on, cx)", "设置即时唤醒"),
    ("src/ui/about.rs", "fn update_card(", "共享更新卡片"),
    ("src/ui/settings.rs", "super::about::update_card(theme,self.engine.clone(),cx)", "设置使用同一卡片"),
    ("src/ui/update_install.rs", "download::fetch(", "实际下载入口"),
    ("src/ui/update_install.rs", "install::verify(", "验证后就绪"),
    ("src/ui/update_install.rs", "install::prepare(", "用户确认准备安装"),
    ("src/ui/update_install.rs", "tx.exit_ready()", "正常退出确认"),
    ("src/ui/update_install.rs", "window.on_next_frame(", "实际绘制帧健康确认"),
    ("src/ui/update_install.rs", "acknowledge_ui(", "绑定配置健康确认"),
    ("src/ui/root.rs", "super::updates::blocking(cx)", "待确认期间阻止新资源动作"),
    ("src/ui/root.rs", "observe_global::<super::updates::Updates>", "主界面监听更新状态"),
    ("src/ui/settings.rs", "observe_global::<super::updates::Updates>", "设置卡片即时刷新"),
    ("src/update/macos.rs", '"/usr/sbin/spctl"', "平台信任检查"),
    ("src/update/macos.rs", '"-dvvv".as_ref()', "真实codesign代码摘要读取"),
    ("src/update/install.rs", "libc::RENAME_SWAP", "同卷原子交换"),
    ("src/update/install.rs", "POSIX_SPAWN_START_SUSPENDED", "启动身份持久化后才运行"),
    ("src/main.rs", "update::install::helper_entry(", "helper先于Engine处理"),
    ("src/main.rs", "update::install::child_entry(", "子进程范围检查"),
    ("src/ui/activity_bar.rs", "super::updates::get(cx).latest.is_some()", "更新提示"),
    ("src/config.rs", "check_updates: true", "默认检查设置"),
    ("src/ui/root.rs", "super::updates::check_now(", "菜单检查动作"),
    ("RELEASING.md", "kstudio-v<version>", "主仓发布约定"),
    ("scripts/prepare-main-release.py", '"--latest=false"', "不改其他产品Latest"),
    ("scripts/prepare-main-release.py", '"--draft"', "仅显式草稿"),
    ("scripts/notarize-macos.sh", "python3 scripts/notary-result.py status", "解析真实notary JSON"),
    (".github/workflows/ci.yml", "scripts/e2e/update_e2e.py", "CI本地HTTP"),
    (".github/workflows/ci.yml", "scripts/e2e/check-update-wiring.py", "CI连线门禁"),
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
