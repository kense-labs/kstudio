--- baseline/share/kstudio-workflow-tools/verify-ai-eng.py
+++ current/share/kstudio-workflow-tools/verify-ai-eng.py
@@ -271,10 +271,24 @@
             "k-goal",
             "k-wiki",
             "k-clean",
+            "k-review",
         ):
             sk = skills_dir / req_skill / "SKILL.md"
             if not sk.is_file():
                 fail(f"missing .kstudio/skills/{req_skill}/SKILL.md (P15)", errors)
+        review = ks / "workflow" / "review.py"
+        if not review.is_file():
+            fail("missing workflow/review.py (P15 k-review)", errors)
+        else:
+            import subprocess
+
+            review_config = subprocess.run(
+                [sys.executable, str(review), "--root", str(root), "--check-config"],
+                capture_output=True,
+                text=True,
+            )
+            if review_config.returncode != 0:
+                fail("review configuration invalid: " + (review_config.stderr or review_config.stdout).strip()[:300], errors)
         clean = ks / "workflow" / "clean-kstudio.py"
         if not clean.is_file():
             fail("missing workflow/clean-kstudio.py (P15 k-clean)", errors)
