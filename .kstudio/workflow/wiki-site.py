#!/usr/bin/env python3
"""Build project wiki as a KRun-docs-styled static site.

MUST reuse KRun documentation chrome (runtime/docs/assets/styles.css +
docs-header / docs-layout / docs-sidebar / prose / docs-toc / docs-footer).
Do not invent a separate visual theme.

Output: .kstudio/wiki/site/index.html
Prints absolute file:// URL.
"""
from __future__ import annotations

import argparse
import hashlib
import html
import json
import mimetypes
import math
import os
import re
import shutil
import sys
from datetime import datetime, timezone
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import quote, unquote, urlsplit, urlunsplit

ROOT = Path(__file__).resolve().parents[2]
KS = ROOT / ".kstudio"
WIKI = KS / "wiki"
OUT = WIKI / "site"
PAGES = OUT / "pages"
ASSETS = OUT / "assets"
VENDOR_ASSETS = Path(__file__).resolve().parent / "wiki-assets"
MAX_SOURCE_BYTES = 1024 * 1024

try:
    from wiki_diagrams import write_diagrams
except ImportError:  # noqa: BLE001 — loaded via importlib in tests
    import importlib.util

    _diagrams_path = Path(__file__).resolve().parent / "wiki_diagrams.py"
    _spec = importlib.util.spec_from_file_location("wiki_diagrams", _diagrams_path)
    _diagrams = importlib.util.module_from_spec(_spec)
    assert _spec.loader is not None
    _spec.loader.exec_module(_diagrams)
    write_diagrams = _diagrams.write_diagrams


def md_inline(text: str) -> str:
    # shortcut: a small Markdown subset; use a CommonMark parser if richer syntax is required.
    pattern = r"`([^`]+)`|!\[([^\]]*)\]\(([^)]+)\)|\[([^\]]+)\]\(([^)]+)\)|\*\*([^*]+)\*\*|(?<!\*)\*([^*]+)\*(?!\*)"
    result: list[str] = []
    pos = 0
    for match in re.finditer(pattern, text):
        result.append(html.escape(text[pos:match.start()]))
        code, img_alt, img_href, label, href, strong, emphasis = match.groups()
        if code is not None:
            result.append(f"<code>{html.escape(code)}</code>")
        elif img_href is not None:
            clean = re.sub(r"[\x00-\x20]", "", html.unescape(img_href))
            try:
                allowed = urlsplit(clean).scheme.lower() in ("", "http", "https")
            except ValueError:
                allowed = False
            alt = html.escape(img_alt or "")
            result.append(
                f'<img src="{html.escape(img_href if allowed else "#", quote=True)}" alt="{alt}" loading="lazy" />'
                if allowed
                else f'<span class="resource-unavailable">{alt or "图片不可用"}</span>'
            )
        elif href is not None:
            clean = re.sub(r"[\x00-\x20]", "", html.unescape(href))
            try:
                allowed = urlsplit(clean).scheme.lower() in ("", "http", "https", "mailto", "tel")
            except ValueError:
                allowed = False
            result.append(f'<a href="{html.escape(href if allowed else "#", quote=True)}">{md_inline(label)}</a>')
        elif strong is not None:
            result.append(f"<strong>{md_inline(strong)}</strong>")
        else:
            result.append(f"<em>{md_inline(emphasis)}</em>")
        pos = match.end()
    result.append(html.escape(text[pos:]))
    return "".join(result)


def plain_text(markup: str) -> str:
    return re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", " ", markup))).strip()


def md_to_html(md: str, page_title: str = "section") -> tuple[str, list[tuple[str, str, int]], str]:
    """Return (html, toc[(id, title, level)], page heading id)."""
    lines = md.replace("\r\n", "\n").split("\n")
    out: list[str] = []
    toc: list[tuple[str, str, int]] = []
    used_ids: set[str] = {"content"}  # The shell owns the skip-link target.
    page_heading_id: str | None = None
    i = 0
    in_code = False
    code_lang = ""
    code_buf: list[str] = []
    list_type: str | None = None

    def allocate_id(label: str) -> str:
        base = re.sub(r"[^\w\-]+", "-", label, flags=re.UNICODE).strip("-").lower() or "section"
        slug = base
        n = 2
        while slug in used_ids:
            slug = f"{base}-{n}"
            n += 1
        used_ids.add(slug)
        return slug

    def close_list() -> None:
        nonlocal list_type
        if list_type:
            out.append(f"</{list_type}>")
            list_type = None

    while i < len(lines):
        line = lines[i]
        if line.startswith("```"):
            if not in_code:
                close_list()
                in_code = True
                code_lang = line[3:].strip()
                code_buf = []
            else:
                body = html.escape("\n".join(code_buf))
                lang = html.escape(code_lang) if code_lang else ""
                lang_attr = f' data-language="{lang}"' if lang else ""
                out.append(f"<pre{lang_attr} tabindex=\"0\"><code>{body}</code></pre>")
                in_code = False
            i += 1
            continue
        if in_code:
            code_buf.append(line)
            i += 1
            continue

        if re.match(r"^\s*\|.*\|\s*$", line) and i + 1 < len(lines) and re.match(
            r"^\s*\|?\s*[-:]+", lines[i + 1]
        ):
            close_list()
            rows: list[str] = []
            while i < len(lines) and re.match(r"^\s*\|", lines[i]):
                cells = [c.strip() for c in lines[i].strip().strip("|").split("|")]
                if re.match(r"^[-:\s|]+$", lines[i].replace("|", "")):
                    i += 1
                    continue
                tag = "th" if not rows else "td"
                rows.append(
                    "<tr>"
                    + "".join(f"<{tag}>{md_inline(c)}</{tag}>" for c in cells)
                    + "</tr>"
                )
                i += 1
            thead = rows[0] if rows else ""
            tbody = "".join(rows[1:]) if len(rows) > 1 else ""
            out.append(
                '<div class="table-scroll"><table><thead>'
                + thead
                + "</thead><tbody>"
                + tbody
                + "</tbody></table></div>"
            )
            continue

        m = re.match(r"^(#{1,6})\s+(.*)$", line)
        if m:
            close_list()
            level = len(m.group(1))
            raw_title = m.group(2).strip()
            title = md_inline(raw_title)
            label = plain_text(title)
            slug = allocate_id(label)
            if level == 1:
                if page_heading_id is None:
                    page_heading_id = slug
                else:
                    level = 2
            out.append(f'<h{level} id="{html.escape(slug)}">{title}</h{level}>')
            if level in (2, 3):
                toc.append((slug, label, level))
            i += 1
            continue

        if re.match(r"^---+\s*$", line):
            close_list()
            out.append("<hr>")
            i += 1
            continue

        img = re.match(r"^!\[([^\]]*)\]\(([^)]+)\)\s*$", line)
        if img:
            close_list()
            alt, href = img.group(1), img.group(2)
            out.append(f'<figure class="wiki-figure">{md_inline(f"![{alt}]({href})")}<figcaption>{md_inline(alt)}</figcaption></figure>')
            i += 1
            continue

        ul = re.match(r"^(\s*)[-*]\s+(.*)$", line)
        ol = re.match(r"^(\s*)\d+\.\s+(.*)$", line)
        if ul or ol:
            kind = "ul" if ul else "ol"
            body = (ul or ol).group(2)
            if list_type != kind:
                close_list()
                list_type = kind
                out.append(f"<{kind}>")
            out.append(f"<li>{md_inline(body)}</li>")
            i += 1
            continue

        if not line.strip():
            close_list()
            i += 1
            continue

        close_list()
        paragraph = [line]
        i += 1
        while i < len(lines) and lines[i].strip() and not re.match(r"^(?:#{1,6}\s|```|---+\s*$|\s*[-*]\s|\s*\d+\.\s|\s*\|)", lines[i]):
            paragraph.append(lines[i])
            i += 1
        out.append("<p>" + "".join(md_inline(part.rstrip()) + ("<br>" if part.endswith("  ") else " ") for part in paragraph).rstrip() + "</p>")

    close_list()
    if in_code:
        out.append("<pre><code>" + html.escape("\n".join(code_buf)) + "</code></pre>")
    return "\n".join(out), toc, page_heading_id or allocate_id(page_title)


