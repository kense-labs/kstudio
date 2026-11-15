--- baseline/share/kstudio-workflow-tools/init-kstudio.py
+++ current/share/kstudio-workflow-tools/init-kstudio.py
@@ -16,10 +16,10 @@
 import tempfile
 from pathlib import Path
 
-TOOLS = ("init-kstudio.py", "activate-k-skills.py", "review.py", "clean-kstudio.py", "verify-ai-eng.py",
+TOOLS = ("loop-kstudio.py", "init-kstudio.py", "activate-k-skills.py", "review.py", "clean-kstudio.py", "verify-ai-eng.py",
          "sync-k-skills.py", "load-config.py", "sitrep.py", "progress-scan.py",
          "wiki-site.py", "tty-fmt.py", "print-paste.sh")
-SKILLS = ("k-init", "k-status", "k-progress", "k-plan", "k-task", "k-goal", "k-wiki", "k-clean", "k-review")
+SKILLS = ("k-init", "k-status", "k-progress", "k-plan", "k-task", "k-goal", "k-wiki", "k-clean", "k-review", "k-loop")
 SEATS = ("O", "B", "R", "M", "I", "S", "D")
 
 
