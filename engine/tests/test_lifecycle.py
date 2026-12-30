"""Simulate a busy production port without touching the actual service."""
from pathlib import Path
import socket
import subprocess
import sys
import tempfile

with socket.socket() as busy, tempfile.TemporaryDirectory() as directory:
    busy.bind(("127.0.0.1", 0))
    busy.listen()
    port = busy.getsockname()[1]
    command = [sys.executable, "-IB", str(Path(sys.prefix) / "menu_engine.py"),
               "--preview", directory, "--port", str(port)]
    result = subprocess.run(command, stdin=subprocess.DEVNULL, capture_output=True, timeout=10)
    assert result.returncode == 48, result.returncode
    assert not list(Path(directory).iterdir())
    with socket.create_connection(busy.getsockname(), timeout=1):
        conn, _ = busy.accept()
        conn.close()
    print("PASS port collision leaves existing service running and profile untouched")
