"""One loopback API and one GPU owner. Run inside qwen-env."""
import hashlib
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
HASH_KEY = os.urandom(32)


def fingerprint(value):
    # Only keep process-local digests. Key order can affect the rendered prompt.
    encoded = json.dumps(value, ensure_ascii=True, separators=(",", ":")).encode()
    return hashlib.blake2b(encoded, key=HASH_KEY, digest_size=16).digest()


def prompt_snapshot(request):
    messages = request.get("messages")
    if not isinstance(messages, list):
        return None
    roles = ("system", "developer", "user", "assistant", "tool")

    def entry(message):
        role = message.get("role") if isinstance(message, dict) else None
        return (role if role in roles else "other", fingerprint(message))

    fields = ("tools", "tool_choice", "chat_template_kwargs", "reasoning_effort")
    return {k: fingerprint(request.get(k)) for k in fields}, list(map(entry, messages))


def compare_prompts(previous, current):
    if previous is None or current is None:
        return "no comparison"
    settings, messages = current
    old_settings, old = previous
    changed = ",".join(k for k in settings if settings[k] != old_settings[k])
    shared = 0
    for a, b in zip(old, messages):
        if a != b:
            break
        shared += 1
    before = old[shared][0] if shared < len(old) else "end"
    after = messages[shared][0] if shared < len(messages) else "end"
    return (f"messages={len(old)}->{len(messages)} shared={shared} "
            f"first_diff={before}->{after} changed={changed or 'none'}")


def stream_usage(tail):
    # Strata puts usage in the final SSE chunk. Ignore truncated or missing records.
    for line in reversed(tail.splitlines()):
        if not line.startswith(b"data: ") or b'"usage"' not in line:
            continue
        try:
            usage = json.loads(line[6:])["usage"]
            total = usage["prompt_tokens"]
            cached = usage["prompt_tokens_details"]["cached_tokens"]
            if type(total) is int and type(cached) is int:
                return total, cached
        except (ValueError, KeyError, TypeError):
            continue


class GPU:
    previous = None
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
        self.model = self.process = self.previous = None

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
            request = json.loads(body)
            model = request["model"]
            if not isinstance(model, str) or model not in STRATA_CONFIGS:
                return self.send_error(404)
            snapshot = prompt_snapshot(request)
            del request
        except (KeyError, TypeError, ValueError):
            return self.send_error(400)
        with gpu.lock:
            upstream = None
            started = False
            try:
                gpu.select(model)
                self.log_message("prompt %s", compare_prompts(gpu.previous, snapshot))
                upstream = http.client.HTTPConnection(HOST, gpu.port, timeout=1200)
                upstream.request("POST", self.path, body, {"Content-Type": "application/json"})
                response = upstream.getresponse()
                if response.status == 200:
                    gpu.previous = snapshot
                self.send_response(response.status)
                self.send_header("Content-Type", response.getheader("Content-Type", "application/json"))
                self.end_headers()
                started = True
                tail = bytearray()
                streaming = response.getheader("Content-Type", "").startswith("text/event-stream")
                while chunk := response.read1(65536):
                    self.wfile.write(chunk)
                    if streaming:
                        tail.extend(chunk)
                        if len(tail) > 16384:
                            del tail[:-8192]
                if usage := stream_usage(tail):
                    self.log_message("prompt tokens=%d cached=%d", *usage)
            except (OSError, http.client.HTTPException):
                if not started:
                    self.send_error(502, "Local engine unavailable")
                else:
                    self.log_message("prompt stream interrupted")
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
