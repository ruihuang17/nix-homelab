import asyncio
import json
import os
import socket
import sys

SOCKET = "/run/satsuma-matrix-dot-mcp.sock"
LIMIT = 50


async def read_matrix(settings):
    process = await asyncio.create_subprocess_exec(
        os.environ["MATRIX_MCP_EXECUTABLE"], "serve",
        env={**os.environ, "HOME": "/var/lib/opencode"},
        stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE,
        limit=1024 * 1024,
    )
    requests = [
        {"id": 1, "method": "initialize", "params": {
            "protocolVersion": "2025-06-18", "capabilities": {},
            "clientInfo": {"name": "matrix-dot-mcp", "version": "1"},
        }},
        {"method": "notifications/initialized"},
        {"id": 2, "method": "tools/call", "params": {
            "name": "matrix_read_room_recent",
            "arguments": {"room_id": settings["room_id"], "limit": LIMIT},
        }},
    ]
    try:
        for request in requests:
            process.stdin.write((json.dumps({"jsonrpc": "2.0", **request}) + "\n").encode())
        await process.stdin.drain()
        while line := await process.stdout.readline():
            response = json.loads(line)
            if response.get("id") == 2:
                result = response.get("result", {})
                if "error" in response or result.get("isError"):
                    break
                return {"content": [
                    {"type": "text", "text": item["text"]}
                    for item in result.get("content", [])
                    if item.get("type") == "text"
                ]}
        raise RuntimeError("Matrix read failed")
    finally:
        if process.returncode is None:
            process.kill()
            await process.wait()


def failure():
    return {"isError": True, "content": [{"type": "text", "text": "The Matrix room is unavailable."}]}


def call_backend():
    with socket.socket(socket.AF_UNIX) as connection:
        connection.settimeout(35)
        connection.connect(SOCKET)
        with connection.makefile("rb") as stream:
            return json.loads(stream.readline(1024 * 1024))


def serve(settings):
    tool = settings["tool_name"]
    room_name = settings["room_name"]
    for line in sys.stdin:
        request = json.loads(line)
        if "id" not in request:
            continue
        response = {"jsonrpc": "2.0", "id": request["id"]}
        method = request.get("method")
        params = request.get("params", {})
        if method == "initialize":
            response["result"] = {
                "protocolVersion": params.get("protocolVersion", "2025-06-18"),
                "capabilities": {"tools": {}},
                "serverInfo": {"name": room_name, "version": "1"},
            }
        elif method == "ping":
            response["result"] = {}
        elif method == "tools/list":
            response["result"] = {"tools": [{
                "name": tool,
                "description": f"Read up to {LIMIT} recent messages from the {room_name} iMessage group.",
                "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
                "annotations": {"readOnlyHint": True, "openWorldHint": True},
            }]}
        elif method == "tools/call" and params.get("name") == tool and params.get("arguments", {}) == {}:
            try:
                response["result"] = call_backend()
            except (OSError, ValueError):
                response["result"] = failure()
        else:
            response["error"] = {"code": -32602, "message": "Unsupported request"}
        print(json.dumps(response), flush=True)


if __name__ == "__main__":
    if sys.argv[1:] == ["--backend"]:
        try:
            with open(os.path.join(os.environ["CREDENTIALS_DIRECTORY"], "room-settings")) as credential:
                settings = json.load(credential)
            result = asyncio.run(asyncio.wait_for(read_matrix(settings), timeout=30))
        except (OSError, ValueError, RuntimeError, TimeoutError):
            result = failure()
        print(json.dumps(result), flush=True)
    else:
        with open(sys.argv[1]) as credential:
            serve(json.load(credential))
