--- baseline/share/kstudio-workflow-tools/loop-kstudio.py
+++ current/share/kstudio-workflow-tools/loop-kstudio.py
@@ -322,7 +322,7 @@
         state["last_failure"] = failure_sig
         blocked = any(row["status"] in ("blocked", "not_run") for row in selected.values())
         source_cycle = source_sig != state["last_source"] and source_sig in state["seen_sources"]
-        outcome_cycle = outcome_sig != state["last_outcome"] and outcome_sig in state["seen_outcomes"]
+        outcome_cycle = not progressed and outcome_sig != state["last_outcome"] and outcome_sig in state["seen_outcomes"]
         reason = "check_blocked" if blocked else "source_cycle" if source_cycle else "outcome_cycle" if outcome_cycle else ""
         state["status"] = "blocked" if blocked else "stopped" if reason else "running"
         state["stop_reason"] = reason