def collect_pages() -> list[dict]:
    pages: list[dict] = []
    if not WIKI.is_dir():
        return pages

    preferred = [
        WIKI / "Home.md",
        WIKI / "README.md",
        WIKI / "Architecture.md",
        WIKI / "Graph.md",
        WIKI / "Trajectories.md",
        WIKI / "Tasks.md",
        WIKI / "Chronicle.md",
        WIKI / "Decisions.md",
    ]
    extras = [p for p in (KS / "workflow" / "GOALS.md", KS / "ENGINEERING.md") if p.is_file()]
    seen: set[Path] = set()

    def add(path: Path, group: str, title: str | None = None) -> None:
        if not path.is_file() or path in seen or path.name.startswith("_"):
            return
        if "site" in path.parts:
            return
        seen.add(path)
        rel = path.relative_to(ROOT).as_posix()
        stem = path.stem
        if path.parent.name == "decisions":
            page_id = f"decisions-{stem}"
            group = "Decisions"
        elif path.parent == KS / "workflow":
            page_id = f"workflow-{stem}"
        elif path.parent == KS:
            page_id = f"kstudio-{stem}"
        else:
            page_id = path.relative_to(WIKI).with_suffix("").as_posix().replace("/", "--").lower()
        pages.append(
            {
                "id": page_id,
                "title": title or stem.replace("-", " "),
                "path": path,
                "rel": rel,
                "group": group,
                "nav_title": {
                    WIKI / "Home.md": "项目概览",
                    WIKI / "README.md": "Wiki 导览",
                    WIKI / "Architecture.md": "架构与流程图",
                    WIKI / "Graph.md": "知识图谱",
                    WIKI / "Trajectories.md": "轨迹分析",
                    WIKI / "Tasks.md": "任务与产物",
                    WIKI / "Chronicle.md": "项目沿革",
                    WIKI / "Decisions.md": "决策索引",
                    KS / "workflow" / "GOALS.md": "项目目标",
                    KS / "ENGINEERING.md": "AI 工程说明",
                }.get(path),
            }
        )

    for p in preferred:
        if p.name == "Decisions.md":
            group = "Decisions"
        elif p.name in {"Architecture.md", "Graph.md"}:
            group = "Maps"
        elif p.name == "Trajectories.md":
            group = "Trajectories"
        else:
            group = "Overview"
        add(p, group)
    for p in extras:
        add(p, "Project", title=p.stem)
    dec = WIKI / "decisions"
    if dec.is_dir():
        for p in sorted(dec.glob("D*.md")):
            add(p, "Decisions")
    for p in sorted(WIKI.rglob("*.md")):
        add(p, "Overview")
    return pages


def project_path(path: Path) -> Path:
    path = Path(os.path.abspath(path))
    try:
        return ROOT.resolve() / path.relative_to(ROOT.absolute())
    except ValueError:
        return path


def project_resource(path: Path, resources: dict[Path, dict], *, max_source_bytes: int | None = None) -> dict | None:
    root = ROOT.resolve()
    resolved = path.resolve()
    if not path.is_relative_to(root) or not resolved.is_relative_to(root) or resolved.is_relative_to(OUT.resolve()):
        return None
    resource = resources.get(path)
    if resource is not None and (max_source_bytes is None or resource["kind"] != "artifact" or resource["note"] != "文件较大，打开原文件"):
        return resource
    relative = path.relative_to(root).as_posix()
    if resource is None:
        resource = {"path": path, "rel": relative, "title": relative, "nav_title": relative,
                    "id": "file-" + hashlib.sha256(relative.encode()).hexdigest()[:16],
                    "group": "Files", "kind": "artifact", "anchors": {}, "note": ""}
        resources[path] = resource
    if path.is_dir():
        resource["note"] = "项目目录"
        return resource
    if not path.is_file():
        resource.update(kind="missing", note="不可用：文件不存在")
        return resource
    mime = mimetypes.guess_type(path.name)[0] or ""
    # TypeScript shares the .ts suffix with MPEG transport streams.
    if (mime.startswith(("image/", "audio/", "video/")) and path.suffix.lower() != ".ts") or mime in ("text/html", "application/xhtml+xml", "application/pdf"):
        return resource
    try:
        # shortcut: large text stays at its original URL; raise the cap if large-source browsing is needed.
        if path.stat().st_size > (MAX_SOURCE_BYTES if max_source_bytes is None else max_source_bytes):
            resource["note"] = "文件较大，打开原文件"
            return resource
        content = path.read_bytes().decode("utf-8")
        if "\0" not in content:
            resource.update(kind="source", content=content, line_count=len(content.splitlines()), note="")
    except (OSError, UnicodeDecodeError):
        resource["note"] = "打开原文件"
    return resource


def artifact_path(path: Path) -> Path:
    return OUT / "artifacts" / path.relative_to(ROOT.resolve())


def project_file(path: Path) -> bool:
    resolved = path.resolve()
    root = ROOT.resolve()
    return path.is_relative_to(root) and resolved.is_relative_to(root) and not resolved.is_relative_to(OUT.resolve()) and path.is_file()


def css_dependencies(text: str) -> list[str]:
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    return [m[2] if m[2] is not None else m[4]
            for m in re.finditer(r'''url\(\s*(["']?)(.*?)\1\s*\)|@import\s+(["'])(.*?)\3''', text, re.S)]


class ArtifactReferences(HTMLParser):
    def __init__(self) -> None:
        super().__init__()
        self.urls: list[str] = []
        self.base: str | None = None
        self.styles: list[str] = []
        self.in_style = False

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        values = dict(attrs)
        if tag == "base" and self.base is None:
            self.base = values.get("href")
        if tag == "link" and set((values.get("rel") or "").lower().split()) & {"stylesheet", "icon", "preload", "modulepreload", "apple-touch-icon", "mask-icon"}:
            if values.get("href"):
                self.urls.append(values["href"])
        for name in {"script": ("src",), "img": ("src",),
                     "source": ("src",), "video": ("src", "poster"), "audio": ("src",),
                     "iframe": ("src",), "object": ("data",), "embed": ("src",),
                     "image": ("href", "xlink:href"), "use": ("href", "xlink:href")}.get(tag, ()):
            if values.get(name):
                self.urls.append(values[name])
        if tag in ("img", "source") and values.get("srcset"):
            self.urls.extend(part.strip().split()[0] for part in values["srcset"].split(",") if part.strip())
        self.urls.extend(css_dependencies(values.get("style") or ""))
        if tag == "style":
            self.in_style = True

    def handle_endtag(self, tag: str) -> None:
        if tag == "style":
            self.in_style = False
            self.styles.append("\n")

    def handle_data(self, data: str) -> None:
        if self.in_style:
            self.styles.append(data)


def artifact_dependencies(path: Path) -> list[Path]:
    base = path.parent
    if path.suffix.lower() in (".html", ".htm", ".svg"):
        parser = ArtifactReferences()
        with path.open(encoding="utf-8", errors="replace") as stream:
            for chunk in iter(lambda: stream.read(65536), ""):
                parser.feed(chunk)
        parser.close()
        urls = parser.urls + css_dependencies("".join(parser.styles))
        if parser.base:
            try:
                target = urlsplit(parser.base)
            except ValueError:
                return []
            if target.scheme or target.netloc:
                return []
            base = path.parent / unquote(target.path)
            if not target.path.endswith("/"):
                base = base.parent
    elif path.suffix.lower() == ".css":
        urls = css_dependencies(path.read_text(encoding="utf-8", errors="replace"))
    else:
        return []
    dependencies: list[Path] = []
    for href in urls:
        try:
            url = urlsplit(href)
        except ValueError:
            continue
        if not url.scheme and not url.netloc and url.path:
            dependencies.append(Path(os.path.abspath(base / unquote(url.path))))
    return dependencies


