#!/usr/bin/env python3
"""Runtime parity contract.

A cheap, stdlib-only guard (like scripts/check-brand-icons.py) that keeps the
single-backend kbox runtime layer, the GUI, the CLI and MCP from drifting apart.
It checks that the pieces exist and that the cross-layer names still match;
behaviour is covered by the Rust unit tests.

Run: python3 scripts/check-runtime-parity.py
"""

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

CHECKS: list[tuple[str, list[str]]] = [
    (
        "src/runtime/model.rs",
        [
            "pub fn tabs_for",
            "pub fn from_kbox",
            'pub const BACKEND_LABEL: &str = "kbox"',
            "pub fn parse_size",
            "pub fn human_bytes",
            "ResourceKind::Containers",
            "ResourceKind::Images",
            "ResourceKind::Volumes",
            "ResourceKind::Networks",
            "ResourceKind::Builds",
        ],
    ),
    (
        "src/runtime/history.rs",
        [
            "build-history.json",
            "MAX_RECORDS",
            "write_atomic",
            "pub fn append",
            "pub fn load_from",
        ],
    ),
    (
        "src/runtime/mod.rs",
        [
            "pub async fn collect_inventory",
            "pub fn format_inventory",
            "Capabilities::kbox()",
            "BACKEND_LABEL",
            "kbox::collect_core()",
            "kbox::collect_full()",
        ],
    ),
    (
        "src/main.rs",
        ["mod runtime;", "Runtime(RuntimeArgs)", "crate::runtime::collect_inventory()"],
    ),
    (
        "src/mcp.rs",
        [
            '"runtime_inventory"',
            '"runtime_summary"',
            '"runtime_capabilities"',
            '"runtime_build_history"',
            "crate::runtime::collect_inventory()",
            "crate::runtime::BACKEND_LABEL",
        ],
    ),
    (
        "src/ui/runtime.rs",
        [
            "RuntimePage::Commands",
            "runtime_detail_list",
            "commands_page",
            "pub build_history: crate::runtime::BuildHistory",
            "resize_detail_pane",
            "DraggedDetailPane",
            "MenuTarget::RuntimeResource",
            "search_expanded",
            "table_card_impl",
            "checked_sub(1)",
            "super::table::data_cells",
            "image-copy-export",
            "runtime_command_groups",
            '"kbox ps -a --format json"',
            '"kbox 清单与运行"',
            "runtime-sort-menu",
            "fn enum_field",
            "fn number_field",
            "fn run_flag_value",
            "MenuTarget::RuntimeSort",
            "没有匹配的命令",
            "没有匹配的容器",
            "没有匹配的镜像",
            ".icon(icon)",
            "last_refresh",
            "最后更新",
            "条命令 · kbox",
            "个镜像",
            "this.runtime.apply_refresh(version, patch)",
            "pub fn action_icon",
            "crate::runtime::BACKEND_LABEL",
            "kbox::parse_event(&line)",
            "let tab_icon",
            "[DetailTab::Overview, DetailTab::Logs, DetailTab::Stats]",
            "let follow_icon",
            '.icon("trash-2")',
        ],
    ),
    (
        "src/ui/root.rs",
        [
            "DraggedDetailPane",
            "impl Render for DraggedDetailPane",
            '"commands" => RuntimePage::Commands',
            "set_run_form_field",
            '"presets"',
            "commands:search",
        ],
    ),
    (
        "src/ui/menu.rs",
        [
            "RuntimeResource",
            "RuntimeSort",
            "显示已停止容器",
            "Action::CopyUrl",
        ],
    ),
    (
        "src/ui/table.rs",
        [
            "pub fn column",
            "pub fn header_cell",
            "pub fn data_cells",
            "pub fn row_container",
            "pub fn title_row",
        ],
    ),
    (
        "scripts/e2e/collect.py",
        ["--all", "KStudioRunner.app", "probe-log.json", "frontmost_to_kstudio"],
    ),
    (
        "scripts/e2e/probe.swift",
        ["NSWorkspace", "CGEvent"],
    ),
    ("README.md", ["kstudio runtime", "build-history.json"]),
    (".github/workflows/ci.yml", ["check-runtime-parity.py"]),
]


