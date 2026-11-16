#!/usr/bin/env python3
"""Kense OS paper-style SVG diagrams for /k-wiki DeepWiki.

Style contract (aligned with knix/krun architecture figures):
  paper #F8F6F0 · ink #141413 · blue #4E60FF · white #FDFCF9 · note #7A756C · pale #E9ECFF
  Menlo · rx 6/8/14 · open-V arrow M2 1L8 5L2 9 · orthogonal connectors · min font 10.5px
"""
from __future__ import annotations

import html
from typing import Iterable

PAPER = "#F8F6F0"
INK = "#141413"
BLUE = "#4E60FF"
WHITE = "#FDFCF9"
GREY = "#7A756C"
PALE = "#E9ECFF"
SOFT = "#DCD6C8"


def _esc(text: str) -> str:
    return html.escape(text, quote=False)


def _defs(prefix: str) -> str:
    return f"""<defs>
  <marker id="{prefix}-aInk" viewBox="0 0 10 10" refX="8" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse">
    <path d="M2 1L8 5L2 9" fill="none" stroke="{INK}" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"/>
  </marker>
  <marker id="{prefix}-aBlue" viewBox="0 0 10 10" refX="8" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse">
    <path d="M2 1L8 5L2 9" fill="none" stroke="{BLUE}" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"/>
  </marker>
  <style>
    text {{ font-family: Menlo, "SFMono-Regular", Consolas, "PingFang SC", "Microsoft YaHei", monospace; font-weight: 400; fill: {INK}; }}
    .title {{ font-size: 22px; font-weight: 500; }}
    .section {{ font-size: 13px; fill: {WHITE}; }}
    .node-title {{ font-size: 12px; font-weight: 500; text-anchor: middle; }}
    .body {{ font-size: 10.5px; text-anchor: middle; }}
    .label {{ font-size: 10.5px; fill: {GREY}; }}
    .light {{ fill: {WHITE}; }}
    .panel {{ fill: {WHITE}; stroke: {INK}; stroke-width: 1; }}
    .soft-panel {{ fill: {WHITE}; stroke: {SOFT}; stroke-width: 1; }}
    .line {{ fill: none; stroke: {INK}; stroke-width: 1.2; stroke-linejoin: round; }}
    .data-line {{ fill: none; stroke: {BLUE}; stroke-width: 1.4; stroke-linejoin: round; }}
  </style>
</defs>"""


def _panel_header(x: float, y: float, w: float, h: float, title: str, right: str = "") -> str:
    mid = y + 34
    right_txt = (
        f'<text class="body light" x="{x + w - 16}" y="{y + 24}" style="text-anchor:end">{_esc(right)}</text>'
        if right
        else ""
    )
    return f"""<rect class="panel" x="{x}" y="{y}" width="{w}" height="{h}" rx="8"/>
<path d="M{x + 8} {y}H{x + w - 8}Q{x + w} {y} {x + w} {y + 8}V{mid}H{x}V{y + 8}Q{x} {y} {x + 8} {y}Z" fill="{INK}"/>
<text class="section" x="{x + 16}" y="{y + 24}">{_esc(title)}</text>
{right_txt}"""


def _block(x: float, y: float, w: float, h: float, line1: str, line2: str = "", kind: str = "plain") -> str:
    if kind == "ink":
        fill = f'fill="{INK}"'
        c1, c2 = "light", "light"
        stroke = ""
    elif kind == "blue":
        fill = f'fill="{WHITE}"'
        c1, c2 = "", "blue"
        stroke = f' stroke="{BLUE}" stroke-width="1.2"'
    elif kind == "emphasis":
        fill = f'fill="{BLUE}"'
        c1, c2 = "light", "light"
        stroke = ""
    else:
        fill = f'fill="{WHITE}"'
        c1, c2 = "", ""
        stroke = f' stroke="{INK}" stroke-width="0.9"'
    cx = x + w / 2
    l2 = (
        f'<text class="body {c2}" x="{cx}" y="{y + 34}" fill="{BLUE if kind == "blue" else (WHITE if kind in ("ink", "emphasis") else GREY)}">{_esc(line2)}</text>'
        if line2
        else ""
    )
    return f"""<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="6" {fill}{stroke}/>
<text class="node-title {c1}" x="{cx}" y="{y + 18}">{_esc(line1)}</text>
{l2}"""


