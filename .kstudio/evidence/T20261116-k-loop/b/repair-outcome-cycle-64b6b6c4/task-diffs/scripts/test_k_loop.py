--- baseline/scripts/test_k_loop.py
+++ current/scripts/test_k_loop.py
@@ -130,6 +130,31 @@
         _, state = self.advance()
         self.assertEqual((state["status"], state["stop_reason"]), ("stopped", "no_evidence_progress"))
 
+    def test_rejection_then_premature_green_red_fixed_green_and_accept_keeps_same_budget(self):
+        self.write("src/value.txt", "0,0")
+        self.start(max_iterations=10, max_seconds=60)
+        initial = self.state()
+        self.assertEqual(self.advance()[1]["status"], "ready_for_review")
+        self.assertEqual(self.send_feedback(self.feedback())[1]["status"], "running")
+        _, premature = self.advance()
+        self.assertEqual((premature["status"], premature["iterations"]), ("running", 3))
+        self.assertFalse(premature["last_summary"]["progressed"])
+        self.write("tests/regression.txt", "new boundary case retained after repair")
+        self.write("src/value.txt", "1,0")
+        _, red = self.advance()
+        self.assertEqual((red["status"], red["reproduced_checks"]), ("running", ["one"]))
+        self.write("src/value.txt", "0,0\n")
+        _, fixed = self.advance()
+        self.assertTrue(fixed["last_summary"]["progressed"])
+        self.assertEqual((fixed["status"], fixed["iterations"]), ("ready_for_review", 5))
+        _, accepted = self.send_feedback(self.feedback("accept"))
+        self.assertEqual((accepted["status"], accepted["iterations"]), ("task_accepted", 6))
+        self.assertEqual(accepted["started_at"], initial["started_at"])
+        self.assertEqual(accepted["spec"]["limits"], initial["spec"]["limits"])
+        self.assertTrue(set(premature["seen_outcomes"]).issubset(accepted["seen_outcomes"]))
+        self.assertEqual(len(accepted["seen_receipts"]), 4)
+        self.assertEqual([e["iterations"] for e in accepted["history"]], list(range(7)))
+
     def test_resume_preserves_budget_and_terminal_cannot_be_restarted(self):
         self.start(max_iterations=2)
         self.advance()
