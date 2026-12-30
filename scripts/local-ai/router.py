"""One loopback API and one GPU owner. Run inside qwen-env."""
import http.client
import json
import os
from pathlib import Path
import signal
import socket
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ROOT = Path.home() / ".local/share"
STRATA = ROOT / "strata-q4"
# Nix places the generated profiles alongside the router in a link farm.
STRATA_CONFIGS = {path.stem: path for path in Path(__file__).parent.glob("*.json")}
HOST = "127.0.0.1"


class GPU:
    process = None
    model = None
    last = 0
    lock = threading.Lock()

    def stop(self):
        if self.process:
            try:
                os.killpg(self.process.pid, signal.SIGTERM)
                self.process.wait(timeout=15)
            except subprocess.TimeoutExpired:
                os.killpg(self.process.pid, signal.SIGKILL)
                self.process.wait()
            except ProcessLookupError:
                self.process.wait()
        self.model = self.process = None

    def select(self, model):
        if self.process and self.process.poll() is None and self.model == model:
            return
        self.stop()
        with socket.socket() as sock:
            sock.bind((HOST, 0))
            self.port = sock.getsockname()[1]
        env = os.environ.copy()
        cwd = STRATA
        config = STRATA_CONFIGS[model]
        libdir = (cwd / json.loads(config.read_text())["exe"]).parent
        env["LD_LIBRARY_PATH"] = f"{libdir}:/run/opengl-driver/lib"
        env["PYTHONPATH"] = f"{cwd}/runtime:{cwd}/src/terminal"
        cmd = [sys.executable, "-m", "serve.server", "--engine", "strata",
               "--config", str(config), "--offline", "--no-api-key", "--parallel", "1"]
        self.process = subprocess.Popen(cmd + ["--host", HOST, "--port", str(self.port)],
                                        env=env, cwd=cwd, start_new_session=True)
        deadline = time.monotonic() + 180
        while time.monotonic() < deadline and self.process.poll() is None:
            try:
                with socket.create_connection((HOST, self.port), timeout=1):
                    self.model = model
                    return
            except OSError:
                time.sleep(.15)
        self.stop()
        raise ConnectionError("engine failed to start")


gpu = GPU()


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path in ("/models", "/v1/models"):
            data = [dict(id=m, object="model", owned_by="strata",
                         status=dict(value="loaded" if m == gpu.model else "unloaded")) for m in STRATA_CONFIGS]
            body = json.dumps(dict(object="list", data=data)).encode()
        elif self.path == "/health":
            body = b'{"status":"ok"}'
        else:
            return self.send_error(404)
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        if self.path != "/v1/chat/completions":
            return self.send_error(404)
        if self.headers.get("Origin") or self.headers.get_content_type() != "application/json":
            return self.send_error(403)
        try:
            size = int(self.headers.get("Content-Length", "0"))
            if not 0 < size <= 64 * 1024**2:
                return self.send_error(413)
            body = self.rfile.read(size)
            model = json.loads(body)["model"]
            if not isinstance(model, str) or model not in STRATA_CONFIGS:
                return self.send_error(404)
        except (KeyError, TypeError, ValueError):
            return self.send_error(400)
        with gpu.lock:
            upstream = None
            started = False
            try:
                gpu.select(model)
                upstream = http.client.HTTPConnection(HOST, gpu.port, timeout=1200)
                upstream.request("POST", self.path, body, {"Content-Type": "application/json"})
                response = upstream.getresponse()
                self.send_response(response.status)
                self.send_header("Content-Type", response.getheader("Content-Type", "application/json"))
                self.end_headers()
                started = True
                while chunk := response.read1(65536):
                    self.wfile.write(chunk)
            except (OSError, http.client.HTTPException):
                if not started:
                    self.send_error(502, "Local engine unavailable")
            finally:
                if upstream:
                    upstream.close()
                gpu.last = time.monotonic()


class Router(ThreadingHTTPServer):
    def service_actions(self):
        if gpu.lock.acquire(blocking=False):
            try:
                if gpu.process and (gpu.process.poll() is not None or time.monotonic() - gpu.last > 600):
                    gpu.stop()
            finally:
                gpu.lock.release()


if __name__ == "__main__":
    with Router((HOST, int(os.getenv("QWEN_PORT", "8000"))), Handler) as router:
        try:
            router.serve_forever()
        finally:
            gpu.stop()
