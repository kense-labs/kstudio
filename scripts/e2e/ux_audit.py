#!/usr/bin/env python3
"""Full-function agent-desktop visual UX audit.

For every declared view: read the capture meta, sample the PNG with the Swift
ux_pixels helper, judge 8 UI/UX rules, and bind the view to a functional
category. Produces a per-view Markdown table plus a coverage proof.

No window is focused, no pointer is moved, no input is injected.
"""
import hashlib
import importlib.util
import json
import subprocess
import sys
from collections import Counter, defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
HERE = Path(__file__).resolve().parent
OUT = Path("/tmp/kstudio-e2e")
PIXELS = OUT / "ux_pixels"
REPORT = ROOT / "docs" / "full-function-ux-audit.md"

spec = importlib.util.spec_from_file_location("collect", HERE / "collect.py")
collect = importlib.util.module_from_spec(spec)
spec.loader.exec_module(collect)

# Functional inventory: every UI entry point declared by the app, mapped to
# the screenshot evidence that reaches it. Categories come from the enums in
# src/ui/*.rs and from open_view's top-level deep-link branches.
CATEGORY = {
    "runtime": "运行时 13 页 / 弹窗 / 表单",
    "main": "全局主页面 Route",
    "entity": "实体详情 Route",
    "dialog": "全局 Modal / 菜单 / 命令面板",
    "settings": "设置 SettingsTab",
    "states": "应用级状态（空/错/载）",
    "mechanisms": "运行时机制状态预置",
    "coverage": "此前未触达功能补齐",
}

# Explicit evidence binding for every enum variant that defines a UI surface.
# Parameterised routes are represented by one real demo entity; the deep-link
# parser itself is exercised by all 188 views.
ROUTE_EVIDENCE = {
    "Overview": "50-main-overview", "Jobs": "51-main-jobs",
    "Workspaces": "58-main-workspaces", "Workspace": "66-entity-workspace",
    "Boxes": "54-main-boxes", "Github": "55-main-github",
    "GithubRepo": "67-entity-github-repo", "GithubItem": "68-entity-github-item",
    "Usage": "52-main-usage", "Run": "56-main-run",
    "Schedules": "57-main-schedules", "Activity": "53-main-activity",
    "Machine": "60-entity-machine", "Runner": "61-entity-runner",
    "Session": "62-entity-session", "Desktop": "63-entity-desktop",
    "Logs": "64-entity-logs", "Services": "65-entity-services",
    "Runtime": "10-overview", "RuntimeDetail": "99-detail-image",
    "Settings": "90-settings-general", "About": "80-dialog-about",
}
RUNTIME_PAGE_EVIDENCE = {
    "Overview": "10-overview", "Boxes": "11-boxes", "Images": "12-images",
    "Volume": "13-volume", "Network": "14-network", "Builds": "15-builds",
    "Activity": "16-activity", "Events": "17-events", "System": "18-system",
    "Commands": "19-commands", "Compose": "32-page-compose",
    "Pool": "33-page-pool", "Snapshots": "34-page-snapshots",
}
RUNTIME_DIALOG_EVIDENCE = {
    "None": "10-overview", "Run": "27-run",
    "ImageActions": "40-dialog-images", "NetworkActions": "41-dialog-network",
    "VolumeActions": "42-dialog-volume", "SnapshotActions": "43-dialog-snapshots",
    "PoolActions": "44-dialog-pool", "ComposeActions": "45-dialog-compose",
    "Settings": "46-dialog-settings", "Confirm": "65-m-confirm",
}
SETTINGS_TAB_EVIDENCE = {
    "General": "90-settings-general", "Appearance": "91-settings-appearance",
    "Terminal": "93-settings-terminal", "GitHub": "94-settings-github",
    "Cloud": "95-settings-cloud", "Ipads": "C06-settings-ipads",
    "Prompts": "96-settings-prompts", "Keyboard": "97-settings-keyboard",
    "About": "80-dialog-about",
}
RUNTIME_DETAIL_EVIDENCE = {
    "Box": "64-m-detail-logs", "Image": "99-detail-image",
    "Compose": "66-m-selected-compose", "Build": "99-detail-build",
    "Network": "64-m-resource-detail-loading", "Volume": "14-network",
}
# All 38 FORM_FIELDS keys, bound to the screenshot where that field is
# visible. The run form's basics/advanced fields share two views; the four
# multi-value chip fields share the tag-empty view; action-panel fields map to
# their own dialog; container extras map to the box detail tabs.
RUN_BASIC = "65-m-form-all"
RUN_ADVANCED = "25-run-advanced"
TAGS = "70-m-tag-empty"
IMAGE_DLG = "40-dialog-images"
NET_DLG = "41-dialog-network"
VOL_DLG = "42-dialog-volume"
SNAP_DLG = "43-dialog-snapshots"
POOL_DLG = "44-dialog-pool"
BOX_TABS = "21-tabs"
FORM_FIELD_EVIDENCE = {
    "image": RUN_BASIC, "name": RUN_BASIC, "command": RUN_BASIC,
    "memory": RUN_BASIC, "cpus": RUN_BASIC,
    "user": RUN_ADVANCED, "workdir": RUN_ADVANCED,
    "volumes": TAGS, "ports": TAGS, "env": TAGS, "labels": TAGS,
    "network": RUN_BASIC,
    "pull_image": IMAGE_DLG, "build_tag": IMAGE_DLG,
    "build_path": IMAGE_DLG, "registry": IMAGE_DLG, "image_tag": IMAGE_DLG,
    "net_name": NET_DLG, "net_subnet": NET_DLG,
    "net_driver": NET_DLG, "net_isolation": NET_DLG, "connect_box": NET_DLG,
    "vol_name": VOL_DLG,
    "snap_name": SNAP_DLG, "snap_box": SNAP_DLG,
    "pool_image": POOL_DLG, "pool_size": POOL_DLG,
    "pool_max": POOL_DLG, "pool_ttl": POOL_DLG,
    "exec_cmd": BOX_TABS,
    "host_port": BOX_TABS, "guest_port": BOX_TABS,
    "limit_memory": BOX_TABS, "limit_cpus": BOX_TABS,
    "restart": RUN_BASIC, "entrypoint": RUN_ADVANCED,
    "platform": RUN_BASIC, "hostname": RUN_ADVANCED,
}
FORM_MECHANISM_EVIDENCE = {
    "field validation": "69-m-form-invalid", "memory unit": "65-m-memory-unit",
    "run flags": "65-m-run-flags", "invalid chip": "70-m-tag-invalid",
}

