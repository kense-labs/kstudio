import time
from pathlib import Path
time.sleep(0.8)
Path("after-timeout.txt").write_text("worker kept running")
