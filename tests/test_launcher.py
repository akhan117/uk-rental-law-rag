"""Launch the post-install path on its native shell, using a loopback fixture."""
import os
import re
import shutil
import signal
import subprocess
import sys
import time
import urllib.request
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]
WINDOWS = sys.platform == "win32"


@pytest.mark.skipif(sys.platform not in ("win32", "darwin"), reason="Native launcher requires Windows or macOS")
def test_launcher_starts_and_restarts_with_a_port_in_use(tmp_path):
    import socket

    app = tmp_path / "RagLaw (smoke)"
    home = tmp_path / "launcher home"
    app.mkdir()
    home.mkdir()
    launcher = "start.bat" if WINDOWS else "start.command"
    shutil.copyfile(ROOT / launcher, app / launcher)
    (app / "requirements.txt").touch()
    (app / ".setup-done").touch()
    (app / ".env").write_text("LLM_PROVIDER=groq\n", encoding="utf-8")
    (app / "scripts").mkdir()
    shutil.copyfile(ROOT / "scripts/free_port.py", app / "scripts/free_port.py")
    (app / "backend").mkdir()
    (app / "backend/main.py").touch()
    (app / "backend/uvicorn.py").write_text(
        "import sys\nfrom http.server import HTTPServer, BaseHTTPRequestHandler\n"
        "class Handler(BaseHTTPRequestHandler):\n"
        "    def do_GET(self):\n"
        "        self.send_response(200)\n        self.end_headers()\n"
        "        self.wfile.write(b'launcher fixture')\n"
        "HTTPServer.allow_reuse_address = True\n"
        "HTTPServer(('127.0.0.1', int(sys.argv[sys.argv.index('--port') + 1])), Handler).serve_forever()\n",
        encoding="utf-8",
    )
    subprocess.run([sys.executable, "-m", "venv", "--without-pip", str(home / "venv")], check=True)
    command = ["cmd.exe", "/d", "/c", ".\\" + launcher] if WINDOWS else ["/bin/bash", launcher]
    env = os.environ | {"RAG_LAUNCHER_HOME": str(home), "RAG_LAUNCHER_NO_BROWSER": "1"}
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    pid_file = home / "server.pid"
    started_pids = set()
    try:
        # Reserve a known candidate when it isn't already held by the host.
        with socket.socket() as first:
            reserved = False
            if WINDOWS:
                first.setsockopt(socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1)
            try:
                first.bind(("127.0.0.1", 8000))
                first.listen()
                reserved = True
            except OSError:
                pass
            for _ in range(2):
                start = time.monotonic()
                output_path = tmp_path / "launcher-output.txt"
                with output_path.open("w") as output_file:
                    result = subprocess.run(command, cwd=app, env=env, stdout=output_file,
                                            stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL, timeout=55)
                output = output_path.read_text(errors="replace")
                if pid_file.exists():
                    started_pids.add(int(pid_file.read_text().strip()))
                assert result.returncode == 0, output
                match = re.search(r"Ready at (http://127\.0\.0\.1:(\d+))", output)
                assert match, output
                if reserved:
                    assert int(match[2]) > 8000, output
                with opener.open(match[1] + "/health", timeout=3) as response:
                    assert response.read() == b"launcher fixture"
                print(f"Post-install start: {time.monotonic() - start:.1f}s")
        assert len(started_pids) == 2
        # An early exit should explain recovery and force setup next time.
        (app / "backend/uvicorn.py").write_text("raise SystemExit(7)\n", encoding="utf-8")
        output_path = tmp_path / "failed-launch.txt"
        with output_path.open("w") as output_file:
            failed = subprocess.run(command, cwd=app, env=env, stdin=subprocess.DEVNULL,
                                    stdout=output_file, stderr=subprocess.STDOUT, timeout=55)
        assert failed.returncode != 0
        assert "again" in output_path.read_text(errors="replace")
        assert not (app / ".setup-done").exists()
    finally:
        if pid_file.exists():
            pid = int(pid_file.read_text().strip())
            if WINDOWS:
                subprocess.run(["taskkill", "/PID", str(pid), "/T", "/F"], capture_output=True)
            else:
                try:
                    os.kill(pid, signal.SIGTERM)
                except ProcessLookupError:
                    pass