MODAL_EVIDENCE = {
    "AddMachine": "70-dialog-add-machine",
    "Install": "C01-dialog-install",
    "Confirm": "79-dialog-confirm",
    "NewWorkspace": "72-dialog-new-workspace",
    "NewSession": "73-dialog-new-session",
    "Licenses": "81-dialog-licenses",
    "Copy": "C02-dialog-copy",
    "Cloud": "74-dialog-cloud",
    "Vm": "75-dialog-vm",
    "Schedule": "C03-dialog-schedule",
    "NewBox": "71-dialog-new-box",
    "Move": "C05-dialog-move",
    "Rename": "76-dialog-rename",
    "AddDisplay": "C04-dialog-add-display",
    "MonitorPassword": "85-dialog-monitor-password",
    "Power": "84-dialog-power",
}
MENU_EVIDENCE = {
    "Machine": "77-dialog-menu",
    "Runner": "C09-menu-runner",
    "Job": "C08-menu-job",
    "SessionActions": "C10-menu-session-actions",
    "Handoff": "C11-menu-handoff",
    "Editors": "C12-menu-editors",
    "MachineMore": "C33-menu-machine-more",
    "Session": "C34-menu-session",
    "Repo": "C35-menu-repo",
    "Item": "C36-menu-item",
    "GithubAccounts": "C37-menu-github-accounts",
    "Workspace": "C38-menu-workspace",
    "Display": "C39-menu-display",
    "Apps": "C40-menu-apps",
    "RuntimeResource": "C41-menu-runtime-resource",
    "RuntimeSort": "C42-menu-runtime-sort",
    "RuntimeImageActions": "C43-menu-runtime-images",
}


