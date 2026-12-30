"""Use fresh processes so the engine's settings and caches never cross tests."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile

with tempfile.TemporaryDirectory() as root:
    for test in sorted(Path(__file__).parent.glob("test_*.py")):
        env = dict(os.environ, CODEX_LB_DATA_DIR=root, CODEX_LB_TELEMETRY_ENABLED="false")
        proc = subprocess.run([sys.executable, "-IB", "-W", "ignore::DeprecationWarning", str(test)],
                              env=env, text=True, capture_output=True, timeout=120)
        # A first-run upstream instance can log a bootstrap credential.
        print("\n".join(line for line in proc.stdout.splitlines() if "PASS" in line or "passed" in line))
        if proc.returncode:
            print(proc.stderr.split("============================================")[-1][-1600:])
            raise SystemExit(f"{test.name} failed")
