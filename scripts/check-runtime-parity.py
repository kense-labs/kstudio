#!/usr/bin/env python3
"""Runtime parity contract.

A cheap, stdlib-only guard (like scripts/check-brand-icons.py) that keeps the
engine-independent runtime layer, the GUI, the CLI and MCP from drifting apart.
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
            "pub fn into_runtime_data",
            "pub fn from_kbox",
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
        "src/runtime/backend.rs",
        [
            "pub trait RuntimeBackend",
            "pub struct KboxBackend",
            "pub struct DockerBackend",
            "pub fn stats_sample_from_json",
            "pub fn parse_file_listing",
            "pub async fn list_files",
            "pub async fn exec",
            "pub fn parse_docker_event",
            "pub fn volume_listing_args",
            "pub async fn list_volume_files",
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
            "pub fn detect",
            "pub fn format_inventory",
            "Capabilities::for_kind",
            "KSTUDIO_RUNTIME_BACKEND",
        ],
    ),
    (
        "src/main.rs",
        ["mod runtime;", "Runtime(RuntimeArgs)", "crate::runtime::backend_for"],
    ),
    (
        "src/mcp.rs",
        [
            '"runtime_inventory"',
            '"runtime_summary"',
            '"runtime_capabilities"',
            '"runtime_build_history"',
        ],
    ),
    (
        "src/ui/runtime.rs",
        [
            "RuntimePage::Commands",
            "runtime_detail_list",
            "terminal_pane",
            "files_pane",
            "commands_page",
            "load_files",
            "crate::runtime::Capabilities::for_kind",
            "crate::runtime::model::into_runtime_data",
            "pub backend: crate::runtime::BackendKind",
            "pub build_history: crate::runtime::BuildHistory",
            "resize_detail_pane",
            "DraggedDetailPane",
            "MenuTarget::RuntimeResource",
            "search_expanded",
            "parse_docker_event",
            "volume_files_card",
            "load_volume_files",
            "table_card_impl",
            "checked_sub(1)",
            "super::table::data_cells",
            "image-copy-export",
            "runtime_command_groups",
            '"kbox ps -a --format json"',
            '"kbox 清单与运行"',
            "runtime-sort-menu",
            "MenuTarget::RuntimeSort",
        ],
    ),
    (
        "src/ui/root.rs",
        [
            "DraggedDetailPane",
            "impl Render for DraggedDetailPane",
            '"commands" => RuntimePage::Commands',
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
    # CLI may appear in it, even behind a backend switch.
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

    if errors:
        print("runtime parity: FAILED", file=sys.stderr)
        for error in errors:
            print(f"  - {error}", file=sys.stderr)
        return 1
    print(f"runtime parity: OK ({len(CHECKS)} files, {sum(len(n) for _, n in CHECKS)} contracts)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