def copy_artifacts(paths: list[Path]) -> int:
    destination = OUT / "artifacts"
    if destination.exists():
        shutil.rmtree(destination)
    pending = [(project_path(path), frozenset()) for path in paths]
    copied: set[Path] = set()
    while pending:
        path, ancestors = pending.pop()
        if path in copied or not project_file(path):
            continue
        target = artifact_path(path)
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(path, target)
        copied.add(path)
        resolved = path.resolve()
        if resolved not in ancestors:
            pending.extend((dependency, ancestors | {resolved}) for dependency in artifact_dependencies(path))
    return len(copied)


def rewrite_md_links(body: str, pages: list[dict], source: Path, at_root: bool,
                     resources: dict[Path, dict] | None = None, references: list[dict] | None = None) -> str:
    by_path = {p["path"].resolve(): p for p in pages}
    output_dir = (OUT if at_root else PAGES).resolve()
    root_id = pages[0]["id"]

    def repl(m: re.Match[str]) -> str:
        if m.group(1):
            return m.group(0)
        image = m.group(0).startswith("![")
        label, href = m.group(3), m.group(4)
        try:
            url = urlsplit(href)
        except ValueError:
            return m.group(0)
        if url.scheme or url.netloc or not url.path:
            return m.group(0)
        path = project_path(source.parent / unquote(url.path))
        target = by_path.get(path.resolve())
        if target:
            path = OUT / "index.html" if target["id"] == root_id else PAGES / f"{target['id']}.html"
        resource = None if target or resources is None else project_resource(path, resources)
        note = ""
        fragment = url.fragment
        if resource and resource["kind"] != "missing" and path.is_file():
            path = artifact_path(path)
        if resource and resource["kind"] == "source" and not image:
            line = re.fullmatch(r"L([1-9]\d{0,8})(?:-L?([1-9]\d{0,8}))?", unquote(fragment)) if fragment else None
            if not fragment:
                path = PAGES / f"{resource['id']}.html"
            elif line and 1 <= int(line[1]) <= int(line[2] or line[1]) <= max(1, len(resource["content"].splitlines())):
                fragment = unquote(fragment)
                if line[2]:
                    resource["anchors"][fragment] = int(line[1])
                path = PAGES / f"{resource['id']}.html"
            else:
                note = "原文件：未匹配行号锚点"
        relative = quote(os.path.relpath(path.resolve(), output_dir).replace(os.sep, "/"), safe="/.-_")
        href = urlunsplit(('', '', relative, url.query, fragment))
        if resource and references is not None:
            reference = {"resource": resource, "href": href, "label": plain_text(md_inline(label)) or resource["rel"], "fragment": fragment, "note": note}
            if not any(r["href"] == href for r in references):
                references.append(reference)
        if resource and resource["kind"] == "missing":
            return f'{label}（不可用：`{resource["rel"]}`）'
        return f"{'!' if image else ''}[{label}]({href})"

    rewritten: list[str] = []
    fence = ""
    for line in body.splitlines(keepends=True):
        marker = re.match(r"^\s*(`{3,}|~{3,})", line)
        if marker:
            token = marker.group(1)
            if not fence:
                fence = token
            elif token[0] == fence[0] and len(token) >= len(fence):
                fence = ""
            rewritten.append(line)
        elif fence:
            rewritten.append(line)
        else:
            rewritten.append(re.sub(r"(`+)(.*?)\1|!?\[([^\]]*)\]\(([^)]+)\)", repl, line))
    return "".join(rewritten)


def resource_references(references: list[dict]) -> str:
    if not references:
        return ""
    entries: list[str] = []
    for reference in references:
        resource = reference["resource"]
        kind = "源文件" if resource["kind"] == "source" else "产物"
        note = reference["note"] or resource["note"] or kind
        target = resource["rel"] + ("#" + reference["fragment"] if reference["fragment"] else "")
        text = f'<strong>{html.escape(reference["label"])}</strong><span>{html.escape(target)} · {html.escape(note)}</span>'
        entries.append(f'<div class="resource-unavailable">{text}</div>' if resource["kind"] == "missing"
                       else f'<a href="{html.escape(reference["href"])}">{text}</a>')
    return '<section class="docs-resources" aria-label="项目文件与产物"><h2 class="nav-label">项目文件与产物</h2><div class="page-sources">' + "".join(entries) + '</div></section>'


def source_view(resource: dict) -> str:
    rows: list[str] = []
    for number, text in enumerate(resource["content"].splitlines() or [""], 1):
        aliases = "".join(f'<span class="source-range-anchor" id="{html.escape(anchor)}" aria-hidden="true"></span>'
                          for anchor, start in resource["anchors"].items() if start == number)
        rows.append(f'<span class="source-code-line" id="L{number}">{aliases}<a class="source-line-number" href="#L{number}" aria-label="第 {number} 行">{number}</a>{html.escape(text)}</span>')
    return '<p>点击行号可链接到该行。页脚可打开原文件。</p><pre class="source-viewer" tabindex="0"><code>' + "".join(rows) + '</code></pre>'


def project_name() -> str:
    man = KS / "MANIFEST.json"
    if man.is_file():
        try:
            return str(json.loads(man.read_text(encoding="utf-8")).get("project") or ROOT.name)
        except Exception:  # noqa: BLE001
            pass
    return ROOT.name


def find_asset_dir() -> Path:
    candidates = [
        ROOT / "runtime" / "docs" / "assets",
        ROOT / "runtime" / "content" / "docs" / "assets",
        VENDOR_ASSETS,
    ]
    for c in candidates:
        if (c / "styles.css").is_file():
            return c
    raise SystemExit(
        "error: KRun docs styles not found "
        "(expected runtime/docs/assets/styles.css or wiki-assets/styles.css)"
    )


def copy_assets() -> None:
    src = find_asset_dir()
    if ASSETS.exists():
        shutil.rmtree(ASSETS)
    ASSETS.mkdir(parents=True)
    for name in ("styles.css", "kense-mark.png", "kense-icon.png"):
        f = src / name
        if f.is_file():
            shutil.copy2(f, ASSETS / name)
    for name in ("wiki.css", "wiki-graph.js", "wiki-trajectory.js", "fira-code-latin-400-normal.woff2", "fira-code-latin-500-normal.woff2", "FiraCode-OFL.txt"):
        f = VENDOR_ASSETS / name
        if f.is_file():
            shutil.copy2(f, ASSETS / name)
    if not (ASSETS / "styles.css").is_file():
        raise SystemExit(f"error: styles.css missing in {src}")


def href_for(pid: str, current_id: str, root_id: str) -> str:
    if current_id == root_id:
        return "index.html" if pid == root_id else f"pages/{pid}.html"
    return "../index.html" if pid == root_id else f"{pid}.html"


def asset_prefix(current_id: str, root_id: str) -> str:
    return "./assets" if current_id == root_id else "../assets"


