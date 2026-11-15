#!/usr/bin/env python3
"""Initialize real temporary projects; keep their sources and custom metadata intact."""
import contextlib
import importlib.util
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "share/kstudio-workflow-tools/init-kstudio.py"
spec = importlib.util.spec_from_file_location("k_init", SOURCE)
init = importlib.util.module_from_spec(spec)
spec.loader.exec_module(init)


class InitTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.base = Path(self.tmp.name).resolve()
        self.project = self.base / "new-project"
        self.factory = ROOT / "share"

    def invoke(self, *args, root=None, factory=None):
        argv = ["init-kstudio.py", "--root", str(root or self.project), "--factory", str(factory or self.factory), *args]
        out = io.StringIO()
        with patch("sys.argv", argv), contextlib.redirect_stdout(out):
            code = init.main()
        return code, json.loads(out.getvalue())

    def write(self, name, value):
        path = self.project / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(value)
        return path

    def copy_factory(self):
        target = self.base / "factory"
        for name in ("kstudio-project-skeleton", "kstudio-skills", "kstudio-workflow-tools", "kstudio-agent-rules", "workflow-templates"):
            shutil.copytree(self.factory / name, target / name, symlinks=True, ignore=shutil.ignore_patterns("__pycache__", "*.pyc"))
        return target

    def tree(self):
        return {str(path.relative_to(self.project)): path.read_bytes() for path in self.project.rglob("*") if path.is_file() and not path.is_symlink()}

    def run_tool(self, name, *args):
        return subprocess.run([sys.executable, "-B", str(self.project / ".kstudio/workflow" / name), *args], cwd=self.project, capture_output=True, text=True, timeout=30)

    def test_preview_does_not_create_even_the_target_directory(self):
        code, report = self.invoke()
        self.assertEqual(code, 0)
        self.assertEqual(report["status"], "planned")
        self.assertTrue(report["create"])
        self.assertFalse(self.project.exists())

    def test_empty_non_git_project_is_structurally_valid_without_fake_bindings_or_history(self):
        code, report = self.invoke("--apply")
        self.assertEqual((code, report["status"]), (0, "created_pending_verification"))
        self.assertFalse((self.project / ".git").exists())
        for name, args in [("sync-k-skills.py", ["--check"]), ("verify-ai-eng.py", ["--level", "L3"]), ("load-config.py", [])]:
            result = self.run_tool(name, *args)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        cfg = json.loads(self.run_tool("load-config.py").stdout)
        self.assertEqual(cfg["fleet"], {})
        self.assertEqual(cfg["agents"], {})
        self.assertEqual(cfg["models"], {})
        self.assertEqual(cfg["prefs"], {})
        lineage = json.loads((self.project / ".kstudio/workflow/waves/bootstrap/lineage.json").read_text())
        self.assertEqual([r["role_id"] for r in lineage["roles"]], list(init.SEATS))
        self.assertTrue(all(r["stage"] == "planned" and not any(r["binding"].values()) and r["code"]["branch"] is None and r["evidence"]["ready"] is None for r in lineage["roles"]))
        self.assertNotIn("## T", (self.project / ".kstudio/wiki/Tasks.md").read_text())
        self.assertIn("尚未澄清", (self.project / ".kstudio/workflow/GOALS.md").read_text())
        review = self.run_tool("review.py", "--run")
        self.assertNotEqual(review.returncode, 0)
        self.assertNotIn("checks_passed:", review.stdout)

    def test_existing_project_facts_are_read_but_candidate_commands_are_not_run(self):
        self.write("README.md", "# Existing project\nUser product requirements\n")
        self.write("package.json", json.dumps({"scripts": {"test": "touch must-not-run", "lint": "echo lint"}}))
        self.write(".github/workflows/test.yml", "name: existing\n")
        self.write("src/source.ts", "export const value = 1;\n")
        self.write("AGENTS.md", "User agent instructions\n")
        before = self.tree()
        code, report = self.invoke("--apply")
        self.assertEqual(code, 0)
        self.assertEqual(report["facts"]["readme"]["path"], "README.md")
        self.assertEqual([r["script"] for r in report["facts"]["candidate_checks"]], ["lint", "test"])
        self.assertEqual(report["facts"]["product_goal"], "unknown")
        self.assertFalse((self.project / "must-not-run").exists())
        for name, data in before.items():
            self.assertEqual((self.project / name).read_bytes(), data)

    def test_repeat_is_idempotent_and_never_overwrites_custom_source_or_evidence(self):
        self.assertEqual(self.invoke("--apply")[0], 0)
        self.write(".kstudio/workflow/GOALS.md", "# User-defined goal\n")
        self.write(".kstudio/evidence/old/proof.json", '{"verified": "historical"}\n')
        self.write(".kstudio/workflow/waves/bootstrap/roles/B.md", "custom role prompt\n")
        self.write("AGENTS.md", "Custom instructions\n")
        before = self.tree()
        code, report = self.invoke("--apply")
        self.assertEqual(code, 0)
        self.assertEqual(report["created"], [])
        self.assertEqual(self.tree(), before)

    def test_partial_install_only_fills_its_missing_files(self):
        self.assertEqual(self.invoke("--apply")[0], 0)
        missing = [".kstudio/workflow/review.py", ".cursor/skills/k-status/SKILL.md"]
        for name in missing:
            (self.project / name).unlink()
        self.write(".kstudio/workflow/GOALS.md", "user product goal\n")
        before = self.tree()
        code, report = self.invoke("--apply")
        self.assertEqual(code, 0)
        self.assertEqual(set(report["created"]), set(missing))
        for name, data in before.items():
            self.assertEqual((self.project / name).read_bytes(), data)

    def test_active_wave_is_retained_without_a_new_bootstrap_wave(self):
        self.write(".kstudio/workflow/HEAD", "active-wave\n")
        self.write(".kstudio/workflow/waves/active-wave/lineage.json", '{"active": true}\n')
        self.write(".kstudio/workflow/waves/active-wave/roles/B.md", "live role\n")
        before = self.tree()
        code, report = self.invoke("--apply")
        self.assertEqual(code, 0)
        self.assertFalse((self.project / ".kstudio/workflow/waves/bootstrap").exists())
        for name, data in before.items():
            self.assertEqual((self.project / name).read_bytes(), data)
        manifest = json.loads((self.project / ".kstudio/MANIFEST.json").read_text())
        self.assertEqual(manifest["ai_engineering"]["head_wave"], "active-wave")

    def test_waves_without_head_need_a_project_decision_and_create_nothing(self):
        self.write(".kstudio/workflow/waves/live/STATUS.md", "in progress\n")
        before = self.tree()
        code, report = self.invoke("--apply")
        self.assertNotEqual(code, 0)
        self.assertIn("no HEAD", report["error"])
        self.assertEqual(self.tree(), before)

    def test_custom_authority_is_retained_and_used_for_missing_mirror(self):
        custom = "---\nname: k-status\ndescription: Custom status.\n---\n# User status\n"
        self.write(".kstudio/skills/k-status/SKILL.md", custom)
        code, report = self.invoke("--apply")
        self.assertEqual((code, report["status"]), (1, "partial"))
        self.assertIn(".kstudio/skills/k-status/SKILL.md", report["conflicts"])
        self.assertEqual((self.project / ".kstudio/skills/k-status/SKILL.md").read_text(), custom)
        self.assertEqual((self.project / ".cursor/skills/k-status/SKILL.md").read_text(), custom)

    def test_additional_project_skill_and_resources_get_missing_native_mirrors(self):
        custom = "---\nname: k-personal\ndescription: Project-specific workflow.\n---\n# User workflow\n"
        self.write(".kstudio/skills/k-personal/SKILL.md", custom)
        self.write(".kstudio/skills/k-personal/references/context.md", "User project context\n")
        code, report = self.invoke("--apply")
        self.assertEqual(code, 0)
        self.assertEqual((self.project / ".cursor/skills/k-personal/SKILL.md").read_text(), custom)
        self.assertEqual((self.project / ".cursor/skills/k-personal/references/context.md").read_text(), "User project context\n")
        self.assertTrue((self.project / ".cursor/commands/k-personal.md").is_file())
        for tool, args in [("sync-k-skills.py", ["--check"]), ("verify-ai-eng.py", ["--level", "L3"])]:
            result = self.run_tool(tool, *args)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_existing_native_customization_is_not_overwritten(self):
        custom = self.write(".cursor/commands/k-init.md", "unpublished user work\n")
        code, report = self.invoke("--apply")
        self.assertEqual((code, report["status"]), (1, "partial"))
        self.assertEqual(custom.read_text(), "unpublished user work\n")
        self.assertIn(".cursor/commands/k-init.md", report["conflicts"])

    def test_invalid_existing_config_or_schema_is_honest_and_preserved(self):
        for content in ('schema = "wrong.schema"\n', 'schema = "kstudio.project-config.v1"\nfleet {'):
            with self.subTest(content=content):
                self.write(".kstudio/config.kcl", content)
                before = self.tree()
                code, report = self.invoke("--apply")
                self.assertNotEqual(code, 0)
                self.assertEqual(report["status"], "blocked")
                self.assertEqual(self.tree(), before)

    def test_missing_or_incomplete_factory_leaves_target_absent(self):
        self.assertNotEqual(self.invoke("--apply", factory=self.base / "missing")[0], 0)
        self.assertFalse(self.project.exists())
        factory = self.copy_factory()
        (factory / "kstudio-workflow-tools/review.py").unlink()
        code, report = self.invoke("--apply", factory=factory)
        self.assertNotEqual(code, 0)
        self.assertIn("factory file is missing", report["error"])
        self.assertFalse(self.project.exists())

    def test_factory_with_real_project_completion_history_is_rejected(self):
        factory = self.copy_factory()
        ledger = factory / "kstudio-project-skeleton/wiki/Tasks.md"
        ledger.write_text(ledger.read_text() + "\n## T20261115-secret — other project completion\n")
        code, report = self.invoke("--apply", factory=factory)
        self.assertNotEqual(code, 0)
        self.assertIn("history", report["error"])
        self.assertFalse(self.project.exists())

    def test_factory_with_preselected_fleet_is_rejected(self):
        factory = self.copy_factory()
        (factory / "kstudio-project-skeleton/config.kcl").write_text('schema = "kstudio.project-config.v1"\nfleet { machine "real-private-host" { class = "production" } }\n')
        code, report = self.invoke("--apply", factory=factory)
        self.assertNotEqual(code, 0)
        self.assertIn("unconfigured", report["error"])
        self.assertFalse(self.project.exists())

    def test_malformed_factory_lineage_returns_blocked_json_without_writes(self):
        factory = self.copy_factory()
        path = factory / "kstudio-project-skeleton/workflow/waves/bootstrap/lineage.json"
        for value in ([], {"roles": {}}, {"roles": [None]}, {"roles": [{"binding": [], "code": {}, "evidence": {}}]}):
            with self.subTest(value=value):
                path.write_text(json.dumps(value))
                code, report = self.invoke("--apply", factory=factory)
                self.assertEqual(code, 2)
                self.assertEqual(report["status"], "blocked")
                self.assertIn("factory lineage", report["error"])
                self.assertFalse(self.project.exists())

    def test_target_and_factory_symlink_escape_are_rejected(self):
        outside = self.base / "outside"
        outside.mkdir()
        sentinel = outside / "sentinel"
        sentinel.write_text("untouched")
        self.project.mkdir()
        try:
            (self.project / ".kstudio").symlink_to(outside, target_is_directory=True)
        except OSError:
            self.skipTest("symlinks unavailable")
        self.assertNotEqual(self.invoke("--apply")[0], 0)
        self.assertEqual(list(outside.iterdir()), [sentinel])
        factory = self.copy_factory()
        source = factory / "kstudio-workflow-tools/review.py"
        source.unlink()
        source.symlink_to(sentinel)
        fresh = self.base / "fresh"
        self.assertNotEqual(self.invoke("--apply", root=fresh, factory=factory)[0], 0)
        self.assertFalse(fresh.exists())

    def test_parent_file_collision_is_detected_before_any_writes(self):
        self.write(".cursor", "not a directory")
        before = self.tree()
        self.assertNotEqual(self.invoke("--apply")[0], 0)
        self.assertEqual(self.tree(), before)

    def test_atomic_publication_cannot_overwrite_a_racing_file(self):
        self.project.mkdir()
        target = self.write("keep.txt", "user data")
        with self.assertRaises(FileExistsError):
            init.create_file(self.project, "keep.txt", b"replacement")
        self.assertEqual(target.read_text(), "user data")
        self.assertFalse(list(self.project.glob(".kstudio-init-*")))
        with patch.object(init.os, "link", side_effect=OSError("disk error")):
            with self.assertRaises(OSError):
                init.create_file(self.project, "new.txt", b"data")
        self.assertFalse((self.project / "new.txt").exists())
        self.assertFalse(list(self.project.glob(".kstudio-init-*")))

    def test_installed_tool_requires_explicit_portable_factory_for_another_project(self):
        self.assertEqual(self.invoke("--apply")[0], 0)
        target = self.base / "another-project"
        tool = self.project / ".kstudio/workflow/init-kstudio.py"
        result = subprocess.run([sys.executable, "-B", str(tool), "--root", str(target), "--apply"], capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("--factory", result.stdout)
        self.assertFalse(target.exists())
        result = subprocess.run([sys.executable, "-B", str(tool), "--root", str(target), "--factory", str(self.factory), "--apply"], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertTrue((target / ".kstudio/skills/k-init/SKILL.md").is_file())

    def test_local_factory_and_downstream_tool_mirrors_match(self):
        self.assertEqual(SOURCE.read_bytes(), (ROOT / ".kstudio/workflow/init-kstudio.py").read_bytes())


if __name__ == "__main__":
    unittest.main()
