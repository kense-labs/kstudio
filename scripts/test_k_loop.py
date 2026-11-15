#!/usr/bin/env python3
"""Exercise the controller through real Git, subprocesses, receipts and persistent state."""
import hashlib
import importlib.util
import contextlib
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from datetime import datetime, timezone
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]


class LoopTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.base = Path(self.tmp.name).resolve()
        self.root = self.base / "repo"
        self.root.mkdir()
        self.git("init", "-q")
        self.git("config", "user.name", "Loop fixture")
        self.git("config", "user.email", "loop@example.test")
        self.write(".gitignore", "/.kstudio/local/\n/.kstudio/evidence/\n__pycache__/\n")
        self.write("src/value.txt", "1,1")
        self.write("outside.txt", "unrelated dirty work")
        for name in ("loop-kstudio.py", "review.py"):
            path = self.root / ".kstudio/workflow" / name
            path.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / "share/kstudio-workflow-tools" / name, path)
        self.helper = self.root / ".kstudio/workflow/loop-kstudio.py"
        self.write(".kstudio/workflow/billets.json", json.dumps({"billets": [{"id": "B", "duty": "implement", "write_policy": "code_ok"}, {"id": "O", "duty": "orchestrate", "write_policy": "orchestrate_only"}, {"id": "S", "duty": "after_action_review", "write_policy": "docs_ok"}]}))
        checks = [{"id": "one" if i == 0 else "two", "argv": [sys.executable, "-c", f"from pathlib import Path; raise SystemExit(int(Path('src/value.txt').read_text().strip().split(',')[{i}]))"]} for i in range(2)]
        self.write(".kstudio/workflow/review-checks.json", json.dumps({"schema": "kstudio.review-checks.v1", "checks": checks}))
        self.git("add", ".")
        self.git("commit", "-qm", "fixture")
        self.spec = {"schema": "kstudio.loop-spec.v1", "task_id": "task", "goal": "Both requested invariants hold", "roles": ["B"], "write_paths": ["src", "tests"], "acceptance": {"description": "Both checks pass and source review accepts", "check_ids": ["one", "two"]}}
        self.spec_path = self.base / "spec.json"
        self.counter = 0

    def git(self, *args):
        return subprocess.check_output(["git", "-C", str(self.root), *args], stderr=subprocess.STDOUT)

    def write(self, name, data):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(data)
        return path

    def argv(self, command, *args):
        return [sys.executable, "-B", str(self.helper), "--root", str(self.root), command, *args]

    def call(self, command, *args):
        result = subprocess.run(self.argv(command, *args), capture_output=True, text=True, timeout=20)
        self.assertTrue(result.stdout, result.stderr)
        return result.returncode, json.loads(result.stdout)

    def start(self, **limits):
        if limits:
            self.spec["limits"] = limits
        self.spec_path.write_text(json.dumps(self.spec))
        return self.call("start", "--spec", str(self.spec_path), "--controller", "owner")

    def state(self):
        return json.loads((self.root / ".kstudio/local/loops/task.json").read_text())

    def receipt(self):
        self.counter += 1
        out = self.root / f".kstudio/evidence/check-{self.counter}"
        result = subprocess.run([sys.executable, "-B", str(self.root / ".kstudio/workflow/review.py"), "--root", str(self.root), "--run", "--out", str(out)], capture_output=True, text=True, timeout=20)
        self.assertIn(result.returncode, (0, 1, 77), result.stdout + result.stderr)
        return out / "receipt.json"

    def advance(self, receipt=None):
        return self.call("advance", "--run", "task", "--controller", "owner", "--receipt", str(receipt or self.receipt()))

    def feedback(self, decision="reject", finding="semantic-one"):
        state = self.state()
        report = self.write(f".kstudio/evidence/review-{self.counter}-{decision}.md", f"Actual source review: {decision}, {finding}\n")
        value = {"schema": "kstudio.loop-feedback.v1", "task_id": "task", "decision": decision, "receipt_sha256": state["last_receipt_sha256"], "source_sha256": state["last_source"], "review_path": str(report.relative_to(self.root)), "review_sha256": hashlib.sha256(report.read_bytes()).hexdigest(), "reviewed_at": datetime.now(timezone.utc).isoformat(), "findings": [{"id": finding, "check_id": "one", "description": "A real boundary case requires a regression"}] if decision == "reject" else []}
        path = self.base / f"feedback-{self.counter}-{decision}.json"
        path.write_text(json.dumps(value))
        return path

    def send_feedback(self, path):
        return self.call("feedback", "--run", "task", "--controller", "owner", "--feedback", str(path))

    def test_partial_evidence_improvement_then_checks_green_is_only_review_checkpoint(self):
        self.assertEqual(self.start()[0], 0)
        self.assertEqual(self.advance()[1]["stagnant"], 1)
        self.write("src/value.txt", "0,1")
        _, state = self.advance()
        self.assertEqual((state["status"], state["best_passed"], state["stagnant"]), ("running", ["one"], 0))
        self.write("src/value.txt", "0,0")
        _, state = self.advance()
        self.assertEqual((state["status"], state["next_action"]), ("ready_for_review", "semantic_review"))
        self.assertNotEqual(state["status"], "task_accepted")

    def test_semantic_rejection_continues_same_budget_requires_red_then_green_and_accept(self):
        self.write("src/value.txt", "0,0")
        self.start()
        self.advance()
        before = self.state()
        self.assertEqual(self.send_feedback(self.feedback())[1]["status"], "running")
        self.assertEqual(self.state()["started_at"], before["started_at"])
        self.assertEqual(self.state()["iterations"], 2)
        self.write("tests/regression.txt", "new covered boundary")
        self.write("src/value.txt", "1,0")
        self.assertEqual(self.advance()[1]["reproduced_checks"], ["one"])
        self.write("src/value.txt", "0,0\n")
        self.assertEqual(self.advance()[1]["status"], "ready_for_review")
        _, state = self.send_feedback(self.feedback("accept"))
        self.assertEqual((state["status"], state["iterations"]), ("task_accepted", 5))
        self.assertGreaterEqual(len(state["seen_receipts"]), len(before["seen_receipts"]))

    def test_green_without_the_requested_negative_case_cannot_complete_rejection(self):
        self.write("src/value.txt", "0,0")
        self.start(max_stagnant=2)
        self.advance()
        self.send_feedback(self.feedback())
        self.assertEqual(self.advance()[1]["status"], "running")
        _, state = self.advance()
        self.assertEqual((state["status"], state["stop_reason"]), ("stopped", "no_evidence_progress"))

    def test_rejection_then_premature_green_red_fixed_green_and_accept_keeps_same_budget(self):
        self.write("src/value.txt", "0,0")
        self.start(max_iterations=10, max_seconds=60)
        initial = self.state()
        self.assertEqual(self.advance()[1]["status"], "ready_for_review")
        self.assertEqual(self.send_feedback(self.feedback())[1]["status"], "running")
        _, premature = self.advance()
        self.assertEqual((premature["status"], premature["iterations"]), ("running", 3))
        self.assertFalse(premature["last_summary"]["progressed"])
        self.write("tests/regression.txt", "new boundary case retained after repair")
        self.write("src/value.txt", "1,0")
        _, red = self.advance()
        self.assertEqual((red["status"], red["reproduced_checks"]), ("running", ["one"]))
        self.write("src/value.txt", "0,0\n")
        _, fixed = self.advance()
        self.assertTrue(fixed["last_summary"]["progressed"])
        self.assertEqual((fixed["status"], fixed["iterations"]), ("ready_for_review", 5))
        _, accepted = self.send_feedback(self.feedback("accept"))
        self.assertEqual((accepted["status"], accepted["iterations"]), ("task_accepted", 6))
        self.assertEqual(accepted["started_at"], initial["started_at"])
        self.assertEqual(accepted["spec"]["limits"], initial["spec"]["limits"])
        self.assertTrue(set(premature["seen_outcomes"]).issubset(accepted["seen_outcomes"]))
        self.assertEqual(len(accepted["seen_receipts"]), 4)
        self.assertEqual([e["iterations"] for e in accepted["history"]], list(range(7)))

    def test_resume_preserves_budget_and_terminal_cannot_be_restarted(self):
        self.start(max_iterations=2)
        self.advance()
        state = self.start()[1]
        self.assertEqual(state["iterations"], 1)
        self.assertEqual(self.advance()[1]["stop_reason"], "iteration_budget")
        final = self.state()
        self.assertEqual(self.start()[1]["iterations"], 2)
        self.assertEqual(self.state(), final)
        self.spec["limits"]["max_iterations"] = 50
        self.assertEqual(self.start()[0], 2)
        self.assertEqual(self.state(), final)

    def test_total_wall_time_is_checked_at_status_and_resume(self):
        self.start(max_seconds=0.2)
        time.sleep(0.25)
        code, state = self.call("status", "--run", "task")
        self.assertEqual((code, state["stop_reason"]), (1, "time_budget"))
        self.assertEqual(self.start()[1]["stop_reason"], "time_budget")

    def test_cancellation_and_user_decision_stop_without_reset(self):
        self.start()
        _, state = self.call("stop", "--run", "task", "--controller", "owner", "--reason", "blocked", "--detail", "User decision is required")
        self.assertEqual(state["status"], "blocked")
        self.assertEqual(self.start()[1]["status"], "blocked")

    def test_source_hash_or_new_log_timestamp_alone_is_not_progress(self):
        self.start(max_stagnant=3, max_same_failure=10)
        for i in range(3):
            self.write("src/value.txt", "1,1" + "\n" * i)
            _, state = self.advance()
        self.assertEqual((state["iterations"], state["stop_reason"]), (3, "no_evidence_progress"))

    def test_same_failure_limit(self):
        self.start(max_stagnant=10, max_same_failure=2)
        self.advance()
        _, state = self.advance()
        self.assertEqual(state["stop_reason"], "same_failure_limit")

    def test_source_a_b_a_cycle_stops(self):
        self.start()
        self.advance()
        self.write("src/value.txt", "0,1")
        self.advance()
        self.write("src/value.txt", "1,1")
        self.assertEqual(self.advance()[1]["stop_reason"], "source_cycle")

    def test_failure_vector_a_b_a_stops_even_when_source_is_always_new(self):
        self.start()
        self.advance()
        self.write("src/value.txt", "1,2")
        self.advance()
        self.write("src/value.txt", "1,1\n")
        self.assertEqual(self.advance()[1]["stop_reason"], "outcome_cycle")

    def test_duplicate_or_pre_start_receipts_are_blocked(self):
        old = self.receipt()
        self.start()
        self.assertEqual(self.advance(old)[1]["status"], "blocked")

    def test_duplicate_receipt_cannot_add_progress(self):
        self.start()
        receipt = self.receipt()
        self.advance(receipt)
        _, state = self.advance(receipt)
        self.assertEqual(state["status"], "blocked")
        self.assertEqual(len(state["seen_receipts"]), 1)

    def test_scoped_source_freshness_but_unrelated_dirty_is_not_progress(self):
        self.start()
        receipt = self.receipt()
        self.write("outside.txt", "changed by unrelated task")
        _, state = self.advance(receipt)
        self.assertEqual((state["status"], state["stagnant"]), ("running", 1))
        receipt = self.receipt()
        self.write("src/value.txt", "0,1")
        self.assertEqual(self.advance(receipt)[1]["status"], "blocked")

    def test_tampered_log_or_changed_config_is_blocked(self):
        self.start()
        receipt = self.receipt()
        (receipt.parent / "logs/one.log").write_text("forged pass")
        self.assertEqual(self.advance(receipt)[1]["status"], "blocked")

    def test_explicit_stale_execution_receipt_cannot_become_ready(self):
        self.write("src/value.txt", "0,0")
        self.start()
        path = self.receipt()
        value = json.loads(path.read_text())
        value["status"] = "stale"
        path.write_text(json.dumps(value))
        self.assertEqual(self.advance(path)[1]["status"], "blocked")

    def test_ready_feedback_revalidates_current_head(self):
        self.write("src/value.txt", "0,0")
        self.start()
        self.advance()
        path = self.feedback("accept")
        self.git("commit", "--allow-empty", "-qm", "unrelated new revision")
        self.assertEqual(self.send_feedback(path)[1]["status"], "blocked")

    def test_ready_feedback_revalidates_current_check_configuration(self):
        self.write("src/value.txt", "0,0")
        self.start()
        self.advance()
        path = self.feedback("accept")
        config = self.root / ".kstudio/workflow/review-checks.json"
        value = json.loads(config.read_text())
        value["checks"][0]["timeout_seconds"] = 61
        config.write_text(json.dumps(value))
        self.assertEqual(self.send_feedback(path)[1]["status"], "blocked")

    def test_ready_feedback_revalidates_archived_check_log(self):
        self.write("src/value.txt", "0,0")
        self.start()
        self.advance()
        path = self.feedback("accept")
        (self.root / self.state()["last_receipt"]).parent.joinpath("logs/one.log").write_text("tampered")
        self.assertEqual(self.send_feedback(path)[1]["status"], "blocked")

    def test_bad_staged_source_cannot_hide_behind_restored_working_source(self):
        self.write("src/value.txt", "0,0")
        self.start()
        path = self.receipt()
        self.write("src/value.txt", "2,0")
        self.git("add", "src/value.txt")
        self.write("src/value.txt", "0,0")
        self.assertEqual(self.advance(path)[1]["status"], "blocked")

    def test_feedback_rechecks_index_even_when_working_source_is_unchanged(self):
        self.write("src/value.txt", "0,0")
        self.start()
        self.advance()
        path = self.feedback("accept")
        self.write("src/value.txt", "2,0")
        self.git("add", "src/value.txt")
        self.write("src/value.txt", "0,0")
        self.assertEqual(self.send_feedback(path)[1]["status"], "blocked")

    def test_naive_feedback_timestamp_is_rejected(self):
        self.write("src/value.txt", "0,0")
        self.start()
        self.advance()
        path = self.feedback("accept")
        value = json.loads(path.read_text())
        value["reviewed_at"] = datetime.now().isoformat()
        path.write_text(json.dumps(value))
        self.assertEqual(self.send_feedback(path)[1]["status"], "blocked")

    def test_naive_receipt_timestamp_is_rejected(self):
        self.start()
        path = self.receipt()
        value = json.loads(path.read_text())
        value["finished_at"] = datetime.now().isoformat()
        path.write_text(json.dumps(value))
        self.assertEqual(self.advance(path)[1]["status"], "blocked")

    def test_time_limit_is_checked_after_slow_receipt_validation(self):
        self.write("src/value.txt", "0,0")
        self.start(max_seconds=1.5)
        receipt = self.receipt()
        spec = importlib.util.spec_from_file_location("loop_slow_probe", ROOT / "share/kstudio-workflow-tools/loop-kstudio.py")
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        original = module.verify_receipt
        called = []
        def slow(*args, **kwargs):
            result = original(*args, **kwargs)
            called.append(True)
            time.sleep(1.6)
            return result
        argv = self.argv("advance", "--run", "task", "--controller", "owner", "--receipt", str(receipt))[2:]
        out = io.StringIO()
        with patch("sys.argv", argv), patch.object(module, "verify_receipt", side_effect=slow), contextlib.redirect_stdout(out):
            code = module.main()
        self.assertTrue(called)
        self.assertEqual((code, json.loads(out.getvalue())["stop_reason"]), (1, "time_budget"))

    def test_time_limit_is_checked_after_slow_review_acceptance(self):
        self.write("src/value.txt", "0,0")
        self.start(max_seconds=1.5)
        self.advance()
        feedback = self.feedback("accept")
        spec = importlib.util.spec_from_file_location("loop_slow_feedback", ROOT / "share/kstudio-workflow-tools/loop-kstudio.py")
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        original = module.feedback
        def slow(*args, **kwargs):
            result = original(*args, **kwargs)
            time.sleep(1.6)
            return result
        out = io.StringIO()
        argv = self.argv("feedback", "--run", "task", "--controller", "owner", "--feedback", str(feedback))[2:]
        with patch("sys.argv", argv), patch.object(module, "feedback", side_effect=slow), contextlib.redirect_stdout(out):
            code = module.main()
        self.assertEqual((code, json.loads(out.getvalue())["stop_reason"]), (1, "time_budget"))

    def test_replayed_semantic_feedback_is_not_a_free_new_epoch(self):
        self.write("src/value.txt", "0,0")
        self.start()
        self.advance()
        payload = self.feedback()
        self.send_feedback(payload)
        _, state = self.send_feedback(payload)
        self.assertEqual((state["status"], state["stop_reason"]), ("blocked", "invalid_transition"))
        self.assertEqual(state["review_epoch"], 1)

    def test_77_blocks_immediately(self):
        self.write("src/value.txt", "77,1")
        self.start()
        self.assertEqual(self.advance()[1]["stop_reason"], "check_blocked")

    def test_empty_or_only_conductor_roles_cannot_start_work(self):
        self.spec["roles"] = ["O", "S"]
        code, state = self.start()
        self.assertEqual((code, state["stop_reason"]), (77, "no_executable_role"))

    def test_invalid_nonfinite_and_nonpositive_limits_are_rejected(self):
        for limits in ({"max_seconds": float("nan")}, {"max_seconds": float("inf")}, {"max_iterations": 0}, {"max_stagnant": -1}, {"max_iterations": True}):
            with self.subTest(limits=limits):
                self.assertEqual(self.start(**limits)[0], 2)
        self.assertFalse((self.root / ".kstudio/local/loops/task.json").exists())

    def test_invalid_state_does_not_reset_or_overwrite_it(self):
        self.start()
        path = self.root / ".kstudio/local/loops/task.json"
        for bad in ([], {"schema": "kstudio.loop-state.v1"}):
            path.write_text(json.dumps(bad))
            before = path.read_bytes()
            self.assertEqual(self.call("status", "--run", "task")[0], 2)
            self.assertEqual(path.read_bytes(), before)

    def test_foreign_controller_cannot_overwrite_state(self):
        self.start()
        before = self.state()
        code, _ = self.call("stop", "--run", "task", "--controller", "intruder", "--reason", "cancelled", "--detail", "wrong owner")
        self.assertEqual(code, 2)
        self.assertEqual(self.state(), before)

    def test_concurrent_advances_do_not_lose_history_or_consume_twice_as_progress(self):
        self.start()
        receipt = self.receipt()
        argv = self.argv("advance", "--run", "task", "--controller", "owner", "--receipt", str(receipt))
        workers = [subprocess.Popen(argv, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True) for _ in range(2)]
        for worker in workers:
            worker.communicate(timeout=20)
        state = self.state()
        self.assertIn(state["iterations"], (1, 2))
        self.assertEqual(len(state["seen_receipts"]), 1)
        self.assertEqual(state["sequence"], len(state["history"]))

    @unittest.skipIf(os.name == "nt", "POSIX kernel-lock crash release probe")
    def test_busy_kernel_lock_and_process_crash_recovery(self):
        self.start()
        lock = self.root / ".kstudio/local/loops/task.lock"
        marker = self.base / "locked"
        code = "import fcntl,time; from pathlib import Path; f=open(%r,'a+b'); fcntl.flock(f,fcntl.LOCK_EX); Path(%r).write_text('locked'); time.sleep(10)" % (str(lock), str(marker))
        worker = subprocess.Popen([sys.executable, "-c", code])
        self.addCleanup(lambda: worker.poll() is None and worker.kill())
        deadline = time.time() + 3
        while not marker.exists() and time.time() < deadline:
            time.sleep(0.01)
        self.assertTrue(marker.exists())
        self.assertEqual(self.call("status", "--run", "task")[0], 2)
        worker.kill()
        worker.wait(timeout=5)
        self.assertEqual(self.start()[1]["iterations"], 0)

    def test_feedback_requires_current_source_and_real_review_hash(self):
        self.write("src/value.txt", "0,0")
        self.start()
        self.advance()
        feedback = self.feedback("accept")
        self.write("src/value.txt", "0,0\n")
        self.assertEqual(self.send_feedback(feedback)[1]["status"], "blocked")

    def test_working_tree_and_index_are_not_mutated_by_controller(self):
        self.start()
        before = self.git("diff", "--cached", "--binary")
        head = self.git("rev-parse", "HEAD")
        self.advance()
        self.assertEqual(self.git("diff", "--cached", "--binary"), before)
        self.assertEqual(self.git("rev-parse", "HEAD"), head)
        self.assertEqual((self.root / "src/value.txt").read_text(), "1,1")


if __name__ == "__main__":
    unittest.main()