def build_chapter_nav(pages: list[dict], current_id: str, root_id: str) -> str:
    groups: dict[str, list[dict]] = {}
    for p in pages:
        groups.setdefault(p["group"], []).append(p)
    chunks: list[str] = []
    def link(page: dict) -> str:
        href = href_for(page["id"], current_id, root_id)
        current = ' aria-current="page"' if page["id"] == current_id else ""
        cls = ' class="nav-home"' if page["id"] == root_id else ""
        title = page.get("nav_title") or page["title"]
        match = re.match(r"^(D\d+)\s*[—–-]\s*(.*)$", title)
        label = (f'<span class="nav-id">{html.escape(match[1])}</span> {html.escape(match[2])}'
                 if match else html.escape(title))
        return f'<a{cls} href="{html.escape(href)}" title="{html.escape(page["title"])}"{current}><span>{label}</span></a>'

    for group in ("Overview", "Maps", "Trajectories", "Project", "Decisions"):
        items = groups.get(group, [])
        if not items:
            continue
        label = {
            "Overview": "项目概览",
            "Maps": "图解与图谱",
            "Trajectories": "轨迹分析",
            "Project": "工程与目标",
            "Decisions": "架构决策",
        }.get(group, group)
        chunks.append(f'<div class="nav-group"><p class="nav-group-label">{html.escape(label)}</p>')
        if group == "Decisions":
            records = [p for p in items if p["path"].parent.name == "decisions"]
            chunks.extend(link(p) for p in items if p not in records)
            if records:
                opened = " open" if any(p["id"] == current_id for p in records) else ""
                chunks.append(f'<details class="nav-records"{opened}><summary>决策记录 <span class="nav-count">{len(records)}</span></summary>')
                chunks.extend(link(p) for p in records)
                chunks.append("</details>")
        elif group == "Trajectories":
            index_pages = [p for p in items if p["path"].name == "Trajectories.md"]
            records = [p for p in items if p not in index_pages]
            chunks.extend(link(p) for p in index_pages)
            if records:
                opened = " open" if any(p["id"] == current_id for p in records) else ""
                chunks.append(
                    f'<details class="nav-records"{opened}><summary>任务回放 <span class="nav-count">{len(records)}</span></summary>'
                )
                chunks.extend(link(p) for p in records)
                chunks.append("</details>")
        else:
            chunks.extend(link(p) for p in items)
        chunks.append("</div>")
    return "\n".join(chunks)


def build_toc(toc: list[tuple[str, str, int]]) -> str:
    if not toc:
        return '<p class="nav-label">本页</p><nav><span class="source-line">（无二级标题）</span></nav>'
    roots: list[tuple[str, str, list]] = []
    children = None
    for slug, title, level in toc:
        node = (slug, title, [])
        if level == 2 or children is None:
            roots.append(node)
            children = node[2] if level == 2 else None
        else:
            children.append(node)

    def render(items: list) -> str:
        return '<ul>' + ''.join(
            f'<li><a href="#{html.escape(slug)}">{html.escape(title)}</a>{render(sub) if sub else ""}</li>'
            for slug, title, sub in items
        ) + '</ul>'

    return f'<p class="nav-label">本页</p><nav class="toc-outline" aria-label="本页目录">{render(roots)}</nav>'


def page_shell(
    *,
    title: str,
    description: str,
    project: str,
    wordmark: str,
    rel_source: str,
    built_at: str,
    current_id: str,
    root_id: str,
    pages: list[dict],
    body_html: str,
    toc: list[tuple[str, str, int]],
    heading_id: str,
    references_html: str = "",
    prev_p: dict | None,
    next_p: dict | None,
    interactive_html: str = "",
    extra_scripts: list[str] | None = None,
    immersive: bool = False,
) -> str:
    ap = asset_prefix(current_id, root_id)
    nav = build_chapter_nav(pages, current_id, root_id)
    toc_html = build_toc(toc)
    home_href = href_for(root_id, current_id, root_id)
    current_page = next(p for p in pages if p["id"] == current_id)
    group_label = {
        "Overview": "项目概览",
        "Maps": "图解与图谱",
        "Project": "工程与目标",
        "Decisions": "架构决策",
        "Files": "项目文件",
        "Trajectories": "轨迹分析",
    }.get(current_page["group"], current_page["group"])
    index_page = next((p for p in pages if p["path"] == WIKI / "Decisions.md"), None)
    directory_page = next((p for p in pages if p["path"] == WIKI / "README.md"), index_page)
    directory_link = (f'<a class="download-link" href="{html.escape(href_for(directory_page["id"], current_id, root_id))}">{"目录" if directory_page != index_page else "决策索引"}</a>'
                      if directory_page and directory_page["id"] != root_id else "")
    category = (f'<a href="{html.escape(href_for(index_page["id"], current_id, root_id))}">{group_label}</a>'
                if current_page["group"] == "Decisions" and index_page and index_page["id"] != current_id
                else f'<span>{html.escape(group_label)}</span>')
    decision_id = re.match(r"^(D\d+)\s*[—–-]", title)
    current_label = current_page.get("nav_title") or (decision_id[1] if decision_id else title)
    current_crumb = f'<span aria-current="page" title="{html.escape(title)}" aria-label="{html.escape(title)}">{html.escape(current_label)}</span>'
    breadcrumb = current_crumb if current_label == group_label else f'{category}<span aria-hidden="true">/</span>{current_crumb}'
    original = project_path(ROOT / rel_source)
    original = artifact_path(original) if project_file(original) else original
    source_href = quote(os.path.relpath(original.resolve(), (OUT if current_id == root_id else PAGES).resolve()).replace(os.sep, "/"), safe="/.-_")
    mobile_toc = f'<details class="mobile-navigation page-toc"><summary>本页目录</summary><div class="toc-content">{toc_html}</div></details>' if toc else ""

    nav_prev_next = ""
    if prev_p or next_p:
        left = (
            f'<a href="{html.escape(href_for(prev_p["id"], current_id, root_id))}">'
            f'<span>上一篇</span><strong>{html.escape(prev_p["title"])}</strong></a>'
            if prev_p
            else "<span></span>"
        )
        right = (
            f'<a href="{html.escape(href_for(next_p["id"], current_id, root_id))}">'
            f'<span>下一篇</span><strong>{html.escape(next_p["title"])}</strong></a>'
            if next_p
            else "<span></span>"
        )
        nav_prev_next = f'<nav class="page-navigation" aria-label="相邻章节">{left}{right}</nav>'

    body_class = "wiki-workbench" if immersive else ""
    if immersive:
        main_inner = f"""
      <h1 id="{html.escape(heading_id)}" class="wiki-workbench-title">{html.escape(title)}</h1>
      <div class="wiki-workbench-stage">
        {interactive_html}
      </div>"""
        toc_aside = ""
    else:
        main_inner = f"""
      <details class="mobile-navigation">
        <summary>章节导航</summary>
        <nav>{nav}</nav>
      </details>
      <nav class="breadcrumb" aria-label="面包屑">
        <a href="{html.escape(home_href)}">{html.escape(project)}</a><span aria-hidden="true">/</span>
        {breadcrumb}
      </nav>
      <header class="article-heading">
        <p class="eyebrow">PROJECT WIKI</p>
        <h1 id="{html.escape(heading_id)}">{html.escape(title)}</h1>
      </header>
      {mobile_toc}
      <article class="prose">
{body_html}
      </article>
      {interactive_html}
      {references_html}
      {nav_prev_next}
      <footer class="docs-footer">
        <div class="article-meta wiki-provenance">
          <span>来源：<a href="{html.escape(source_href)}"><code>{html.escape(rel_source)}</code></a></span>
          <span>生成：<time datetime="{html.escape(built_at)}">{html.escape(built_at)}</time></span>
          <span>wiki ≠ Pass</span>
        </div>
      </footer>"""
        toc_aside = f"""
    <aside class="docs-toc" aria-label="本页目录">
      <div class="toc-content">
        {toc_html}
      </div>
    </aside>"""

    return f"""<!doctype html>
<html lang="zh-CN">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>{html.escape(title)} · {html.escape(project)} Wiki</title>
  <meta name="description" content="{html.escape(description)}" />
  <link rel="icon" href="{ap}/kense-icon.png" />
  <link rel="stylesheet" href="{ap}/styles.css" />
  <link rel="stylesheet" href="{ap}/wiki.css" />
</head>
<body class="{body_class}">
  <a class="skip-link" href="#content">跳到正文</a>
  {"" if immersive else f'''<header class="docs-header">
    <a class="docs-brand" href="{html.escape(home_href)}">
      <img class="brand-logo" src="{ap}/kense-mark.png" width="28" height="28" alt="Kense" />
      <span>Kense</span>
      <span class="header-divider">/</span>
      <span class="docs-wordmark">{html.escape(wordmark)}</span>
    </a>
    <nav class="header-links" aria-label="站点">
      <a href="{html.escape(home_href)}">Wiki</a>
      {directory_link}
    </nav>
  </header>'''}
  <div class="docs-layout">
    {"" if immersive else f'''<aside class="docs-sidebar" aria-label="章节">
      <div class="sidebar-heading">
        <img class="sidebar-logo" src="{ap}/kense-mark.png" width="22" height="22" alt="" />
        <div>
          <strong>{html.escape(project)}</strong>
          <span>项目知识 · .kstudio/wiki</span>
        </div>
      </div>
      <nav class="chapter-nav" aria-label="文档目录">
        <p class="nav-label">Wiki</p>
        {nav}
      </nav>
      <div class="docs-version"><span class="version-dot"></span> /k-wiki · KRun docs style</div>
    </aside>'''}
    <main id="content" tabindex="-1">
{main_inner}
    </main>
{toc_aside}
  </div>
  {"" if immersive else '''<script>
    const menu = document.querySelector('.chapter-nav');
    const current = menu && menu.querySelector('[aria-current="page"]');
    if (menu && current) {
      const offset = current.getBoundingClientRect().top - menu.getBoundingClientRect().top;
      if (offset < 0 || offset + current.offsetHeight > menu.clientHeight) {
        menu.scrollTop += offset - menu.clientHeight / 2;
      }
    }
  </script>'''}
  {"".join(f'<script src="{html.escape(asset_prefix(current_id, root_id))}/{html.escape(name)}"></script>' for name in (extra_scripts or []))}
</body>
</html>
"""


