--- baseline/scripts/e2e/check-coverage.py
+++ current/scripts/e2e/check-coverage.py
@@ -31,6 +31,8 @@
         cwd=ROOT, capture_output=True, text=True, timeout=600,
     )
     output = result.stdout + result.stderr
+    if result.returncode != 0:
+        raise RuntimeError(f"cargo test failed ({result.returncode}); partial test successes are not coverage evidence\n{output[-4000:]}")
     names = set()
     for line in output.splitlines():
         parts = line.split()
