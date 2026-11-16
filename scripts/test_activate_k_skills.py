#!/usr/bin/env python3
"""Native skill installation preserves user files and stays within its declared roots."""
from __future__ import annotations

import importlib.util
import shutil
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location("activation", Path(__file__).resolve().parents[1] / "share/kstudio-workflow-tools/activate-k-skills.py")
activation = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(activation)


class ActivationTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="kstudio-activation-")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        self.home = self.root / "home"
        self.home.mkdir()
        self.factory = self.root / "share"
        for name in sorted(activation.CORE_SKILLS):
            skill = self.factory / "kstudio-skills" / name
            skill.mkdir(parents=True)
            (skill / "SKILL.md").write_text(f"---\nname: {name}\ndescription: Fixture skill\n---\nFixture.\n")

    def run_activation(self, mode="apply", agents=None, env=None):
        return activation.activate(self.factory, self.home, agents or list(activation.AGENTS), env or {}, mode)

    def test_dry_run_and_check_write_nothing(self):
        self.assertEqual(self.run_activation("dry_run")["status"], "dry_run")
        self.assertEqual(self.run_activation("check")["status"], "needs_attention")
        self.assertEqual(list(self.home.iterdir()), [])

    def test_native_links_are_idempotent_and_do_not_touch_settings(self):
        settings = self.home / ".claude/settings.json"
        settings.parent.mkdir()
        settings.write_text('{"custom": true}')
        first = self.run_activation()
        self.assertEqual(first["status"], "ready")
        self.assertEqual(len(first["entries"]), 48)
        for entry in first["entries"]:
            self.assertTrue(Path(entry["path"]).is_symlink())
            self.assertEqual(Path(entry["path"]).resolve(), Path(entry["source"]))
        self.assertTrue(all(row["status"] == "present" for row in self.run_activation()["entries"]))
        self.assertEqual(self.run_activation("check")["status"], "ready")
        self.assertEqual(settings.read_text(), '{"custom": true}')

    def test_custom_skill_and_broken_link_are_preserved(self):
        base = self.home / ".cursor/skills"
        custom = base / "k-review"
        custom.mkdir(parents=True)
        (custom / "SKILL.md").write_text("user-authored")
        (base / "k-init").symlink_to(self.root / "missing")
        report = self.run_activation(agents=["cursor"])
        conflicts = {row["skill"] for row in report["entries"] if row["status"] == "conflict"}
        self.assertEqual(conflicts, {"k-init", "k-review"})
        self.assertEqual((custom / "SKILL.md").read_text(), "user-authored")
        self.assertEqual((base / "k-init").readlink(), self.root / "missing")

    def test_native_parent_symlink_never_writes_outside(self):
        outside = self.root / "outside"
        outside.mkdir()
        (self.home / ".cursor").symlink_to(outside)
        report = self.run_activation(agents=["cursor"])
        self.assertEqual(report["entries"][0]["status"], "blocked")
        self.assertEqual(list(outside.iterdir()), [])

    def test_check_detects_a_redirected_skill_without_replacing_it(self):
        self.run_activation(agents=["codex"])
        target = self.home / ".agents/skills/k-init"
        target.unlink()
        custom = self.root / "custom"
        custom.mkdir()
        target.symlink_to(custom)
        self.assertEqual(self.run_activation("check", agents=["codex"])["status"], "needs_attention")
        self.assertEqual(target.resolve(), custom)

    def test_factory_symlink_escape_is_rejected_before_writes(self):
        outside = self.root / "outside"
        outside.mkdir()
        (self.factory / "kstudio-skills/k-escape").symlink_to(outside)
        with self.assertRaises(ValueError):
            self.run_activation()
        self.assertEqual(list(self.home.iterdir()), [])

    def test_empty_or_misnamed_factory_never_reports_ready(self):
        (self.factory / "kstudio-skills/k-init/SKILL.md").write_text("---\nname: wrong\n---\n")
        with self.assertRaises(ValueError):
            self.run_activation()
        self.assertEqual(list(self.home.iterdir()), [])

    def test_partial_factory_cannot_install_an_incomplete_core_set(self):
        shutil.rmtree(self.factory / "kstudio-skills/k-init")
        with self.assertRaisesRegex(ValueError, "missing core skills: k-init"):
            self.run_activation()
        self.assertEqual(list(self.home.iterdir()), [])

    def test_previous_nine_skill_factory_requires_loop_before_any_install(self):
        shutil.rmtree(self.factory / "kstudio-skills/k-loop")
        with self.assertRaisesRegex(ValueError, "missing core skills: k-loop"):
            self.run_activation()
        self.assertEqual(list(self.home.iterdir()), [])

    def test_effective_config_roots_and_relative_override_rejection(self):
        custom = self.root / "custom-config"
        cases = [("codex", {"CODEX_HOME": str(custom)}, custom / "skills"), ("claude", {"CLAUDE_CONFIG_DIR": str(custom)}, custom / "skills"), ("opencode", {"XDG_CONFIG_HOME": str(custom)}, custom / "opencode/skills"), ("opencode", {"OPENCODE_CONFIG_DIR": str(custom)}, custom / "skills")]
        for agent, env, expected in cases:
            with self.subTest(agent=agent, env=env):
                self.assertEqual(activation.skill_root(agent, self.home, env), expected)
        report = self.run_activation(agents=["opencode"], env={"XDG_CONFIG_HOME": "relative"})
        self.assertEqual(report["entries"][0]["status"], "blocked")
        self.assertEqual(list(self.home.iterdir()), [])

    def test_explicit_opencode_root_does_not_read_the_overridden_xdg_path(self):
        custom = self.root / "opencode-config"
        report = self.run_activation(agents=["opencode"], env={"OPENCODE_CONFIG_DIR": str(custom), "XDG_CONFIG_HOME": "relative"})
        self.assertEqual(report["status"], "ready")
        self.assertEqual(len(report["entries"]), 12)
        self.assertTrue((custom / "skills/k-init").is_symlink())
        self.assertEqual(list(self.home.iterdir()), [])

    def test_unknown_cursor_override_is_not_silently_ignored(self):
        report = self.run_activation(agents=["cursor"], env={"CURSOR_CONFIG_DIR": str(self.root / "unknown")})
        self.assertEqual(report["entries"][0]["status"], "blocked")
        self.assertEqual(list(self.home.iterdir()), [])

    def test_embedded_claude_is_discovered_without_path_install(self):
        binary = self.home / "Library/Application Support/Claude/claude-code/2.1.308/hash/claude.app/Contents/MacOS/claude"
        binary.parent.mkdir(parents=True)
        binary.write_text("fixture")
        binary.chmod(0o700)
        with patch.object(activation.shutil, "which", return_value=None):
            found = activation.installed_agents(self.home)
        self.assertEqual(found["claude"], str(binary))


if __name__ == "__main__":
    unittest.main()