def read_head() -> str:
    head = KS / "workflow" / "HEAD"
    if head.is_file():
        return head.read_text(encoding="utf-8").strip().splitlines()[0].strip()
    return ""


def list_skills() -> list[str]:
    skills_dir = KS / "skills"
    if not skills_dir.is_dir():
        return []
    return sorted(p.name for p in skills_dir.iterdir() if p.is_dir() and p.name.startswith("k-"))


def ensure_map_markdown(project: str, tasks: list[dict] | None = None) -> None:
    """Create/refresh Architecture / Graph / Trajectories narrative pages."""
    diagrams = "diagrams"
    architecture = WIKI / "Architecture.md"
    architecture.write_text(
        f"""# 架构与流程图

Kense OS 纸面风格图解（`#F8F6F0` / `#141413` / `#4E60FF`）。由 `/k-wiki` 根据当前 HEAD、席位与技能自动生成；**图 ≠ Pass**。

## 项目架构

![{project} 项目架构]({diagrams}/architecture.svg)

## 业务流程

![{project} 业务流程]({diagrams}/flow.svg)

## 指挥派工时序

![{project} 指挥派工时序]({diagrams}/sequence.svg)

## 相关

- [知识图谱](Graph.md)（Obsidian 式力导向）
- [任务轨迹](Trajectories.md)（分析与回放）
- [任务与产物](Tasks.md)
""",
        encoding="utf-8",
    )
    graph = WIKI / "Graph.md"
    graph.write_text(
        """# 知识图谱

本地 wiki 双链 / 相对链接的力导向图。顶栏计数、右上「图谱设置」浮层、筛选/显示/布局力、左下缩放条、列表切换；100×100 坐标 SVG。**图谱 ≠ Pass**。

操作：拖动画布平移；拖节点；滚轮定点缩放；单击打开；⌘/Ctrl+单击设局部中心；方向键平移画布；`+`/`-`/`0` 缩放复位。
""",
        encoding="utf-8",
    )
    tasks = tasks or parse_task_entries(WIKI / "Tasks.md")
    traj_dir = WIKI / "trajectories"
    traj_dir.mkdir(parents=True, exist_ok=True)
    links = []
    for task in tasks:
        stub = traj_dir / f"{task['id']}.md"
        stub.write_text(
            f"""# {task['id']} — 轨迹回放

任务：{task['title']}

任务索引：[任务与产物](../Tasks.md)；实际执行记录：`.kstudio/evidence/{task['id']}/timeline.jsonl`。

仅回放明确绑定本任务的实际执行步骤；未记录的过程显示「暂无执行记录」。关联产物在事件详情或任务台账查看，不把文件库存当执行。**轨迹 ≠ Pass**。
""",
            encoding="utf-8",
        )
        links.append(f"- [{task['id']} — {task['title']}](trajectories/{task['id']}.md)")
    (WIKI / "Trajectories.md").write_text(
        "# 任务轨迹\n\n"
        "`Tasks.md` 仅用于选择任务；轨迹来自明确绑定该任务的 `timeline.jsonl` 实际执行记录。"
        "无执行记录时显示「暂无执行记录」；独立文件、修改时间和验收报告不构成执行步骤。"
        "回放控件支持播放 / 步进 / 倍速 / 筛选，关联产物在事件详情或任务台账查看。"
        "**轨迹 ≠ 新验收 / ≠ Pass**。\n\n"
        + ("\n".join(links) + "\n" if links else "暂无任务入账。\n"),
        encoding="utf-8",
    )


def wiki_link_targets(markdown: str) -> list[tuple[str, bool]]:
    visible = []
    fence = ""
    for line in markdown.splitlines():
        marker = re.match(r"^\s*(`{3,}|~{3,})", line)
        if marker:
            token = marker[1]
            if not fence:
                fence = token
            elif token[0] == fence[0] and len(token) >= len(fence):
                fence = ""
            continue
        if not fence:
            visible.append(re.sub(r"(`+).*?\1", "", line))
    targets = []
    for match in re.finditer(r"\[\[([^\]]+)\]\]|(?<!!)\[([^\]]+)\]\(([^)]+)\)", "\n".join(visible)):
        target = match[1].split("|", 1)[0].strip() if match[1] else match[3]
        try:
            url = urlsplit(target)
        except ValueError:
            continue
        if not url.scheme and not url.netloc and url.path:
            targets.append((unquote(url.path), bool(match[1])))
    return targets


def build_graph_payload(pages: list[dict], current_id: str, root_id: str) -> dict:
    nodes = []
    edges = []
    seen = set()
    by_path = {p["path"].resolve(): p for p in pages}
    by_stem: dict[str, list[dict]] = {}
    for page in pages:
        by_stem.setdefault(page["path"].stem.lower(), []).append(page)
    for page in pages:
        nodes.append(
            {
                "id": page["id"],
                "title": page.get("nav_title") or page["title"],
                "group": page["group"],
                "path": page["rel"],
                "folders": [page["group"]] + ["/".join(page["path"].relative_to(WIKI).parts[:index])
                    for index in range(1, len(page["path"].relative_to(WIKI).parts))] if page["path"].is_relative_to(WIKI) else [page["group"]],
                "tags": sorted(set(re.findall(r"(?:^|[\s(\[{])#([\w-]{1,40})", page.get("_raw", page["path"].read_text(encoding="utf-8"))))),
                "href": href_for(page["id"], current_id, root_id),
            }
        )
        for target, wikilink in wiki_link_targets(page.get("_raw", page["path"].read_text(encoding="utf-8"))):
            resolved = None
            candidate = project_path(page["path"].parent / target)
            if candidate.resolve() in by_path:
                resolved = by_path[candidate.resolve()]
            elif wikilink:
                candidate_md = candidate.with_suffix(".md") if not candidate.suffix else candidate
                resolved = by_path.get(candidate_md.resolve())
                if resolved is None and "/" not in target:
                    matches = by_stem.get(Path(target).stem.lower(), [])
                    resolved = matches[0] if len(matches) == 1 else None
            if not resolved or resolved["id"] == page["id"]:
                continue
            key = (page["id"], resolved["id"])
            if key in seen:
                continue
            seen.add(key)
            edges.append({"from": page["id"], "to": resolved["id"]})
    return {"nodes": nodes, "edges": edges, "opened": root_id}