def pixels(path):
    r = subprocess.run([str(PIXELS), str(path)], capture_output=True, text=True)
    if r.returncode:
        return None
    try:
        return json.loads(r.stdout)
    except ValueError:
        return None


def judge(meta, px, bg_median):
    """Eight UI/UX rules. Returns (label -> (verdict, detail))."""
    out = {}
    if not px:
        return {"pixel-analysis": ("FAIL", "no metrics")}
    out["渲染完整"] = (
        "PASS" if meta.get("shot_ok") and not meta.get("blank_screen")
        and px["distinct_colors"] >= 12 else "FAIL",
        f"distinct={px['distinct_colors']}, blank={meta.get('blank_screen')}")
    c = px["contrast_est"]
    out["文字对比度(近似)"] = (
        "PASS" if c >= 4.5 else "WARN" if c >= 3.0 else "FAIL",
        f"{c:.2f}:1 (bg={px['bg_luma']:.3f}, fg={px['fg_luma']:.3f})")
    e = px["edge_density"]
    out["信息密度"] = (
        "PASS" if 0.004 <= e <= 0.22 else "WARN",
        f"edge={e:.3f}")
    n = px["empty_cells"]
    out["留白分布"] = (
        "PASS" if n <= 3 else "WARN",
        f"{n}/9 近空网格")
    li, ri = px["left_edge_ink"], px["right_edge_ink"]
    out["无边缘裁切"] = (
        "PASS" if li < 0.15 and ri < 0.15 else "WARN",
        f"L={li:.3f} R={ri:.3f}")
    out["无焦点红线"] = (
        "PASS" if not meta.get("frontmost_to_kstudio")
        and not meta.get("window_focused") else "FAIL",
        f"fg={meta.get('frontmost_to_kstudio')} focus={meta.get('window_focused')}")
    ax = meta.get("ax_refs")
    out["AX 快照"] = (
        "PASS" if isinstance(ax, int) else "WARN",
        f"refs={ax}（仅 window chrome；GPUI 0.2.2 无应用内 AX 树）")
    delta = abs(px["bg_luma"] - bg_median)
    out["主题一致性"] = (
        "PASS" if delta < 0.08 else "WARN",
        f"bg 偏差 {delta:.3f}")
    return out


