#!/usr/bin/env python3
"""Regression checks for the standalone, offline wiki generator."""
import contextlib
import importlib.util
import io
import json
import re
import tempfile
import unittest
from html.parser import HTMLParser
from pathlib import Path
from unittest.mock import patch
from urllib.parse import unquote, urlsplit

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("wiki_site", ROOT / ".kstudio/workflow/wiki-site.py")
wiki = importlib.util.module_from_spec(spec)
spec.loader.exec_module(wiki)


class Links(HTMLParser):
    def __init__(self, text):
        super().__init__()
        self.urls = []
        self.ids = []
        self.h1_count = 0
        self.feed(text)

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        self.h1_count += tag == "h1"
        if "id" in attrs:
            self.ids.append(attrs["id"])
        if tag == "a" and "href" in attrs:
            self.urls.append(attrs["href"])
        if tag in ("img", "script") and "src" in attrs:
            self.urls.append(attrs["src"])
        if tag == "link" and "href" in attrs:
            self.urls.append(attrs["href"])


class WikiSiteTests(unittest.TestCase):
    def test_inline_preserves_code_and_escapes_once(self):
        rendered = wiki.md_inline('`**literal** [x](file.md) <tag>` [A & B](https://example.test/?a=1&b=2)')
        self.assertIn('<code>**literal** [x](file.md) &lt;tag&gt;</code>', rendered)
        self.assertIn('href="https://example.test/?a=1&amp;b=2">A &amp; B</a>', rendered)
        self.assertNotIn("&amp;amp;", rendered)

    def test_unsafe_and_malformed_links_are_inert(self):
        for target in ("javascript:alert", "data:text/html,bad", "java&#x73;cript:alert", "https://[broken"):
            with self.subTest(target=target):
                self.assertIn('href="#"', wiki.md_inline(f"[link]({target})"))
        self.assertEqual(wiki.md_inline('<img src=x onerror=alert>'), '&lt;img src=x onerror=alert&gt;')

    def test_heading_ids_are_unique_and_toc_uses_plain_text(self):
        rendered, toc, _ = wiki.md_to_html("## 配置\n\n### `配置`\n\n## 配置-2\n\n## 配置\n")
        self.assertEqual([slug for slug, _, _ in toc], ["配置", "配置-2", "配置-2-2", "配置-3"])
        self.assertEqual(toc[1][1], "配置")
        self.assertEqual([level for _, _, level in toc], [2, 3, 2, 2])
        self.assertIn('href="#配置">配置</a><ul><li><a href="#配置-2">配置</a>', wiki.build_toc(toc))
        self.assertEqual(len(Links(rendered).ids), len(set(Links(rendered).ids)))

    def test_paragraphs_join_soft_breaks_and_preserve_hard_breaks(self):
        rendered, _, _ = wiki.md_to_html("第一行\n第二行\n\n第三行  \n第四行\n")
        self.assertEqual(rendered.count("<p>"), 2)
        self.assertIn("第一行 第二行", rendered)
        self.assertIn("第三行<br>第四行", rendered)

    def test_link_rewriting_preserves_code_examples(self):
        source = ROOT / ".kstudio/wiki/Home.md"
        pages = [{"id": "home", "path": source}, {"id": "readme", "path": source.parent / "README.md"}]
        raw = "[link](README.md)\n`[example](README.md)`\n``[example](README.md)``\n```md\n[example](README.md)\n```\n~~~md\n[example](README.md)\n~~~\n"
        rewritten = wiki.rewrite_md_links(raw, pages, source, True)
        self.assertTrue(rewritten.startswith("[link](pages/readme.html)"))
        self.assertEqual(rewritten.splitlines()[1:], raw.splitlines()[1:])

    def test_build_keeps_original_ui_and_resolves_links_from_source_paths(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            ks = root / ".kstudio"
            source_dir = ks / "wiki"
            fixtures = {
                "Home.md": "# 首页\n\n唯一导语 & 正文。\n\n[维基说明](README.md) · [任务](Tasks.md#t2026-11-15-demo-完成示例任务) · [项目说明](../../docs/README.md) · [决策](decisions/D0001-test.md#配置)\n\n[实现](../../src/demo.py#L2-L3) · [TypeScript](../../src/demo.ts#L1) · [报告](../../reports/report.html#ok) · [图片](../../images/icon.svg)\n\n## 开始\n",
                "README.md": "# 维基说明\n\n[首页](Home.md#首页)\n",
                "Tasks.md": "# 已完成任务与对应产物\n\n## T2026-11-15-demo — 完成示例任务\n\n日期：2026-11-15。\n\n- [验收报告](../../reports/report.html#ok)\n- [机器记录](../evidence/task.json)\n- [源文件](../../src/demo.py#L2-L3)\n- [生成站点](site/index.html)\n",
                "Decisions.md": "# 决策索引\n\n[决策](decisions/D0001-test.md)\n",
                "decisions/D0001-test.md": "# D0001 — 决策\n\n[项目说明](../../../docs/README.md) · [同名说明](../notes/README.md)\n\n## 配置\n",
                "decisions/D0002-test.md": "# D0002 — 第二项决策\n\n## 原因\n",
                "notes/README.md": "# 同名说明\n\n[首页](../Home.md)\n",
                "content.md": "# Content\n\n## Content\n\n### Content\n\n# Content\n",
                "content-section.md": "# Title\n\n## Content\n",
                "no-title.md": "## No Title\n\n## Content\n\n## Content\n",
                "late-title.md": "前言。\n\n# Content\n\n## Content\n",
            }
            for name, content in fixtures.items():
                path = source_dir / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(content)
            (root / "docs").mkdir()
            (root / "docs/README.md").write_text("# 项目说明\n")
            (ks / "workflow").mkdir()
            (ks / "workflow/GOALS.md").write_text("# 长项目目标标题\n\n## 目标\n")
            (ks / "ENGINEERING.md").write_text("# 长工程说明标题\n\n## 流程\n")
            (ks / "evidence").mkdir()
            (ks / "evidence/task.json").write_text('{"fixture": "completed-task"}\n')
            (root / "src").mkdir()
            (root / "src/demo.py").write_text('# source\nprint("<tag>")\n<script>alert(1)</script>\n')
            (root / "src/demo.ts").write_text('export const value: string = "TypeScript";\n')
            (root / "reports").mkdir()
            (root / "reports/report.html").write_text('<html><body id="ok">既有报告</body></html>')
            (root / "images").mkdir()
            (root / "images/icon.svg").write_text('<svg xmlns="http://www.w3.org/2000/svg"></svg>')
            out = source_dir / "site"
            with patch.multiple(wiki, ROOT=root, KS=ks, WIKI=source_dir, OUT=out, PAGES=out / "pages", ASSETS=out / "assets"), patch("sys.argv", ["wiki-site.py"]), contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(wiki.main(), 0)
            home = (out / "index.html").read_text()
            self.assertEqual(home.count("唯一导语 &amp; 正文。"), 2)  # metadata and the one visible paragraph
            self.assertNotIn('class="article-description"', home)
            self.assertNotIn('class="nav-number"', home)
            self.assertIn('class="docs-toc"', home)
            self.assertNotIn("<dialog", home)
            self.assertIn('class="download-link" href="pages/readme.html">目录</a>', home)
            self.assertEqual((out / "assets/styles.css").read_bytes(), (wiki.VENDOR_ASSETS / "styles.css").read_bytes())
            self.assertEqual((out / "assets/wiki.css").read_bytes(), (wiki.VENDOR_ASSETS / "wiki.css").read_bytes())
            self.assertIn('class="nav-records"><summary>', home)
            self.assertLess(home.index('href="pages/decisions.html"'), home.index(">决策记录 <span"))
            self.assertIn("图解与图谱</p>", home)
            self.assertIn("轨迹分析</p>", home)
            self.assertIn('项目目标</span></a>', home)
            self.assertIn('AI 工程说明</span></a>', home)
            self.assertIn('href="pages/tasks.html" title="已完成任务与对应产物"><span>任务与产物</span></a>', home)
            self.assertLess(home.index('href="pages/readme.html" title='), home.index('href="pages/tasks.html" title='))
            self.assertIn('href="pages/tasks.html#t2026-11-15-demo-完成示例任务"', home)
            self.assertLess(home.index('项目概览</p>'), home.index('图解与图谱</p>'))
            self.assertLess(home.index('图解与图谱</p>'), home.index('轨迹分析</p>'))
            self.assertLess(home.index('轨迹分析</p>'), home.index('工程与目标</p>'))
            self.assertLess(home.index('工程与目标</p>'), home.index('架构决策</p>'))
            self.assertRegex(home, r'href="pages/file-[a-f0-9]+\.html">项目说明</a>')
            self.assertIn('href="artifacts/reports/report.html#ok"', home)
            self.assertIn('href="artifacts/images/icon.svg"', home)
            self.assertEqual((out / 'artifacts/reports/report.html').read_bytes(), (root / 'reports/report.html').read_bytes())
            self.assertEqual((out / 'artifacts/images/icon.svg').read_bytes(), (root / 'images/icon.svg').read_bytes())
            self.assertIn('aria-label="项目文件与产物"', home)
            self.assertIn("location.hash", (out / "pages/home.html").read_text())
            adr = (out / "pages/decisions-D0001-test.html").read_text()
            self.assertIn('class="nav-records" open', adr)
            self.assertIn('class="nav-id">D0001</span> 决策', adr)
            self.assertIn('href="decisions.html">架构决策</a>', adr)
            self.assertIn('aria-current="page" title="D0001 — 决策" aria-label="D0001 — 决策">D0001</span>', adr)
            self.assertNotIn('class="toc-note"', adr)
            self.assertNotIn('class="article-meta"', adr.split('<footer')[0])
            self.assertIn('来源：<a href="../artifacts/.kstudio/wiki/decisions/D0001-test.md">', adr)
            self.assertEqual(adr.count('<code>.kstudio/wiki/decisions/D0001-test.md</code>'), 1)
            engineering = (out / 'pages/kstudio-ENGINEERING.html').read_text()
            self.assertNotIn('<span>下一篇</span>', engineering)
            self.assertIn('class="mobile-navigation page-toc"', adr)
            content = (out / 'pages/content.html').read_text()
            self.assertIn('<h1 id="content-2">Content</h1>', content)
            self.assertIn('<h2 id="content-3">Content</h2>', content)
            self.assertIn('<h3 id="content-4">Content</h3>', content)
            self.assertIn('<h2 id="content-5">Content</h2>', content)
            section = (out / 'pages/content-section.html').read_text()
            self.assertIn('<h2 id="content-2">Content</h2>', section)
            no_title = (out / 'pages/no-title.html').read_text()
            self.assertIn('<h1 id="no-title-2">no title</h1>', no_title)
            self.assertIn('<h2 id="no-title">No Title</h2>', no_title)
            viewers = [p for p in (out / "pages").glob("file-*.html")]
            self.assertEqual(len(viewers), 4)
            typescript = next(p for p in viewers if 'src/demo.ts</h1>' in p.read_text())
            self.assertIn('id="L1"', typescript.read_text())
            self.assertIn('href="pages/' + typescript.name + '#L1"', home)
            implementation = next(p for p in viewers if 'src/demo.py</h1>' in p.read_text())
            viewer = implementation.read_text()
            self.assertIn('id="L2-L3"', viewer)
            self.assertIn('href="#L2"', viewer)
            self.assertIn('&lt;script&gt;alert(1)&lt;/script&gt;', viewer)
            self.assertNotIn('<script>alert(1)', viewer)
            self.assertNotIn('<nav class="page-navigation"', viewer)
            self.assertIn('href="../artifacts/src/demo.py"', viewer)
            self.assertEqual((out / 'artifacts/src/demo.py').read_bytes(), (root / 'src/demo.py').read_bytes())
            self.assertEqual((out / 'artifacts/.kstudio/wiki/Home.md').read_bytes(), (source_dir / 'Home.md').read_bytes())
            task_page = (out / 'pages/tasks.html').read_text()
            self.assertIn('<h1 id="已完成任务与对应产物">已完成任务与对应产物</h1>', task_page)
            self.assertIn('<h2 id="t2026-11-15-demo-完成示例任务">', task_page)
            self.assertIn('href="#t2026-11-15-demo-完成示例任务"', task_page)
            self.assertIn('href="../artifacts/reports/report.html#ok"', task_page)
            self.assertIn('href="../index.html">生成站点</a>', task_page)
            self.assertIn('href="' + implementation.name + '#L2-L3"', task_page)
            self.assertRegex(task_page, r'href="file-[a-f0-9]+\.html">机器记录</a>')
            self.assertEqual((out / 'artifacts/.kstudio/evidence/task.json').read_bytes(), (ks / 'evidence/task.json').read_bytes())
            chapter_nav = viewer.split('<nav class="chapter-nav"')[1].split('</nav>')[0]
            self.assertNotIn(implementation.name, chapter_nav)
            for path in list(out.glob("*.html")) + list((out / 'pages').glob('*.html')):
                parser = Links(path.read_text())
                self.assertEqual(len(parser.ids), len(set(parser.ids)), path)
                if path.name != "home.html":
                    self.assertEqual(parser.h1_count, 1, path)
                for href in parser.urls:
                    url = urlsplit(href)
                    if url.scheme or url.netloc:
                        continue
                    target = (path.parent / unquote(url.path)).resolve() if url.path else path
                    self.assertTrue(target.exists(), f"{path}: {href}")
                    if url.fragment and target.suffix == ".html":
                        self.assertIn(unquote(url.fragment), Links(target.read_text()).ids, f"{path}: {href}")

    def test_factory_generator_matches_local(self):
        self.assertEqual((ROOT / ".kstudio/workflow/wiki-site.py").read_bytes(), (ROOT / "share/kstudio-workflow-tools/wiki-site.py").read_bytes())
        self.assertEqual((ROOT / ".kstudio/workflow/wiki_diagrams.py").read_bytes(), (ROOT / "share/kstudio-workflow-tools/wiki_diagrams.py").read_bytes())
        for name in ("wiki.css", "wiki-graph.js", "wiki-trajectory.js", "fira-code-latin-400-normal.woff2", "fira-code-latin-500-normal.woff2", "FiraCode-OFL.txt"):
            self.assertEqual(
                (ROOT / f".kstudio/workflow/wiki-assets/{name}").read_bytes(),
                (ROOT / f"share/kstudio-workflow-tools/wiki-assets/{name}").read_bytes(),
            )

    def test_build_emits_kense_diagrams_graph_and_trajectory(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            ks = root / ".kstudio"
            source = ks / "wiki"
            source.mkdir(parents=True)
            (source / "Home.md").write_text("# Home\n\n概览\n\n[任务](Tasks.md)\n", encoding="utf-8")
            (source / "Tasks.md").write_text(
                "# 任务与产物\n\n## T2026-demo — 示例\n\n- 记录日期：2026-11-16。\n- 结果：演示轨迹。\n- 产物：[回执](../evidence/T2026-demo/acceptance.json)。\n",
                encoding="utf-8",
            )
            evidence = ks / "evidence" / "T2026-demo"
            evidence.mkdir(parents=True)
            (evidence / "acceptance.json").write_text('{"ok": true}\n', encoding="utf-8")
            (evidence / "timeline.jsonl").write_text(json.dumps({"id":"verify-step", "task_id":"T2026-demo", "kind":"verify", "title":"执行验证", "detail":"真实执行记录示例", "status":"success", "paths":[".kstudio/evidence/T2026-demo/acceptance.json"]}) + "\n")
            (ks / "workflow").mkdir(parents=True)
            (ks / "workflow" / "HEAD").write_text("wave-demo\n", encoding="utf-8")
            (ks / "skills" / "k-wiki").mkdir(parents=True)
            out = source / "site"
            with patch.multiple(wiki, ROOT=root, KS=ks, WIKI=source, OUT=out, PAGES=out / "pages", ASSETS=out / "assets"), patch("sys.argv", ["wiki-site.py"]), contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(wiki.main(), 0)
            for name in ("architecture.svg", "flow.svg", "sequence.svg"):
                svg = (source / "diagrams" / name).read_text(encoding="utf-8")
                self.assertIn("#F8F6F0", svg)
                self.assertIn("#4E60FF", svg)
                self.assertIn("M2 1L8 5L2 9", svg)
            architecture = (out / "pages/architecture.html").read_text(encoding="utf-8")
            self.assertIn("artifacts/.kstudio/wiki/diagrams/architecture.svg", architecture)
            graph_page = (out / "pages/graph.html").read_text(encoding="utf-8")
            self.assertIn('id="wiki-graph"', graph_page)
            self.assertIn("wiki-graph.js", graph_page)
            self.assertIn('"edges"', graph_page)
            graph_header = graph_page.split('<header class="wiki-graph-header">', 1)[1].split('</header>', 1)[0]
            self.assertIn('class="wiki-workbench-back" href="../index.html"', graph_header)
            self.assertEqual(graph_page.count('class="wiki-workbench-back"'), 1)
            self.assertNotIn('class="wiki-workbench-bar"', graph_page)
            traj = (out / "pages/trajectories--t2026-demo.html").read_text(encoding="utf-8")
            self.assertIn('id="wiki-trajectory"', traj)
            self.assertIn("wiki-trajectory.js", traj)
            self.assertIn("acceptance.json", traj)
            task_header = traj.split('data-traj-task-header>', 1)[1].split('</header>', 1)[0]
            self.assertIn('class="wiki-workbench-back" href="../index.html"', task_header)
            self.assertEqual(traj.count('class="wiki-workbench-back"'), 1)
            self.assertTrue((out / "assets/wiki-graph.js").is_file())
            self.assertTrue((out / "assets/wiki-trajectory.js").is_file())

    def test_graph_uses_resolved_links_and_ignores_code_and_ambiguous_wikilinks(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            source = root / ".kstudio/wiki"
            names = ["Home.md", "Target.md", "a/Duplicate.md", "b/Duplicate.md", "other/Relative.md"]
            for name in names:
                path = source / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text("# " + path.stem)
            (source / "Home.md").write_text(
                "[real](Target.md#ok) [[Target|alias]] [[Duplicate]] "
                "[missing](not-there/Relative.md) `[code](Target.md)`\n"
                "```md\n[example](other/Relative.md)\n```\n"
            )
            pages = [{"id": str(i), "path": source / name, "rel": name, "group": "Overview", "title": name} for i, name in enumerate(names)]
            with patch.multiple(wiki, ROOT=root, KS=root / ".kstudio", WIKI=source, OUT=source / "site"):
                graph = wiki.build_graph_payload(pages, "0", "0")
            self.assertEqual(graph["edges"], [{"from": "0", "to": "1"}])

    def test_inventory_and_ledger_are_not_execution_records(self):
        with tempfile.TemporaryDirectory() as tmp, tempfile.TemporaryDirectory() as outside:
            root = Path(tmp).resolve()
            ks = root / ".kstudio"
            evidence = ks / "evidence/T2026-demo"
            evidence.mkdir(parents=True)
            for index in range(100):
                (evidence / f"acceptance-{index}.json").write_text('{"ok": true}')
            secret = Path(outside) / "not-project.json"
            secret.write_text('{"secret": true}')
            (evidence / "external.json").symlink_to(secret)
            task = {"id":"T2026-demo", "title":"示例", "date":"记录日期：2026-11-16。"}
            with patch.multiple(wiki, ROOT=root, KS=ks, WIKI=ks / "wiki", OUT=ks / "wiki/site"):
                self.assertEqual(wiki.collect_task_events(task), [])
                rows = [
                    {"id":"start", "task_id":task["id"], "kind":"task", "stage":"started", "at":"2026-11-16T10:00:00", "detail":"开始"},
                    {"id":"call", "task_id":task["id"], "kind":"tool", "stage":"call", "call_id":"actual-call", "tool_name":"exec", "role":"B", "at":"2026-11-16T10:00:01Z", "status":"running", "detail":"实际请求"},
                    {"id":"result", "task_id":task["id"], "kind":"tool", "stage":"result", "call_id":"actual-call", "tool_name":"exec", "at":"2026-11-16T10:00:02Z", "status":"error", "detail":"实际返回 exit_code=2"},
                    {"id":"other", "task_id":task["id"] + "-other", "kind":"response", "detail":"不属于该任务"},
                    {"id":"summary", "task_id":task["id"], "kind":"k_yolo_slice", "stage":"verified"},
                    {"kind":[]}, ["not an event"],
                ]
                (evidence / "timeline.jsonl").write_text("\n".join(json.dumps(row) for row in rows))
                events = wiki.collect_task_events(task)
            self.assertEqual([event["id"] for event in events], ["start", "call", "result"])
            self.assertIsNone(events[0]["t"])
            self.assertEqual(events[1]["detail"], "实际请求")
            self.assertEqual(events[1]["call_id"], "actual-call")
            self.assertEqual(events[1]["tool_name"], "exec")
            self.assertEqual(events[1]["role"], "B")
            self.assertEqual(events[2]["status"], "error")
            self.assertEqual(events[2]["stage"], "result")
            self.assertTrue(all(event["paths"] == [] and "_path" not in event for event in events))

    def test_wave_execution_requires_exact_explicit_task_binding(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            ks = root / ".kstudio"
            wave = ks / "workflow/waves/demo"
            wave.mkdir(parents=True)
            task = {"id":"T2026-target", "title":"目标"}
            rows = [
                {"id":"exact", "task_id":task["id"], "kind":"tool", "stage":"call", "detail":"request"},
                {"id":"suffix", "task_id":task["id"] + "-other", "kind":"tool"},
                {"id":"substring", "kind":"tool", "note":task["id"], "refs":{"evidence":".kstudio/evidence/" + task["id"]}},
                {"id":"refs-exact", "kind":"response", "refs":{"task_id":task["id"]}, "detail":"response"},
                {"id":"conflict", "task_id":task["id"], "kind":"tool", "refs":{"task_id":"T-other"}},
                {"id":"milestone", "kind":"accepted", "refs":{"task_id":task["id"]}},
                {"id":"inventory", "task_id":task["id"], "kind":"artifact", "time_source":"文件修改时间（非执行时间）"},
            ]
            (wave / "timeline.jsonl").write_text("\n".join(json.dumps(row) for row in rows))
            with patch.multiple(wiki, ROOT=root, KS=ks, OUT=ks / "wiki/site"):
                actual = wiki.collect_task_events(task)
            self.assertEqual([event["id"] for event in actual], ["exact", "refs-exact"])
            self.assertTrue(all(event["status"] == "unknown" for event in actual))

    def test_execution_source_links_preserve_provenance_without_file_activity(self):
        with tempfile.TemporaryDirectory() as tmp, tempfile.TemporaryDirectory() as outside:
            root = Path(tmp).resolve()
            ks = root / ".kstudio"
            source = ks / "evidence/task/execution-source.jsonl"
            source.parent.mkdir(parents=True)
            source.write_text('{"record":"' + 'a' * 30 + '"}\n{"record":"line2"}\n')
            external = Path(outside) / "outside.txt"
            external.write_text("secret")
            link = source.parent / "external.txt"
            link.symlink_to(external)
            origin = {"path":source.relative_to(root).as_posix(), "line":2, "session_id":"session", "turn_id":"turn", "original_line":99}
            event = {"kind":"tool", "source":dict(origin), "paths":[link.relative_to(root).as_posix()]}
            out = ks / "wiki/site"
            with patch.multiple(wiki, ROOT=root, KS=ks, OUT=out, PAGES=out / "pages", MAX_SOURCE_BYTES=50):
                resources = {}
                self.assertEqual(wiki.project_resource(source, resources)["kind"], "artifact")
                wiki.execution_event_resources(event, resources, "task-page", "home")
                self.assertEqual(resources[source]["kind"], "source")
                self.assertEqual(wiki.project_resource(source, {})["kind"], "artifact")
            self.assertEqual(event["source"], origin)
            self.assertRegex(event["source_href"], r"file-[a-f0-9]+\.html#L2$")
            self.assertNotIn("files", event)
            self.assertEqual(event["paths"], [link.relative_to(root).as_posix()])

    def test_script_payload_preserves_text_without_script_injection(self):
        title = 'A & B </script><img src=x onerror=alert(1)>'
        graph = wiki.graph_interactive_html({"nodes":[{"id":"a", "title":title}], "edges":[]})
        payload = graph.split('id="wiki-graph-data">', 1)[1].split('</script>', 1)[0]
        self.assertEqual(json.loads(payload)["nodes"][0]["title"], title)
        self.assertNotIn('<img src=x', graph)

    def test_build_packages_every_trajectory_and_html_dependencies_once(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            ks = root / ".kstudio"
            source = ks / "wiki"
            source.mkdir(parents=True)
            (source / "Home.md").write_text("# Home\n")
            (source / "Tasks.md").write_text("# Tasks\n\n## T2026-first — First\n\n## T2026-last — Last\n")
            for task in ("T2026-first", "T2026-last"):
                evidence = ks / "evidence" / task
                evidence.mkdir(parents=True)
                (evidence / "report.html").write_text('<!doctype html><html><head><link rel="stylesheet" href="report.css"></head><body>report</body></html>')
                (evidence / "report.css").write_text('body { color: black; }')
                (evidence / "timeline.jsonl").write_text(json.dumps({"id":task + "-generated-report", "task_id":task, "kind":"artifact", "detail":"记录的报告生成步骤", "paths":[(evidence / "report.html").relative_to(root).as_posix()]}) + "\n")
            out = source / "site"
            with patch.multiple(wiki, ROOT=root, KS=ks, WIKI=source, OUT=out, PAGES=out / "pages", ASSETS=out / "assets"), patch("sys.argv", ["wiki-site.py"]), contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(wiki.main(), 0)
            for page in (out / "pages").glob("trajectories--*.html"):
                payload = json.loads(page.read_text().split('id="wiki-trajectory-data">', 1)[1].split('</script>', 1)[0])
                self.assertEqual(len(payload["events"]), 1)
                for event in payload["events"]:
                    self.assertIn("#L1", event["source_href"])
                    if event.get("href"):
                        target = page.parent / unquote(event["href"])
                        self.assertTrue(target.is_file(), target)
                        self.assertTrue(target.with_suffix(".css").is_file(), target)

    def test_trajectories_entry_renders_first_task_and_preserves_static_task_routes(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            ks = root / ".kstudio"
            source = ks / "wiki"
            source.mkdir(parents=True)
            (source / "Home.md").write_text("# Home\n")
            (source / "Tasks.md").write_text("# Tasks\n\n## T2026-first — First & selected\n\n## T2026-second — Second task\n")
            for task, marker in (("T2026-first", "FIRST-EXECUTION-CONTENT"), ("T2026-second", "SECOND-EXECUTION-CONTENT")):
                evidence = ks / "evidence" / task
                evidence.mkdir(parents=True)
                (evidence / "note.txt").write_text("此独立产物不是执行步骤")
                (evidence / "timeline.jsonl").write_text(json.dumps({"id":task + "-prompt", "task_id":task, "kind":"prompt", "title":"用户指令", "detail":marker}) + "\n")
            out = source / "site"
            with patch.multiple(wiki, ROOT=root, KS=ks, WIKI=source, OUT=out, PAGES=out / "pages", ASSETS=out / "assets"), patch("sys.argv", ["wiki-site.py"]), contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(wiki.main(), 0)
            entry = (out / "pages/trajectories.html").read_text()
            self.assertIn('<body class="wiki-workbench">', entry)
            self.assertIn('id="wiki-trajectory"', entry)
            self.assertIn('data-selected-value="T2026-first"', entry)
            self.assertIn('轨迹分析 — First &amp; selected', entry)
            payload = json.loads(entry.split('id="wiki-trajectory-data">', 1)[1].split('</script>', 1)[0])
            self.assertEqual(payload["task"], {"id":"T2026-first", "title":"First & selected"})
            self.assertEqual([task["id"] for task in payload["task_options"]], ["T2026-first", "T2026-second"])
            self.assertEqual(payload["task_options"][1]["href"], "trajectories--t2026-second.html")
            self.assertIn("FIRST-EXECUTION-CONTENT", entry)
            self.assertNotIn("SECOND-EXECUTION-CONTENT", entry)
            direct = (out / "pages/trajectories--t2026-second.html").read_text()
            selected = json.loads(direct.split('id="wiki-trajectory-data">', 1)[1].split('</script>', 1)[0])
            self.assertEqual(selected["task"]["id"], "T2026-second")
            self.assertIn('data-selected-value="T2026-second"', direct)
            self.assertIn('id="analysis-task"', direct)
            self.assertIn('轨迹分析 — Second task', direct)
            self.assertEqual((source / "Trajectories.md").read_text().splitlines()[0], "# 任务轨迹")
            self.assertIn("trajectories/T2026-second.md", (source / "Trajectories.md").read_text())

    def test_trajectories_entry_without_tasks_is_still_an_analysis_workbench(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            ks = root / ".kstudio"
            source = ks / "wiki"
            source.mkdir(parents=True)
            (source / "Home.md").write_text("# Home\n")
            (source / "Tasks.md").write_text("# Tasks\n")
            out = source / "site"
            with patch.multiple(wiki, ROOT=root, KS=ks, WIKI=source, OUT=out, PAGES=out / "pages", ASSETS=out / "assets"), patch("sys.argv", ["wiki-site.py"]), contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(wiki.main(), 0)
            entry = (out / "pages/trajectories.html").read_text()
            self.assertIn('<body class="wiki-workbench">', entry)
            payload = json.loads(entry.split('id="wiki-trajectory-data">', 1)[1].split('</script>', 1)[0])
            self.assertEqual(payload["task_options"], [])
            self.assertEqual(payload["events"], [])
            self.assertTrue(payload["project_scope"])
            self.assertIn('aria-label="返回文档"', entry)
            header = entry.split('data-traj-task-header>', 1)[1].split('</header>', 1)[0]
            self.assertIn('class="wiki-workbench-back" href="../index.html"', header)
            self.assertIn('data-task-select hidden', header)
            self.assertEqual(entry.count('class="wiki-workbench-back"'), 1)

    def test_missing_task_ledger_does_not_invent_a_page_or_records(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            ks = root / '.kstudio'
            source = ks / 'wiki'
            source.mkdir(parents=True)
            (source / 'Home.md').write_text('# 只有首页\n')
            out = source / 'site'
            with patch.multiple(wiki, ROOT=root, KS=ks, WIKI=source, OUT=out, PAGES=out / 'pages', ASSETS=out / 'assets'), patch('sys.argv', ['wiki-site.py']), contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(wiki.main(), 0)
            self.assertFalse((source / 'Tasks.md').exists())
            self.assertFalse((out / 'pages/tasks.html').exists())
            self.assertNotIn('任务与产物', (out / 'index.html').read_text())

    def test_runtime_styles_take_precedence_and_keep_wiki_supplement(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            runtime = root / 'runtime/docs/assets'
            runtime.mkdir(parents=True)
            (runtime / 'styles.css').write_text('/* existing runtime KRun stylesheet */')
            assets = root / 'generated-assets'
            with patch.multiple(wiki, ROOT=root, ASSETS=assets):
                wiki.copy_assets()
            self.assertEqual((assets / 'styles.css').read_bytes(), (runtime / 'styles.css').read_bytes())
            self.assertEqual((assets / 'wiki.css').read_bytes(), (wiki.VENDOR_ASSETS / 'wiki.css').read_bytes())

    def test_resource_registry_respects_paths_boundaries_and_missing_files(self):
        with tempfile.TemporaryDirectory() as tmp:
            parent = Path(tmp).resolve()
            root = parent / 'repo'
            source = root / '.kstudio/wiki/Home.md'
            source.parent.mkdir(parents=True)
            source.write_text('# Home\n')
            for name in ('a/item.py', 'b/item.py'):
                path = root / name
                path.parent.mkdir()
                path.write_text('first\nsecond\nthird\n')
            outside = parent / 'outside.py'
            outside.write_text('outside project\n')
            (root / 'linked.py').symlink_to(outside)
            resources, references = {}, []
            out = source.parent / 'site'
            raw = '[A](../../a/item.py#L2-L3) [B](../../b/item.py#L3) [外部](../../../outside.py) [链接](../../linked.py) [缺失](../../missing.py)\n`[code](../../a/item.py)`\n```md\n[code](../../a/item.py)\n```\n'
            with patch.multiple(wiki, ROOT=root, OUT=out, PAGES=out / 'pages'):
                result = wiki.rewrite_md_links(raw, [{'id': 'home', 'path': source}], source, True, resources, references)
                nested = wiki.rewrite_md_links('[A](../../a/item.py#L2-L3)', [{'id': 'home', 'path': source}], source, False, resources)
            self.assertIn('pages/file-', result)
            self.assertTrue(nested.startswith('[A](file-'))
            self.assertIn('#L2-L3)', result)
            self.assertEqual(result.splitlines()[1:], raw.splitlines()[1:])
            self.assertEqual(len(resources), 3)
            sources = [r for r in resources.values() if r['kind'] == 'source']
            self.assertEqual(len({r['id'] for r in sources}), 2)
            self.assertNotIn(outside, resources)
            self.assertIn('不可用：文件不存在', wiki.resource_references(references))
            self.assertIn('缺失（不可用：`missing.py`）', result)
            self.assertNotIn('[缺失](', result)
            self.assertNotIn('href="../../missing.py"', wiki.md_inline(result))

    def test_binary_large_html_and_unmatched_lines_keep_original_urls(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            source = root / 'Home.md'
            source.write_text('# Home\n')
            (root / 'source.py').write_text('one\ntwo\n')
            (root / 'invalid.bin').write_bytes(b'\xff\xfe')
            (root / 'nul.bin').write_bytes(b'ASCII\0binary')
            (root / 'stream.ts').write_bytes(b'G\xff\0transport stream')
            (root / 'large.txt').write_text('large text' * 10)
            (root / 'report.html').write_text('<script>doNotExecute()</script>')
            resources, references = {}, []
            with patch.multiple(wiki, ROOT=root, OUT=root / 'site', PAGES=root / 'site/pages', MAX_SOURCE_BYTES=50):
                result = wiki.rewrite_md_links('[badline](source.py#L99-L100) [binary](invalid.bin) [nul](nul.bin) [transport](stream.ts) [large](large.txt) [report](report.html)', [{'id': 'home', 'path': source}], source, True, resources, references)
            self.assertIn('[badline](artifacts/source.py#L99-L100)', result)
            self.assertIn('[report](artifacts/report.html)', result)
            self.assertEqual(resources[root / 'report.html']['kind'], 'artifact')
            self.assertEqual(resources[root / 'invalid.bin']['kind'], 'artifact')
            self.assertEqual(resources[root / 'nul.bin']['kind'], 'artifact')
            self.assertEqual(resources[root / 'stream.ts']['kind'], 'artifact')
            self.assertEqual(resources[root / 'large.txt']['kind'], 'artifact')
            self.assertIn('文件较大', wiki.resource_references(references))
            self.assertIn('未匹配行号锚点', wiki.resource_references(references))

    def test_artifact_packaging_keeps_bytes_and_only_required_dependencies(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            originals = {
                'reports/run/index.html': b'<link rel="stylesheet" href="assets/style.css"><link rel="next" href="../../unrelated.html"><link rel="alternate" href="../../alternate.html"><link rel="canonical" href="../../unrelated.html"><script src="assets/app.js"></script><img src="assets/image.png"><img src="assets/alias.png"><style>.x{background:url(assets/inline.png)}</style><a href="../../unrelated.txt">ordinary navigation</a><img src="assets/outside.png"><img src="../../.kstudio/wiki/site/self.png">',
                'reports/run/assets/style.css': b'@import "nested.css"; body{background:url(image.png)}',
                'reports/run/assets/nested.css': b'@import url(style.css); .x{background:url(../../shared/pattern.svg)}',
                'reports/run/assets/app.js': b'window.actualReport = true;',
                'reports/run/assets/image.png': b'\x89PNG\r\n\0exact image bytes',
                'reports/run/assets/inline.png': b'\x89PNG inline',
                'reports/shared/pattern.svg': b'<svg xmlns="http://www.w3.org/2000/svg"></svg>',
                'unrelated.txt': b'do not follow ordinary hyperlinks',
                'unrelated.html': b'<img src="unrelated.txt">do not follow next/canonical',
                'alternate.html': b'<img src="unrelated.txt">do not follow alternate',
                '.kstudio/wiki/site/self.png': b'never recursively package generated output',
            }
            for name, data in originals.items():
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(data)
            outside = root.parent / (root.name + '-outside.png')
            outside.write_bytes(b'outside root')
            try:
                (root / 'reports/run/assets/outside.png').symlink_to(outside)
                (root / 'reports/run/assets/alias.png').symlink_to(root / 'reports/run/assets/image.png')
                out = root / '.kstudio/wiki/site'
                with patch.multiple(wiki, ROOT=root, OUT=out):
                    count = wiki.copy_artifacts([root / 'reports/run/index.html', out / 'self.png'])
                self.assertEqual(count, 8)
                for name, data in originals.items():
                    self.assertEqual((root / name).read_bytes(), data)
                    packaged = out / 'artifacts' / name
                    if name.startswith('reports/'):
                        self.assertEqual(packaged.read_bytes(), data)
                    else:
                        self.assertFalse(packaged.exists())
                self.assertEqual((out / 'artifacts/reports/run/assets/alias.png').read_bytes(), originals['reports/run/assets/image.png'])
                self.assertFalse((out / 'artifacts/reports/run/assets/outside.png').exists())
            finally:
                outside.unlink()

    def test_generated_output_is_not_a_resource_or_package_input(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            out = root / '.kstudio/wiki/site'
            out.mkdir(parents=True)
            (out / 'generated.html').write_text('<img src="generated.html">')
            with patch.multiple(wiki, ROOT=root, OUT=out):
                self.assertIsNone(wiki.project_resource(out / 'generated.html', {}))
                self.assertEqual(wiki.copy_artifacts([out / 'generated.html']), 0)
                self.assertFalse((out / 'artifacts').exists())

    def test_artifact_symlink_keeps_logical_urls_and_stops_real_path_cycles(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            (root / 'templates').mkdir()
            (root / 'reports').mkdir()
            (root / 'templates/report.html').write_text('<img src="asset.png"><link rel="stylesheet" href="style.css">')
            (root / 'templates/asset.png').write_bytes(b'physical parent is not the report URL')
            (root / 'reports/alias.html').symlink_to(root / 'templates/report.html')
            (root / 'reports/asset.png').write_bytes(b'logical report URL image')
            (root / 'reports/style.css').write_text('@import "loop/style.css";')
            (root / 'reports/loop').symlink_to(root / 'reports', target_is_directory=True)
            source = root / '.kstudio/wiki/Home.md'
            source.parent.mkdir(parents=True)
            source.write_text('# Home\n')
            out = source.parent / 'site'
            with patch.multiple(wiki, ROOT=root, OUT=out, PAGES=out / 'pages'):
                result = wiki.rewrite_md_links('[报告](../../reports/alias.html)', [{'id': 'home', 'path': source}], source, True, {}, [])
                self.assertEqual(wiki.copy_artifacts([root / 'reports/alias.html']), 4)
            self.assertIn('(artifacts/reports/alias.html)', result)
            self.assertEqual((out / 'artifacts/reports/alias.html').read_bytes(), (root / 'templates/report.html').read_bytes())
            self.assertEqual((out / 'artifacts/reports/asset.png').read_bytes(), b'logical report URL image')
            self.assertFalse((out / 'artifacts/templates').exists())
            self.assertTrue((out / 'artifacts/reports/loop/style.css').is_file())
            self.assertFalse((out / 'artifacts/reports/loop/loop/style.css').exists())


if __name__ == "__main__":
    unittest.main()