def architecture_svg(
    *,
    project: str,
    head: str,
    seats: Iterable[str],
    skills: Iterable[str],
) -> str:
    """Project control-plane architecture (Kense OS paper style)."""
    seat_list = [s for s in seats if s] or list("OBRMISD")
    skill_list = list(skills)[:8] or ["k-plan", "k-go", "k-yolo", "k-wiki"]
    seat_w = 78
    seat_gap = 10
    seats_width = len(seat_list) * seat_w + (len(seat_list) - 1) * seat_gap
    width = max(760, seats_width + 120)
    height = 520
    left = 40
    prefix = "arch"
    seat_blocks = []
    sx0 = (width - seats_width) / 2
    for i, seat in enumerate(seat_list):
        kind = "emphasis" if seat == "O" else ("ink" if seat in {"B", "R", "M"} else "plain")
        duty = {
            "O": "指挥",
            "B": "实现",
            "R": "实现",
            "M": "合流验证",
            "I": "疑难",
            "S": "复盘",
            "D": "知识",
        }.get(seat, "席位")
        seat_blocks.append(_block(sx0 + i * (seat_w + seat_gap), 286, seat_w, 52, seat, duty, kind))
    skill_blocks = []
    sw = min(110, (width - 100) / max(1, len(skill_list)) - 8)
    skill_total = len(skill_list) * sw + (len(skill_list) - 1) * 8
    sk0 = (width - skill_total) / 2
    for i, skill in enumerate(skill_list):
        skill_blocks.append(_block(sk0 + i * (sw + 8), 392, sw, 52, skill, "/k-*", "blue"))
    return f"""<?xml version="1.0" encoding="UTF-8"?>
<svg viewBox="0 0 {width} {height}" width="{width}" height="{height}" role="img"
     xmlns="http://www.w3.org/2000/svg" aria-labelledby="{prefix}-title {prefix}-desc">
  <title id="{prefix}-title">{_esc(project)} 项目架构</title>
  <desc id="{prefix}-desc">用户与机队经 KStudio 控制台进入席位、证据与斜杠技能；wiki 解释 why，lineage/evidence 才是门禁真值。</desc>
  {_defs(prefix)}
  <rect width="{width}" height="{height}" rx="14" fill="{PAPER}"/>
  <text class="title" x="{left}" y="42">{_esc(project)}</text>
  <text class="label" x="{width - 40}" y="40" text-anchor="end">目标架构</text>
  <text x="{left}" y="68" font-size="12">席位 · 证据 · 斜杠 — HEAD {_esc(head or "unset")}</text>

  {_block(left, 92, 200, 56, "用户 / 指挥会话", "规划 · 派工 · 验收", "plain")}
  {_block(left + 230, 92, 240, 56, "KStudio 控制台", "MCP / CLI / App", "emphasis")}
  {_block(left + 500, 92, 200, 56, "机队机器", "ssh · local · cloud", "plain")}
  <path class="line" d="M{left + 200} 120H{left + 230}" marker-end="url(#{prefix}-aInk)"/>
  <path class="line" d="M{left + 470} 120H{left + 500}" marker-end="url(#{prefix}-aInk)"/>

  {_panel_header(left, 170, width - 80, 120, "AI 工程控制面 · .kstudio", "lineage + evidence")}
  {_block(left + 20, 216, 160, 56, "GOALS.md", "总体/硬目标", "plain")}
  {_block(left + 200, 216, 160, 56, "workflow/HEAD", "波次与 billets", "plain")}
  {_block(left + 380, 216, 160, 56, "wiki/", "叙事 · DeepWiki", "plain")}
  {_block(left + 560, 216, 160, 56, "evidence/", "门禁真值", "ink")}
  <path class="data-line" d="M{width / 2} 290V310" marker-end="url(#{prefix}-aBlue)"/>
  <text class="label" x="{width / 2 + 8}" y="304">ARIL 席位绑定</text>

  {''.join(seat_blocks)}
  <path class="line" d="M{width / 2} 338V372" marker-end="url(#{prefix}-aInk)"/>
  <text class="label" x="{width / 2 + 8}" y="358">斜杠技能（出厂可复制）</text>
  {''.join(skill_blocks)}
  <text class="label" x="{left}" y="{height - 24}">wiki ≠ Pass · % ≠ Pass · 绿门禁 ≠ 总体达标</text>
</svg>
"""