def workbench_back_html(href: str) -> str:
    return f'''<a class="wiki-workbench-back" href="{html.escape(href, quote=True)}" title="返回文档" aria-label="返回文档"><svg aria-hidden="true" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"><path d="m12 19-7-7 7-7M5 12h14"/></svg></a>'''


def graph_interactive_html(payload: dict, back_href: str = "../index.html") -> str:
    data = json.dumps(payload, ensure_ascii=False).replace("<", "\\u003c")
    return f"""
<section id="wiki-graph" class="wiki-graph" aria-label="知识图谱" data-graph-stage>
  <header class="wiki-graph-header">
    {workbench_back_html(back_href)}
    <button type="button" class="wiki-icon-btn" data-settings-toggle aria-label="图谱设置" aria-expanded="true" title="图谱设置">
      <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"><path d="M21 4h-7M10 4H3M21 12h-9M8 12H3M21 20h-5M12 20H3M14 2v4M8 10v4M16 18v4"/></svg>
    </button>
    <button type="button" class="wiki-icon-btn" data-list-toggle aria-label="列表/画布" aria-pressed="false" title="列表/画布">
      <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7"><line x1="8" y1="6" x2="21" y2="6"/><line x1="8" y1="12" x2="21" y2="12"/><line x1="8" y1="18" x2="21" y2="18"/><line x1="3" y1="6" x2="3.01" y2="6"/><line x1="3" y1="12" x2="3.01" y2="12"/><line x1="3" y1="18" x2="3.01" y2="18"/></svg>
    </button>
    <span class="wiki-graph-count" role="status" data-graph-count></span>
  </header>
  <aside class="wiki-graph-settings" data-graph-settings aria-label="图谱设置">
    <header>
      <span>图谱设置</span>
      <span class="wiki-graph-settings-actions">
        <button type="button" class="wiki-icon-btn" data-reset-settings aria-label="重置设置" title="重置设置">
          <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7"><polyline points="1 4 1 10 7 10"/><path d="M3.51 15a9 9 0 1 0 2.13-9.36L1 10"/></svg>
        </button>
        <button type="button" class="wiki-icon-btn" data-close-settings aria-label="关闭设置" title="关闭">
          <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7"><line x1="18" y1="6" x2="6" y2="18"/><line x1="6" y1="6" x2="18" y2="18"/></svg>
        </button>
      </span>
    </header>
    <details open>
      <summary>筛选</summary>
      <input type="search" data-graph-search placeholder="搜索文件…" aria-label="搜索文件…" />
      <div class="wiki-graph-scope" role="group" aria-label="范围">
        <button type="button" data-scope="all" aria-pressed="true">全部条目</button>
        <button type="button" data-scope="local" aria-pressed="false">当前条目</button>
      </div>
      <label class="wiki-graph-switch"><span>显示孤立条目</span><span class="wiki-switch"><input type="checkbox" data-orphans checked /><span></span></span></label>
    </details>
    <details open>
      <summary>分组</summary>
      <div data-graph-groups></div>
      <button type="button" class="wiki-graph-add-group" data-add-group>+ 新建分组</button>
    </details>
    <details open>
      <summary>显示</summary>
      <label class="wiki-graph-switch"><span>显示箭头</span><span class="wiki-switch"><input type="checkbox" data-setting="arrows" /><span></span></span></label>
      <label class="wiki-graph-slider"><span>标签显示阈值 <output data-setting-out="labelThreshold">1</output></span><input type="range" min="0.5" max="3.5" step="0.1" value="1" data-setting="labelThreshold" /></label>
      <label class="wiki-graph-slider"><span>节点大小 <output data-setting-out="nodeScale">1</output></span><input type="range" min="0.5" max="3" step="0.1" value="1" data-setting="nodeScale" /></label>
      <label class="wiki-graph-slider"><span>连线粗细 <output data-setting-out="linkWidth">1</output></span><input type="range" min="0.5" max="4" step="0.1" value="1" data-setting="linkWidth" /></label>
    </details>
    <details>
      <summary>布局力</summary>
      <label class="wiki-graph-slider"><span>向心力 <output data-setting-out="centerStrength">0.02</output></span><input type="range" min="0" max="0.08" step="0.005" value="0.02" data-setting="centerStrength" /></label>
      <label class="wiki-graph-slider"><span>排斥力 <output data-setting-out="repulsion">42</output></span><input type="range" min="5" max="100" step="1" value="42" data-setting="repulsion" /></label>
      <label class="wiki-graph-slider"><span>连接力 <output data-setting-out="linkStrength">0.04</output></span><input type="range" min="0.005" max="0.12" step="0.005" value="0.04" data-setting="linkStrength" /></label>
      <label class="wiki-graph-slider"><span>连接距离 <output data-setting-out="linkDistance">18</output></span><input type="range" min="5" max="40" step="1" value="18" data-setting="linkDistance" /></label>
      <div class="wiki-graph-force-actions"><button type="button" data-animate>重新布局</button></div>
    </details>
  </aside>
  <div class="wiki-graph-body">
    <p class="wiki-graph-empty" data-graph-empty role="status" hidden>没有匹配的条目</p>
    <nav class="wiki-graph-list" data-graph-list aria-label="图谱列表"></nav>
    <nav class="wiki-graph-canvas" aria-label="知识图谱画布">
      <svg data-graph-svg viewBox="0 0 100 100" class="wiki-graph-svg" role="group" tabindex="0" aria-label="知识图谱画布" aria-description="方向键平移，+/- 缩放，0 复位。单击打开；⌘/Ctrl+单击设为局部中心。"></svg>
    </nav>
  </div>
  <div class="wiki-graph-zoom" aria-label="缩放">
    <button type="button" class="wiki-icon-btn" data-zoom-out aria-label="缩小" title="缩小">
      <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7"><line x1="5" y1="12" x2="19" y2="12"/></svg>
    </button>
    <button type="button" class="wiki-icon-btn" data-zoom-in aria-label="放大" title="放大">
      <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7"><line x1="12" y1="5" x2="12" y2="19"/><line x1="5" y1="12" x2="19" y2="12"/></svg>
    </button>
    <button type="button" class="wiki-icon-btn" data-zoom-reset aria-label="复位视图" title="复位">
      <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"><path d="M3 7V5a2 2 0 0 1 2-2h2M17 3h2a2 2 0 0 1 2 2v2M21 17v2a2 2 0 0 1-2 2h-2M7 21H5a2 2 0 0 1-2-2v-2"/></svg>
    </button>
    <output data-zoom-level>100%</output>
  </div>
</section>
<script type="application/json" id="wiki-graph-data">{data}</script>
"""


def parse_task_entries(tasks_md: Path) -> list[dict]:
    if not tasks_md.is_file():
        return []
    entries: list[dict] = []
    current: dict | None = None
    for line in tasks_md.read_text(encoding="utf-8").splitlines():
        heading = re.match(r"^##\s+(T[\w.-]+)\s*[—–-]\s*(.+)$", line)
        if heading:
            current = {
                "id": heading.group(1),
                "title": heading.group(2).strip(),
                "date": "",
                "result": "",
                "artifacts": [],
            }
            entries.append(current)
            continue
        if not current:
            continue
        if "记录日期" in line or "完成日期" in line:
            current["date"] = re.sub(r"^[-*]\s*", "", line).strip()
        elif "结果" in line or "完成结果" in line:
            current["result"] = re.sub(r"^[-*]\s*", "", line).strip()
        for match in re.finditer(r"\[([^\]]+)\]\(([^)]+)\)", line):
            current["artifacts"].append({"label": match.group(1), "href": match.group(2)})
    return entries