def main() -> int:
    errors: list[str] = []
    for relative, needles in CHECKS:
        path = ROOT / relative
        if not path.is_file():
            errors.append(f"missing file: {relative}")
            continue
        text = path.read_text(encoding="utf-8")
        for needle in needles:
            if needle not in text:
                errors.append(f"{relative}: missing {needle!r}")

    # The command cheat sheet is a kbox product surface: no other engine's
    # CLI may appear in it.
    runtime_src = (ROOT / "src/ui/runtime.rs").read_text(encoding="utf-8")
    start = runtime_src.find("fn runtime_command_groups")
    end = runtime_src.find("fn commands_page", start)
    block = runtime_src[start:end] if start >= 0 and end > start else ""
    if not block:
        errors.append("src/ui/runtime.rs: runtime_command_groups block not found")
    elif "docker" in block.lower():
        errors.append(
            "src/ui/runtime.rs: command cheat sheet must not contain another engine's CLI"
        )

    # Build history is real only: no demo fixtures or "load demo" affordance
    # may come back into the app.
    for relative in ("src/ui/runtime.rs", "src/ops/kbox.rs"):
        text = (ROOT / relative).read_text(encoding="utf-8")
        for token in ("build_demo", "demo_builds", "DEMO_BUILD_COUNT", "载入示例数据"):
            if token in text:
                errors.append(f"{relative}: demo build fixtures are not allowed ({token})")

    # The 100% feature-coverage framework must stay wired to the source.
    for relative, needles in [
        ("src/ui/runtime.rs", [
            "runtime_feature_tests", "fn compose_run_argv",
            "fn expand_action_argv", "fn filter_command_groups",
        ]),
        ("src/ops/kbox.rs", ["pub fn validate_action_argv"]),
        ("scripts/e2e/gen-features.py", ["RuntimePage", "runtime-features.json"]),
        ("scripts/e2e/check-coverage.py", ["coverage", "PASS"]),
    ]:
        text = (ROOT / relative).read_text(encoding="utf-8")
        for needle in needles:
            if needle not in text:
                errors.append(f"{relative}: feature-coverage wiring missing ({needle})")

    # Inventory reads must stay concurrent: the old serial 10s timeouts could
    # leave the GUI spinning with an empty version when one kbox command stalled.
    kbox_src = (ROOT / "src/ops/kbox.rs").read_text(encoding="utf-8")
    for token in ("tokio::join!", "Duration::from_secs(5)"):
        if token not in kbox_src:
            errors.append(f"src/ops/kbox.rs: concurrent inventory reads missing ({token})")

    # Single-backend contract: there is exactly one runtime engine (kbox).
    # A second backend must never sneak back in via a trait, an env override,
    # a CLI flag or a resurrected backend.rs.
    if (ROOT / "src/runtime/backend.rs").exists():
        errors.append("src/runtime/backend.rs: backend abstraction must stay deleted")
    forbidden = (
        "BackendKind", "DockerBackend", "KboxBackend", "RuntimeBackend",
        "backend_for", "KSTUDIO_RUNTIME_BACKEND", "DOCKER_BIN",
        "pub fn detect", '"kbox", "docker"',
    )
    guarded = (
        "src/runtime/mod.rs", "src/runtime/model.rs",
        "src/ui/runtime.rs", "src/ui/menu.rs",
        "src/main.rs", "src/mcp.rs", "scripts/e2e/collect.py",
    )
    for relative in guarded:
        path = ROOT / relative
        if not path.is_file():
            continue
        text = path.read_text(encoding="utf-8")
        for token in forbidden:
            if token in text:
                errors.append(f"{relative}: second runtime backend not allowed ({token})")

    if errors:
        print("runtime parity: FAILED", file=sys.stderr)
        for error in errors:
            print(f"  - {error}", file=sys.stderr)
        return 1
    print(f"runtime parity: OK ({len(CHECKS)} files, {sum(len(n) for _, n in CHECKS)} contracts)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