def main():
    if not PIXELS.exists():
        print("missing ux_pixels binary; compile scripts/e2e/ux_pixels.swift",
              file=sys.stderr)
        return 2
    rows = []
    hashes = defaultdict(list)
    for tag, view, hist, group, demo in collect.VIEWS:
        png = OUT / f"{tag}.png"
        meta_p = OUT / f"{tag}.meta.json"
        if not png.exists() or not meta_p.exists():
            rows.append({"tag": tag, "view": view, "group": group,
                         "missing": True})
            continue
        meta = json.loads(meta_p.read_text(encoding="utf-8"))
        px = pixels(png)
        digest = hashlib.md5(png.read_bytes()).hexdigest()[:10]
        hashes[digest].append(tag)
        rows.append({"tag": tag, "view": view, "group": group,
                     "demo": demo, "meta": meta, "px": px,
                     "sha": digest, "bytes": png.stat().st_size})

    # Group-level background luminance for the consistency rule.
    bg = defaultdict(list)
    for r in rows:
        if r.get("px"):
            bg[r["group"]].append(r["px"]["bg_luma"])
    med = {g: sorted(v)[len(v) // 2] for g, v in bg.items() if v}

    for r in rows:
        if r.get("missing") or not r.get("px"):
            r["judge"] = {"evidence": ("FAIL", "missing PNG/metrics")}
            continue
        r["judge"] = judge(r["meta"], r["px"], med.get(r["group"], 0.05))

    dupes = [v for v in hashes.values() if len(v) > 1]
    # Coverage proof.
    all_tags = {r["tag"] for r in rows if not r.get("missing")}
    def missing(table):
        return [k for k, v in table.items() if v not in all_tags]

    modal_missing = missing(MODAL_EVIDENCE)
    menu_missing = missing(MENU_EVIDENCE)
    route_missing = missing(ROUTE_EVIDENCE)
    page_missing = missing(RUNTIME_PAGE_EVIDENCE)
    dialog_missing = missing(RUNTIME_DIALOG_EVIDENCE)
    tab_missing = missing(SETTINGS_TAB_EVIDENCE)
    detail_missing = missing(RUNTIME_DETAIL_EVIDENCE)
    field_missing = missing(FORM_FIELD_EVIDENCE)
    surface_tables = [
        ("Route 变体", ROUTE_EVIDENCE, route_missing),
        ("RuntimePage", RUNTIME_PAGE_EVIDENCE, page_missing),
        ("RuntimeDialog", RUNTIME_DIALOG_EVIDENCE, dialog_missing),
        ("SettingsTab", SETTINGS_TAB_EVIDENCE, tab_missing),
        ("RuntimeDetail", RUNTIME_DETAIL_EVIDENCE, detail_missing),
        ("Modal", MODAL_EVIDENCE, modal_missing),
        ("MenuTarget", MENU_EVIDENCE, menu_missing),
        ("FORM_FIELDS 逐字段", FORM_FIELD_EVIDENCE, field_missing),
        ("表单交互机制", FORM_MECHANISM_EVIDENCE,
         missing(FORM_MECHANISM_EVIDENCE)),
    ]
    all_missing = [m for _, _, m in surface_tables if m]
    deep_links = {v.split(":")[0] for t, v, h, g, d in collect.VIEWS}
    coverage = {
        "views_declared": len(collect.VIEWS),
        "views_with_png": len(all_tags),
        "groups": dict(Counter(r["group"] for r in rows)),
        "top_level_deep_link_kinds_reached": len(deep_links),
        "modal_variants": len(MODAL_EVIDENCE),
        "modal_missing_evidence": modal_missing,
        "menu_variants_with_deep_link": len(MENU_EVIDENCE),
        "menu_missing_evidence": menu_missing,
        "surface_tables": {name: {"declared": len(table), "missing": miss}
                           for name, table, miss in surface_tables},
        "all_surfaces_have_evidence": not all_missing,
        "route_missing": route_missing,
        "page_missing": page_missing,
        "dialog_missing": dialog_missing,
        "tab_missing": tab_missing,
        "detail_missing": detail_missing,
        "field_missing": field_missing,
        "duplicate_frame_groups": len(dupes),
        "duplicate_frames": dupes,
        "black_screens": sum(1 for r in rows
                             if r.get("meta", {}).get("blank_screen")),
        "foreground_takeovers": sum(1 for r in rows
                                    if r.get("meta", {}).get("frontmost_to_kstudio")),
        "focused_windows": sum(1 for r in rows
                               if r.get("meta", {}).get("window_focused")),
    }
    (OUT / "ux-audit.json").write_text(
        json.dumps({"coverage": coverage,
                    "rows": [{k: v for k, v in r.items()
                              if k not in ("meta", "px")} for r in rows]},
                   indent=1, default=str), encoding="utf-8")

    # Markdown report.
    lines = [
        "# KStudio 全功能 agent-desktop 可视化端到端审计",
        "",
        f"- 视图总数：**{len(collect.VIEWS)}**；有截图证据：**{len(all_tags)}**",
        f"- 采集方式：`agent-desktop list-windows / snapshot / screenshot`，",
        "  **全程不调用 focus-window、不注入按键、不抢前台**（红线）。",
        f"- 前台顶替：**{coverage['foreground_takeovers']}**；窗口聚焦："
        f"**{coverage['focused_windows']}**；黑屏：**{coverage['black_screens']}**",
        "",
        "## 1. 功能覆盖证明",
        "",
        "| 类别 | 数量 | 证据 |",
        "|---|---:|---|",
    ]
    for g, n in sorted(coverage["groups"].items()):
        lines.append(f"| {CATEGORY.get(g, g)} | {n} | `{g}` 组截图 |")
    lines += [
        f"| 顶层深链入口 | {coverage['top_level_deep_link_kinds_reached']} | "
        "每个 kind 至少一张截图 |",
    ]
    for name, table, miss in surface_tables:
        lines.append(
            f"| {name} | {len(table)} | "
            f"逐变体绑定截图；缺失：{miss or '无'} |")
    lines += [
        f"| **全部功能面** | **{sum(len(t) for _, t, _ in surface_tables)}** | "
        f"**{'全部有证据' if not all_missing else '仍有缺失：' + str(all_missing)}** |",
        "",
        "**AX 树限制（必须说明）**：GPUI 0.2.2 不暴露应用内控件，"
        "`agent-desktop snapshot` 只返回窗口 chrome 的 3 个 ref（关闭/最小化/全屏）。"
        "因此控件级触达不能靠 AX 点击完成，全部由 `open_view` 的截图专用深链 + "
        "状态预置实现；AX 快照只用于证明窗口存在与可取，不用于证明控件可访问。",
        "",
        "## 2. 判定规则（8 项，逐张执行）",
        "",
        "1. 渲染完整：`shot_ok` 且非黑屏且 distinct_colors ≥ 12",
        "2. 文字对比度（近似 WCAG）：p99 前景 / 主背景亮度比 ≥ 4.5:1",
        "3. 信息密度：相邻采样亮度差 > 0.10 的比例在 0.004–0.22",
        "4. 留白分布：3×3 网格中近空格 ≤ 3",
        "5. 无边缘裁切：左右边缘 3% 区域的亮像素比例 < 0.15",
        "6. 无焦点红线：`frontmost_to_kstudio` 与 `window_focused` 均为 false",
        "7. AX 快照可用（仅窗口级，见上）",
        "8. 主题一致性：与主背景亮度在同组中位数 ±0.08 内",
        "",
        "## 3. 逐张详细分析",
        "",
        "| 视图 | 深链 | 组 | 字节 | 颜色数 | 对比度 | 边缘密度 | 空网格 | 判定 |",
        "|---|---|---|---:|---:|---:|---:|---:|---|",
    ]
    for r in rows:
        if r.get("missing") or not r.get("px"):
            lines.append(f"| {r['tag']} | {r['view']} | {r['group']} | "
                         "— | — | — | — | — | **FAIL 无证据** |")
            continue
        px = r["px"]
        bad = [k for k, (v, _) in r["judge"].items() if v == "FAIL"]
        warn = [k for k, (v, _) in r["judge"].items() if v == "WARN"]
        verdict = "FAIL " + ",".join(bad) if bad else (
            "WARN " + ",".join(warn) if warn else "PASS")
        lines.append(
            f"| {r['tag']} | `{r['view']}` | {r['group']} | {r['bytes']} | "
            f"{px['distinct_colors']} | {px['contrast_est']:.2f} | "
            f"{px['edge_density']:.3f} | {px['empty_cells']}/9 | {verdict} |")
    lines += [
        "",
        "## 4. 汇总",
        "",
        f"- 重复帧组：**{len(dupes)}** {dupes if dupes else ''}",
        f"- 判定为 PASS 的视图："
        f"**{sum(1 for r in rows if r.get('judge') and all(v[0] != 'FAIL' and v[0] != 'WARN' for v in r['judge'].values()))}**",
        f"- 含 WARN 的视图："
        f"**{sum(1 for r in rows if r.get('judge') and any(v[0] == 'WARN' for v in r['judge'].values()))}**",
        f"- 含 FAIL 的视图："
        f"**{sum(1 for r in rows if r.get('judge') and any(v[0] == 'FAIL' for v in r['judge'].values()))}**",
        "",
        "逐项明细见 `/tmp/kstudio-e2e/ux-audit.json`（含每张图的 8 项判定与原因）。",
    ]
    body = "\n".join(lines) + "\n"
    # The hand-written semantic appendix (§5 onward) is analysis, not
    # generated metrics. Keep it when the audit is re-run as a CI gate.
    if REPORT.exists():
        previous = REPORT.read_text(encoding="utf-8")
        marker = "\n## 5. 多模态语义复核"
        if marker in previous:
            body = body.rstrip() + previous[previous.index(marker):]
    REPORT.write_text(body, encoding="utf-8")
    print(json.dumps(coverage, indent=2))
    print(f"report: {REPORT}")
    if all_missing:
        print("UNREACHED SURFACES: " + json.dumps(all_missing), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
