#!/usr/bin/env python3
"""Exercise Qwen4 prompt edits and Stop/retry on an idle local server."""
import argparse
import json
import urllib.request

parser = argparse.ArgumentParser(prog="benchmark-local-ai-cache", description=__doc__)
parser.add_argument("model", choices=["qwen4-35b-a3b", "qwen4-35b-a3b-uncensored"])
parser.add_argument("--port", type=int, default=8000)
args = parser.parse_args()
client = urllib.request.build_opener(urllib.request.ProxyHandler({}))


def run(label, messages, cancel=False):
    data = dict(model=args.model, messages=messages, temperature=0,
                max_tokens=128 if cancel else 4, stream=cancel,
                chat_template_kwargs=dict(enable_thinking=False))
    req = urllib.request.Request(f"http://127.0.0.1:{args.port}/v1/chat/completions",
                                 json.dumps(data).encode(), {"Content-Type": "application/json"})
    with client.open(req, timeout=180) as response:
        if cancel:
            for line in response:
                if line.startswith(b"data: ") and line.strip() != b"data: [DONE]":
                    if any(c["delta"].get("content") for c in json.loads(line[6:])["choices"]):
                        return  # closing the socket simulates Stop during decode
            raise RuntimeError("No text to interrupt")
        result = json.load(response)
        usage = result["usage"]
        print(label, "tokens", usage["prompt_tokens"],
              "cached", usage["prompt_tokens_details"]["cached_tokens"],
              "prefill ms", result.get("timings", {}).get("prompt_ms"), flush=True)
        return result["choices"][0]["message"]


def user(text):
    return dict(role="user", content=text)


history = [user(" green blue red yellow orange purple" * 5000),
           dict(role="assistant", content="Received.")]
run("initial", history + [user("Say A")])
run("edit", history + [user("Say B")])
run("long", history + [user(" dog cat" * 2000 + " say C")])
run("branch", history + [user(" dog cat" * 1800 + " say D")])
interrupted = history + [user("Count to 100 in words.")]
run("cancel", interrupted, cancel=True)
retry = interrupted + [user("Say E")]
answer = run("retry", retry)
run("follow", retry + [answer, user("Say F")])