def flow_svg(*, project: str) -> str:
    """Business flow: sense → plan → act → verify."""
    width, height, left, prefix = 760, 360, 40, "flow"
    steps = [
        ("感知", "sitrep / GOALS", "plain"),
        ("规划", "/k-plan · /k-task", "blue"),
        ("执行", "/k-go · /k-loop", "emphasis"),
        ("验证", "/k-review · evidence", "ink"),
        ("知识", "/k-wiki · Tasks", "plain"),
    ]
    blocks = []
    bw, gap = 120, 28
    total = len(steps) * bw + (len(steps) - 1) * gap
    x0 = (width - total) / 2
    for i, (a, b, kind) in enumerate(steps):
        x = x0 + i * (bw + gap)
        blocks.append(_block(x, 150, bw, 64, a, b, kind if kind != "soft" else "plain"))
        if i:
            blocks.append(
                f'<path class="{"data-line" if i == 3 else "line"}" d="M{x - gap + 4} 182H{x}" '
                f'marker-end="url(#{prefix}-{"aBlue" if i == 3 else "aInk"})"/>'
            )
    return f"""<?xml version="1.0" encoding="UTF-8"?>
<svg viewBox="0 0 {width} {height}" width="{width}" height="{height}" role="img"
     xmlns="http://www.w3.org/2000/svg" aria-labelledby="{prefix}-title {prefix}-desc">
  <title id="{prefix}-title">{_esc(project)} 业务流程</title>
  <desc id="{prefix}-desc">从态势感知到规划、执行、验证与知识沉淀的工程闭环。</desc>
  {_defs(prefix)}
  <rect width="{width}" height="{height}" rx="14" fill="{PAPER}"/>
  <text class="title" x="{left}" y="42">业务流程</text>
  <text class="label" x="{width - 40}" y="40" text-anchor="end">{_esc(project)}</text>
  <text x="{left}" y="68" font-size="12">sense → plan → act → verify → wiki</text>
  {_panel_header(left, 92, width - 80, 180, "工程闭环", "不发明 Pass")}
  {''.join(blocks)}
  <text class="label" x="{left}" y="{height - 24}">执行授权与证据路径保持任务级隔离；轨迹回放 ≠ 新验收</text>
</svg>
"""


def sequence_svg(*, project: str) -> str:
    """Sequence: Conductor dispatches seats, evidence returns."""
    width, height, left, prefix = 760, 420, 40, "seq"
    actors = [("用户", 90), ("指挥 O", 230), ("执行 B/R/M", 400), ("D 知识", 560), ("证据仓", 680)]
    lines = []
    for name, x in actors:
        lines.append(f'<text class="node-title" x="{x}" y="120">{_esc(name)}</text>')
        lines.append(f'<line x1="{x}" y1="130" x2="{x}" y2="360" stroke="{SOFT}" stroke-width="1"/>')
    msgs = [
        (90, 230, 160, "要规划 /k-plan", False),
        (230, 400, 200, "发给 B/R · 机器线", False),
        (400, 680, 250, "写入 evidence/", True),
        (680, 230, 290, "ready / handoff", True),
        (230, 560, 330, "Tasks · wiki 刷新", False),
        (560, 90, 360, "file:// DeepWiki", False),
    ]
    for x1, x2, y, label, blue in msgs:
        cls = "data-line" if blue else "line"
        marker = f"{prefix}-aBlue" if blue else f"{prefix}-aInk"
        mid = (x1 + x2) / 2
        lines.append(
            f'<path class="{cls}" d="M{x1} {y}H{x2}" marker-end="url(#{marker})"/>'
            f'<text class="label" x="{mid}" y="{y - 8}" text-anchor="middle">{_esc(label)}</text>'
        )
    return f"""<?xml version="1.0" encoding="UTF-8"?>
<svg viewBox="0 0 {width} {height}" width="{width}" height="{height}" role="img"
     xmlns="http://www.w3.org/2000/svg" aria-labelledby="{prefix}-title {prefix}-desc">
  <title id="{prefix}-title">{_esc(project)} 时序</title>
  <desc id="{prefix}-desc">指挥规划后派工执行席，证据回传，知识席刷新 wiki 站点。</desc>
  {_defs(prefix)}
  <rect width="{width}" height="{height}" rx="14" fill="{PAPER}"/>
  <text class="title" x="{left}" y="42">指挥派工时序</text>
  <text class="label" x="{width - 40}" y="40" text-anchor="end">{_esc(project)}</text>
  <text x="{left}" y="68" font-size="12">P10c 当面贴发给 · P17 无私建分支 · wiki ≠ Pass</text>
  {''.join(lines)}
  <text class="label" x="{left}" y="{height - 24}">历史回执与快照定义当时结论；源码链接可演进</text>
</svg>
"""


def write_diagrams(out_dir, *, project: str, head: str, seats: Iterable[str], skills: Iterable[str]) -> list[str]:
    """Write SVG files; return relative names."""
    out_dir.mkdir(parents=True, exist_ok=True)
    files = {
        "architecture.svg": architecture_svg(project=project, head=head, seats=seats, skills=skills),
        "flow.svg": flow_svg(project=project),
        "sequence.svg": sequence_svg(project=project),
    }
    for name, body in files.items():
        (out_dir / name).write_text(body, encoding="utf-8")
    return list(files)
