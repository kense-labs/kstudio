--- baseline/share/kstudio-workflow-tools/verify-ai-eng.py
+++ current/share/kstudio-workflow-tools/verify-ai-eng.py
@@ -272,10 +272,13 @@
             "k-wiki",
             "k-clean",
             "k-review",
+            "k-init",
         ):
             sk = skills_dir / req_skill / "SKILL.md"
             if not sk.is_file():
                 fail(f"missing .kstudio/skills/{req_skill}/SKILL.md (P15)", errors)
+        if not (ks / "workflow" / "init-kstudio.py").is_file():
+            fail("missing workflow/init-kstudio.py (P15 k-init)", errors)
         review = ks / "workflow" / "review.py"
         if not review.is_file():
             fail("missing workflow/review.py (P15 k-review)", errors)