def collect_task_events(task: dict) -> list[dict]:
    """Read task-bound execution records; ledgers and evidence inventories are not events."""
    events: list[dict] = []
    timeline = KS / "evidence" / task["id"] / "timeline.jsonl"
    local = project_file(timeline)
    sources = [timeline] if local else sorted((KS / "workflow" / "waves").glob("*/timeline.jsonl"))
    kinds = {"prompt", "note", "read", "search", "edit", "exec", "tool", "mcp", "skill", "subagent",
             "task", "verify", "response", "llm", "model_switch", "compaction", "delay", "error", "retry", "artifact"}

    def reject_constant(value):
        raise ValueError("non-finite JSON number: " + value)

    def valid_number(value):
        return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value) and value >= 0

    for source in sources:
        if not project_file(source):
            continue
        source_id = hashlib.sha256(source.relative_to(ROOT).as_posix().encode()).hexdigest()[:8]
        for index, line in enumerate(source.read_text(encoding="utf-8").splitlines()):
            try:
                row = json.loads(line, parse_constant=reject_constant)
            except ValueError:
                continue
            if not isinstance(row, dict) or not isinstance(row.get("kind"), str) or row["kind"] not in kinds:
                continue
            if str(row.get("time_source", "")).startswith(("文件修改时间", "任务台账")):
                continue
            refs = row.get("refs") if isinstance(row.get("refs"), dict) else {}
            bindings = [value for value in (row.get("task_id"), refs.get("task_id")) if value is not None]
            if any(value != task["id"] for value in bindings) or (not local and not bindings):
                continue
            at = row.get("at", row.get("timestamp", ""))
            try:
                parsed = datetime.fromisoformat(str(at).replace("Z", "+00:00"))
                ts = parsed.timestamp() * 1000 if parsed.tzinfo is not None else None
            except ValueError:
                ts = None
            status = row.get("status", "unknown")
            if not isinstance(status, str) or status not in {"success", "error", "running", "unknown"}:
                status = "unknown"
            origin = row.get("source")
            if not isinstance(origin, dict):
                origin = {"path": source.relative_to(ROOT).as_posix(), "line": index + 1}
            item = {
                "id": row.get("id") if isinstance(row.get("id"), str) and row["id"] else f"{task['id']}-tl-{source_id}-{index}",
                "task_id": task["id"], "kind": row["kind"],
                "title": row.get("title") or row.get("note") or row["kind"],
                "detail": row["detail"] if "detail" in row else json.dumps(row, ensure_ascii=False, indent=2),
                "role": str(row.get("role") or row.get("role_id") or row.get("agent_id") or ""),
                "status": status, "at": at, "t": ts, "source": origin,
                "time_source": "执行记录时间" if ts is not None else "执行记录（时间缺失或无时区）",
                "paths": [path for path in row.get("paths", []) if isinstance(path, str)] if isinstance(row.get("paths"), list) else [],
            }
            for key in ("model", "command", "taskId", "call_id", "tool_name", "stage", "seq"):
                if key in row:
                    item[key] = row[key]
            if valid_number(row.get("durationMs")):
                item["durationMs"] = row["durationMs"]
            if isinstance(row.get("tokenUsage"), dict):
                item["tokenUsage"] = {key: value for key, value in row["tokenUsage"].items()
                                      if key in {"input", "output", "total", "context"} and valid_number(value)}
            if isinstance(row.get("signals"), list):
                signals = []
                for signal in row["signals"]:
                    if not isinstance(signal, dict):
                        continue
                    if signal.get("kind") == "delay" and valid_number(signal.get("durationMs")):
                        signals.append({"kind": "delay", "durationMs": signal["durationMs"]})
                    elif signal.get("kind") == "model_switch" and isinstance(signal.get("from"), str) and isinstance(signal.get("to"), str):
                        signals.append({"kind": "model_switch", "from": signal["from"], "to": signal["to"]})
                item["signals"] = signals
            events.append(item)
    # JSONL order is the recorded step order; missing timestamps never move steps to the end.
    if not local and events and all(event["t"] is not None for event in events):
        events.sort(key=lambda event: event["t"])
    return events


def execution_event_resources(event: dict, resources: dict[Path, dict], current_id: str, root_id: str) -> None:
    output = OUT if current_id == root_id else PAGES

    def href(resource: dict) -> str:
        if resource["kind"] == "source":
            return href_for(resource["id"], current_id, root_id)
        return quote(os.path.relpath(artifact_path(resource["path"]), output).replace(os.sep, "/"), safe="/.-_")

    origin = event.get("source") or {}
    if isinstance(origin.get("path"), str):
        path = project_path(ROOT / origin["path"])
        resource = project_resource(path, resources, max_source_bytes=2 * MAX_SOURCE_BYTES)
        if resource and resource["kind"] != "missing" and project_file(path):
            event["source_href"] = href(resource)
            line = origin.get("line")
            if resource["kind"] == "source" and isinstance(line, int) and not isinstance(line, bool) and 1 <= line <= resource.get("line_count", 0):
                event["source_href"] += f"#L{line}"
    files = []
    for name in event.get("paths", []):
        path = project_path(ROOT / name)
        resource = project_resource(path, resources)
        if resource and resource["kind"] != "missing" and project_file(path):
            files.append({"path": name, "href": href(resource)})
    if files:
        event["files"] = files
        if event["kind"] == "artifact":
            event["href"] = files[0]["href"]


def trajectory_interactive_html(task: dict, events: list[dict], task_options: list[dict] | None = None, back_href: str = "../index.html") -> str:
    payload_events = [{key: value for key, value in event.items() if not key.startswith("_")} for event in events]
    payload = {"task": {"id": task["id"], "title": task["title"]}, "events": payload_events, "tasks": task.get("tasks", []), "metrics": task.get("metrics"), "task_options": task_options or [], "project_scope": task_options is not None}
    data = json.dumps(payload, ensure_ascii=False).replace("<", "\\u003c")
    selector_hidden = "" if task_options else " hidden"
    selected_title = html.escape(task["title"], quote=True)
    selected_id = html.escape(task["id"], quote=True)
    return f"""
<section id="wiki-trajectory" class="wiki-traj" aria-label="任务执行过程">
  <header class="wiki-traj-task-header" data-traj-task-header>
    {workbench_back_html(back_href)}
    <div class="wiki-traj-task-select" data-task-select{selector_hidden}>
      <button type="button" class="wiki-traj-task-trigger" id="analysis-task" data-task-trigger data-selected-value="{selected_id}" aria-label="选择要分析的任务" aria-haspopup="listbox" aria-expanded="false" aria-controls="wiki-traj-task-list" title="{selected_title}">
        <span data-task-value>{selected_title}</span>
        <svg aria-hidden="true" width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7"><path d="m6 9 6 6 6-6"/></svg>
      </button>
      <div class="wiki-traj-task-popup" data-task-popup hidden>
        <input type="search" data-task-search role="combobox" aria-label="选择要分析的任务" aria-autocomplete="list" aria-expanded="true" aria-controls="wiki-traj-task-list" placeholder="搜索" />
        <ul id="wiki-traj-task-list" data-task-options role="listbox" aria-label="选择要分析的任务"></ul>
      </div>
    </div>
    <span class="wiki-traj-process-label" title="任务执行过程">任务执行过程</span>
  </header>
  <div class="wiki-traj-content" data-traj-content>
  <div class="wiki-traj-metrics" data-traj-metrics></div>
  <div class="wiki-traj-main">
    <div class="wiki-traj-map" data-traj-map></div>
    <aside class="wiki-traj-inspector" data-traj-inspector aria-label="事件详情"></aside>
  </div>
  <div class="wiki-traj-playback" data-traj-playback role="group" aria-label="回放控件">
    <button type="button" class="wiki-icon-btn" data-traj-prev aria-label="上一步" title="上一步">
      <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7"><polygon points="19 20 9 12 19 4 19 20"/><line x1="5" y1="19" x2="5" y2="5"/></svg>
    </button>
    <button type="button" class="wiki-traj-play" data-traj-play aria-pressed="false">播放</button>
    <button type="button" class="wiki-icon-btn" data-traj-next aria-label="下一步" title="下一步">
      <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7"><polygon points="5 4 15 12 5 20 5 4"/><line x1="19" y1="5" x2="19" y2="19"/></svg>
    </button>
    <div class="wiki-seg" role="radiogroup" aria-label="时间线坐标">
      <button type="button" data-axis="step" role="radio" aria-checked="true">按步骤</button>
      <button type="button" data-axis="time" role="radio" aria-checked="false">按时间</button>
    </div>
    <div class="wiki-seg" role="radiogroup" aria-label="回放速度">
      <button type="button" data-speed="1" role="radio" aria-checked="true">1×</button>
      <button type="button" data-speed="4" role="radio" aria-checked="false">4×</button>
      <button type="button" data-speed="16" role="radio" aria-checked="false">16×</button>
    </div>
    <span class="wiki-traj-playback-meta">
      <span data-traj-step></span>
      · <span data-traj-time>—</span>
    </span>
    <button type="button" class="wiki-icon-btn" data-traj-collapse aria-expanded="true" aria-label="折叠时间线"></button>
  </div>
  <div class="wiki-traj-timeline-panel" data-traj-timeline-panel>
    <div class="wiki-traj-filters-bar" data-traj-filters role="group" aria-label="筛选"></div>
    <div class="wiki-traj-timeline-wrap" data-traj-timeline-wrap></div>
  </div>
  </div>
</section>
<script type="application/json" id="wiki-trajectory-data">{data}</script>
"""


