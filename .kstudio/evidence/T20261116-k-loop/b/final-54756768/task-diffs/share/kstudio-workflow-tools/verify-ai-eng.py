--- baseline/share/kstudio-workflow-tools/verify-ai-eng.py
+++ current/share/kstudio-workflow-tools/verify-ai-eng.py
@@ -273,10 +273,13 @@
             "k-clean",
             "k-review",
             "k-init",
+            "k-loop",
         ):
             sk = skills_dir / req_skill / "SKILL.md"
             if not sk.is_file():
                 fail(f"missing .kstudio/skills/{req_skill}/SKILL.md (P15)", errors)
+        if not (ks / "workflow" / "loop-kstudio.py").is_file():
+            fail("missing workflow/loop-kstudio.py (P15 k-loop)", errors)
         if not (ks / "workflow" / "init-kstudio.py").is_file():
             fail("missing workflow/init-kstudio.py (P15 k-init)", errors)
         review = ks / "workflow" / "review.py"
