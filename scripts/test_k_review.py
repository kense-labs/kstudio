#!/usr/bin/env python3
"""Exercise review receipts with real subprocesses and isolated Git repositories."""
import contextlib
import importlib.util
import io
import json
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("review", ROOT / ".kstudio/workflow/review.py")
review = importlib.util.module_from_spec(spec)
spec.loader.exec_module(review)
clean_spec = importlib.util.spec_from_file_location("clean", ROOT / ".kstudio/workflow/clean-kstudio.py")
clean = importlib.util.module_from_spec(clean_spec)
clean_spec.loader.exec_module(clean)


class ReviewTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name) / "repo"
        self.root.mkdir()
        self.git("init", "-q")
        self.git("config", "user.email", "test@example.test")
        self.git("config", "user.name", "Review test")
        (self.root / "source.txt").write_text("initial\n")
        self.git("add", ".")
        self.git("commit", "-qm", "fixture")
        self.out = self.root / ".kstudio/evidence/test-review"
        self.config([{"id": "check", "argv": [sys.executable, "-c", "print('verified')"]}])

    def git(self, *args):
        return subprocess.check_output(["git", "-C", str(self.root), *args], stderr=subprocess.STDOUT)

    def config(self, checks):
        p = self.root / review.CONFIG
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(json.dumps({"schema": "kstudio.review-checks.v1", "checks": checks}))

    def invoke(self, *args):
        with patch("sys.argv", ["review.py", "--root", str(self.root), *args]), contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            return review.main()

    def run_check(self, command=None, **fields):
        if command is not None or fields:
            self.config([dict(id="check", argv=command or [sys.executable, "-c", "print('verified')"], **fields)])
        code = self.invoke("--run", "--out", str(self.out))
        return code, json.loads((self.out / "receipt.json").read_text())

    def test_success_saves_logs_but_keeps_review_pending(self):
        code, receipt = self.run_check()
        self.assertEqual(code, 0)
        self.assertEqual(receipt["status"], "checks_passed")
        self.assertEqual(receipt["review_status"], "pending")
        self.assertEqual(receipt["checks"][0]["exit_code"], 0)
        self.assertEqual((self.out / "logs/check.log").read_text(), "verified\n")
        self.assertEqual(self.invoke("--verify", str(self.out / "receipt.json")), 0)

    def test_default_never_executes_and_cannot_verify_as_pass(self):
        marker = self.root / "must-not-exist"
        self.config([{"id": "check", "argv": [sys.executable, "-c", f"open({str(marker)!r},'w').close()"]}])
        self.assertEqual(self.invoke("--out", str(self.out)), 77)
        self.assertFalse(marker.exists())
        self.assertEqual(self.invoke("--verify", str(self.out / "receipt.json")), 77)

    def test_nonzero_process_exit_wins_over_success_words(self):
        code, receipt = self.run_check([sys.executable, "-c", "print('test example ... ok'); raise SystemExit(1)"])
        self.assertEqual((code, receipt["status"]), (1, "failed"))
        self.assertEqual(self.invoke("--verify", str(self.out / "receipt.json")), 1)

    def test_77_is_blocked(self):
        code, receipt = self.run_check([sys.executable, "-c", "raise SystemExit(77)"])
        self.assertEqual((code, receipt["status"]), (77, "blocked"))
        self.assertEqual(self.invoke("--verify", str(self.out / "receipt.json")), 77)

    def test_missing_tool_and_wrong_platform_are_blocked(self):
        for command, fields in [(["definitely-missing-k-review-test-tool"], {}), ([sys.executable, "-c", "print('not executed')"], {"platforms": ["win32" if sys.platform != "win32" else "linux"]})]:
            with self.subTest(command=command, fields=fields):
                self.out = self.out.with_name(self.out.name + "-next")
                code, receipt = self.run_check(command, **fields)
                self.assertEqual((code, receipt["status"]), (77, "blocked"))
                self.assertIsNone(receipt["checks"][0]["exit_code"])

    def test_timeout_cannot_pass(self):
        code, receipt = self.run_check([sys.executable, "-c", "import time; time.sleep(5)"], timeout_seconds=0.02)
        self.assertEqual((code, receipt["status"]), (77, "blocked"))

    def test_timeout_terminates_spawned_test_workers(self):
        marker = self.root / "worker-wrote-after-timeout"
        worker = "import time; from pathlib import Path; time.sleep(0.6); Path('worker-wrote-after-timeout').write_text('late')"
        parent = f"import subprocess,sys,time; subprocess.Popen([sys.executable,'-c',{worker!r}]); time.sleep(5)"
        code, receipt = self.run_check([sys.executable, "-c", parent], timeout_seconds=0.15)
        self.assertEqual((code, receipt["status"]), (77, "blocked"))
        time.sleep(0.8)
        self.assertFalse(marker.exists(), "a timed-out check left a test worker running")

    def test_missing_and_empty_configuration_cannot_pass(self):
        for checks in (None, []):
            with self.subTest(checks=checks):
                self.out = self.out.with_name(self.out.name + "-next")
                if checks is None:
                    (self.root / review.CONFIG).unlink()
                else:
                    self.config(checks)
                self.assertEqual(self.invoke("--run", "--out", str(self.out)), 77)

    def test_modified_deleted_staged_and_untracked_sources_invalidate_receipt(self):
        self.run_check()
        original = (self.root / "source.txt").read_text()
        (self.root / "source.txt").write_text("changed\n")
        self.assertEqual(self.invoke("--verify", str(self.out / "receipt.json")), 1)
        (self.root / "source.txt").unlink()
        self.assertEqual(self.invoke("--verify", str(self.out / "receipt.json")), 1)
        (self.root / "source.txt").write_text(original)
        (self.root / "new.txt").write_text("untracked\n")
        self.assertEqual(self.invoke("--verify", str(self.out / "receipt.json")), 1)
        (self.root / "new.txt").unlink()
        (self.root / "source.txt").write_text("staged\n")
        self.git("add", "source.txt")
        (self.root / "source.txt").write_text(original)
        self.assertEqual(self.invoke("--verify", str(self.out / "receipt.json")), 1)

    def test_changed_head_invalidates_receipt(self):
        self.run_check()
        self.git("commit", "--allow-empty", "-qm", "new revision")
        self.assertEqual(self.invoke("--verify", str(self.out / "receipt.json")), 1)

    def test_log_tampering_missing_check_and_status_tampering_are_rejected(self):
        _, receipt = self.run_check()
        path = self.out / "receipt.json"
        (self.out / "logs/check.log").write_text("altered\n")
        self.assertEqual(self.invoke("--verify", str(path)), 1)
        (self.out / "logs/check.log").write_text("verified\n")
        receipt["checks"] = []
        path.write_text(json.dumps(receipt))
        self.assertEqual(self.invoke("--verify", str(path)), 2)

    def test_snapshot_changes_during_check_are_stale(self):
        code, receipt = self.run_check([sys.executable, "-c", "open('source.txt','w').write('changed')"])
        self.assertEqual((code, receipt["status"]), (1, "stale"))

    def test_argv_is_not_a_shell_and_output_is_never_overwritten(self):
        code, receipt = self.run_check([sys.executable, "-c", "import sys; print(sys.argv[1])", "$(touch forbidden); echo slop"])
        self.assertEqual(code, 0)
        self.assertFalse((self.root / "forbidden").exists())
        self.assertIn("$(touch forbidden)", (self.out / "logs/check.log").read_text())
        before = (self.out / "receipt.json").read_bytes()
        self.assertEqual(self.invoke("--run", "--out", str(self.out)), 2)
        self.assertEqual((self.out / "receipt.json").read_bytes(), before)

    def test_configuration_rejects_escaping_cwd(self):
        self.config([{"id": "check", "argv": ["echo", "bad"], "cwd": ".."}])
        self.assertEqual(self.invoke("--check-config"), 2)

    def test_wrong_receipt_platform_and_log_symlink_are_rejected(self):
        _, receipt = self.run_check()
        path = self.out / "receipt.json"
        receipt["platform"]["system"] = "wrong-platform"
        path.write_text(json.dumps(receipt))
        self.assertEqual(self.invoke("--verify", str(path)), 1)
        receipt["platform"]["system"] = sys.platform
        path.write_text(json.dumps(receipt))
        outside = Path(self.tmp.name) / "outside.log"
        outside.write_text("verified\n")
        log = self.out / "logs/check.log"
        log.unlink()
        try:
            log.symlink_to(outside)
        except OSError:
            self.skipTest("symlinks unavailable on this host")
        self.assertEqual(self.invoke("--verify", str(path)), 2)

    def test_coverage_rejects_partial_test_success_when_cargo_fails(self):
        spec = importlib.util.spec_from_file_location("coverage", ROOT / "scripts/e2e/check-coverage.py")
        coverage = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(coverage)
        failed = subprocess.CompletedProcess(["cargo", "test"], 1, "test feature ... ok\n", "other test failed\n")
        with patch.object(coverage.subprocess, "run", return_value=failed):
            with self.assertRaisesRegex(RuntimeError, "cargo test failed"):
                coverage.collect_test_names()

    def test_factory_mirror_matches(self):
        self.assertEqual((ROOT / ".kstudio/workflow/review.py").read_bytes(), (ROOT / "share/kstudio-workflow-tools/review.py").read_bytes())


class CleanTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = (Path(self.tmp.name) / "repo").resolve()
        self.root.mkdir()
        subprocess.run(["git", "init", "-q", str(self.root)], check=True)
        self.plan = self.root / ".kstudio/local/plan.json"
        self.patch = patch.multiple(clean, ROOT=self.root, KS=self.root / ".kstudio", CURSOR=self.root / ".cursor")
        self.patch.start()
        self.addCleanup(self.patch.stop)
        self.junk = self.write(".kstudio/workflow/__pycache__/tool.pyc", "generated cache")

    def write(self, name, text):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
        return path

    def invoke(self, *args):
        with patch("sys.argv", ["clean-kstudio.py", "--root", str(self.root), *args]), contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            return clean.main()

    def dry(self):
        self.assertEqual(self.invoke("--plan", str(self.plan)), 0)
        return json.loads(self.plan.read_text())

    def test_dry_run_only_and_apply_needs_reviewed_plan(self):
        self.dry()
        self.assertTrue(self.junk.exists())
        self.assertEqual(self.invoke("--apply"), 1)
        self.assertTrue(self.junk.exists())

    def test_apply_consumes_only_exact_unchanged_plan_files(self):
        self.dry()
        later = self.write(".kstudio/workflow/__pycache__/later.pyc", "later cache")
        self.assertEqual(self.invoke("--apply", "--plan", str(self.plan)), 0)
        self.assertFalse(self.junk.exists())
        self.assertTrue(later.exists())

    def test_reviewed_plan_can_live_in_its_task_evidence_directory(self):
        self.plan = self.root / ".kstudio/evidence/task/clean-plan.json"
        self.dry()
        self.assertEqual(self.invoke("--apply", "--plan", str(self.plan)), 0)
        self.assertFalse(self.junk.exists())

    def test_source_drift_refuses_deletion(self):
        self.dry()
        self.junk.write_text("changed cache")
        self.assertEqual(self.invoke("--apply", "--plan", str(self.plan)), 1)
        self.assertTrue(self.junk.exists())

    def test_historical_evidence_wiki_and_wave_history_are_protected(self):
        names = [".kstudio/evidence/history/__pycache__/proof.pyc", ".kstudio/wiki/proof.orig", ".kstudio/workflow/waves/old/__pycache__/proof.pyc", ".kstudio/migration/proof~"]
        for name in names:
            self.write(name, "history")
        plan = self.dry()
        self.assertEqual([row["path"] for row in plan["delete"]], [str(self.junk.relative_to(self.root))])
        for name in names:
            plan["delete"] = [{"path": name, "sha256": clean.fingerprint(self.root / name)}]
            self.plan.write_text(json.dumps(plan))
            self.assertEqual(self.invoke("--apply", "--plan", str(self.plan)), 1)
            self.assertTrue((self.root / name).exists())

    def test_untracked_backups_user_skills_and_tracked_cache_are_preserved(self):
        backup = self.write("notes.orig", "user work")
        skill = self.write(".cursor/skills/k-personal/SKILL.md", "user skill")
        subprocess.run(["git", "-C", str(self.root), "add", str(self.junk)], check=True)
        plan = self.dry()
        self.assertEqual(plan["delete"], [])
        self.assertIn("notes.orig", plan["flag"])
        self.assertIn(".cursor/skills/k-personal", plan["flag"])
        self.assertTrue(backup.exists() and skill.exists() and self.junk.exists())

    def test_reference_added_after_review_refuses_deletion(self):
        self.dry()
        self.write(".kstudio/wiki/Home.md", "[keep](../workflow/__pycache__/tool.pyc)")
        self.assertEqual(self.invoke("--apply", "--plan", str(self.plan)), 1)
        self.assertTrue(self.junk.exists())

    def test_regular_repository_readme_reference_is_preserved(self):
        self.write("README.md", "[keep](.kstudio/workflow/__pycache__/tool.pyc)")
        self.assertEqual(self.dry()["delete"], [])
        self.assertTrue(self.junk.exists())

    def test_generated_command_with_user_additions_is_only_flagged(self):
        spec = importlib.util.spec_from_file_location("sync_skills", ROOT / ".kstudio/workflow/sync-k-skills.py")
        sync = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(sync)
        with patch.object(sync, "CURSOR_CMDS", self.root / ".cursor/commands"):
            sync.write_command("k-orphan")
        command = self.root / ".cursor/commands/k-orphan.md"
        self.assertTrue(clean.owned_file(command))
        self.assertIn(command, clean.collect()["delete"])
        command.write_text(command.read_text() + "\nUser's unpublished draft\n")
        self.assertFalse(clean.owned_file(command))
        plan = self.dry()
        self.assertIn(".cursor/commands/k-orphan.md", plan["flag"])
        self.assertNotIn(".cursor/commands/k-orphan.md", [item["path"] for item in plan["delete"]])

    def test_escaping_symlink_and_forged_source_path_are_rejected(self):
        outside = Path(self.tmp.name) / "outside.pyc"
        outside.write_text("external work")
        self.junk.unlink()
        try:
            self.junk.symlink_to(outside)
        except OSError:
            self.skipTest("symlinks unavailable on this host")
        plan = self.dry()
        self.assertEqual(plan["delete"], [])
        source = self.write("src/__pycache__/app.pyc", "product source")
        for name in (str(self.junk.relative_to(self.root)), "src/__pycache__/app.pyc", "../outside.pyc"):
            plan["delete"] = [{"path": name, "sha256": clean.fingerprint(source)}]
            self.plan.write_text(json.dumps(plan))
            self.assertEqual(self.invoke("--apply", "--plan", str(self.plan)), 1)
        self.assertEqual(outside.read_text(), "external work")
        self.assertTrue(source.exists())

    def test_delete_failure_is_nonzero_and_preserves_the_file(self):
        self.dry()
        with patch.object(Path, "unlink", side_effect=OSError("permission denied")):
            self.assertEqual(self.invoke("--apply", "--plan", str(self.plan)), 1)
        self.assertTrue(self.junk.exists())

    def test_factory_mirror_matches(self):
        self.assertEqual((ROOT / ".kstudio/workflow/clean-kstudio.py").read_bytes(), (ROOT / "share/kstudio-workflow-tools/clean-kstudio.py").read_bytes())


if __name__ == "__main__":
    unittest.main()