def main() -> int:
    ap = argparse.ArgumentParser(description="Build .kstudio/wiki site in KRun docs style")
    ap.parse_args()
    if not WIKI.is_dir():
        print("error: missing .kstudio/wiki/", file=sys.stderr)
        return 2

    built_at = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%MZ")
    proj = project_name()
    wordmark = "Wiki"
    head = read_head()
    tasks = parse_task_entries(WIKI / "Tasks.md")
    ensure_map_markdown(proj, tasks)
    diagram_names = write_diagrams(
        WIKI / "diagrams",
        project=proj,
        head=head,
        seats=list("OBRMISD"),
        skills=list_skills(),
    )

    pages = collect_pages()
    if not pages:
        print("error: no markdown pages under .kstudio/wiki", file=sys.stderr)
        return 2

    # Nested trajectory stubs belong in the Trajectories nav group.
    for page in pages:
        if page["path"].parent.name == "trajectories":
            page["group"] = "Trajectories"
            page["nav_title"] = page["path"].stem

    OUT.mkdir(parents=True, exist_ok=True)
    PAGES.mkdir(parents=True, exist_ok=True)
    for old in PAGES.glob("*.html"):
        old.unlink()
    copy_assets()

    root_id = pages[0]["id"]

    # refine titles from H1
    for p in pages:
        raw = p["path"].read_text(encoding="utf-8")
        hm = re.search(r"^#\s+(.+)$", raw, re.M)
        if hm:
            p["title"] = plain_text(md_inline(hm.group(1).strip()))
        p["_raw"] = raw

    task_by_id = {task["id"]: task for task in tasks}
    task_pages = {page["path"].stem: page["id"] for page in pages if page["path"].parent.name == "trajectories"}
    resources: dict[Path, dict] = {}
    for idx, p in enumerate(pages):
        references: list[dict] = []
        raw = rewrite_md_links(p["_raw"], pages, p["path"], idx == 0, resources, references)
        body_html, toc, heading_id = md_to_html(raw, p["title"])
        # drop duplicate H1 inside prose (already in article-heading)
        body_html = re.sub(r"<h1[^>]*>.*?</h1>\s*", "", body_html, count=1, flags=re.S)
        desc_m = re.search(r"<p>(.*?)</p>", body_html, re.S)
        description = plain_text(desc_m.group(1))[:160] if desc_m else p["title"]
        siblings = [candidate for candidate in pages if candidate["group"] == p["group"]]
        position = siblings.index(p)
        prev_p = siblings[position - 1] if position else None
        next_p = siblings[position + 1] if position + 1 < len(siblings) else None
        interactive_html = ""
        extra_scripts: list[str] = []
        immersive = False
        page_title = p["title"]
        if p["path"].name == "Graph.md":
            interactive_html = graph_interactive_html(build_graph_payload(pages, p["id"], root_id), href_for(root_id, p["id"], root_id))
            extra_scripts = ["wiki-graph.js"]
            immersive = True
        elif p["path"].name == "Trajectories.md" or p["path"].parent.name == "trajectories":
            is_index = p["path"].name == "Trajectories.md"
            task = (tasks[0] if tasks else None) if is_index else task_by_id.get(p["path"].stem)
            if task or is_index:
                events = collect_task_events(task) if task else []
                for event in events:
                    execution_event_resources(event, resources, p["id"], root_id)
                options = [{"id": item["id"], "title": item["title"], "href": href_for(task_pages[item["id"]], p["id"], root_id)}
                           for item in tasks if item["id"] in task_pages]
                interactive_html = trajectory_interactive_html(task or {"id": "", "title": "轨迹分析"}, events, options, href_for(root_id, p["id"], root_id))
                extra_scripts = ["wiki-trajectory.js"]
                immersive = True
                page_title = f"轨迹分析 — {task['title']}" if task else "轨迹分析"
                description = f"{task['id']} — {task['title']}" if task else "暂无可分析的任务"
        doc = page_shell(
            title=page_title,
            description=description,
            project=proj,
            wordmark=wordmark,
            rel_source=p["rel"],
            built_at=built_at,
            current_id=p["id"],
            root_id=root_id,
            pages=pages,
            body_html=body_html,
            toc=toc,
            heading_id=heading_id,
            references_html="" if immersive else resource_references(references),
            prev_p=None if immersive else prev_p,
            next_p=None if immersive else next_p,
            interactive_html=interactive_html,
            extra_scripts=extra_scripts,
            immersive=immersive,
        )
        if idx == 0:
            (OUT / "index.html").write_text(doc, encoding="utf-8")
            # Keep old root-page links working at the canonical URL, including fragments.
            doc = '''<!doctype html><html lang="zh-CN"><head><meta charset="utf-8">
<meta http-equiv="refresh" content="0;url=../index.html"><title>文档首页</title>
<script>location.replace('../index.html' + location.hash);</script></head>
<body><a href="../index.html">打开文档首页</a></body></html>'''
        (PAGES / f"{p['id']}.html").write_text(doc, encoding="utf-8")

    sources = [resource for resource in resources.values() if resource["kind"] == "source"]
    for resource in sources:
        doc = page_shell(title=resource["title"], description="项目源文件：" + resource["rel"],
                         project=proj, wordmark=wordmark, rel_source=resource["rel"], built_at=built_at,
                         current_id=resource["id"], root_id=root_id, pages=pages + [resource],
                         body_html=source_view(resource), toc=[], heading_id="source-file",
                         prev_p=None, next_p=None)
        (PAGES / f"{resource['id']}.html").write_text(doc, encoding="utf-8")

    diagram_paths = [WIKI / "diagrams" / name for name in diagram_names]
    copied = copy_artifacts(
        [p["path"] for p in pages]
        + [resource["path"] for resource in resources.values()]
        + diagram_paths
    )

    index = (OUT / "index.html").resolve()
    print("=== k-wiki site built (KRun docs style) ===")
    print(f"assets: {find_asset_dir()}")
    print(f"pages: {len(pages)}")
    print(f"diagrams: {len(diagram_names)}")
    print(f"trajectories: {len(tasks)}")
    print(f"source viewers: {len(sources)}")
    print(f"packaged files: {copied}")
    print(f"out: {index}")
    print(f"open: {index.as_uri()}")
    print("tip: open the file URL in a browser (macOS: open <path>)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
