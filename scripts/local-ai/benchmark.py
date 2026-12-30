#!/usr/bin/env python3
"""Measure streaming decode speed on a local Strata model, loading it on demand."""
import json
import sys
import time
import urllib.request

client = urllib.request.build_opener(urllib.request.ProxyHandler({}))
prompts = [
    "Write a detailed overview of how a Linux filesystem works.",
    "Implement a Python LRU cache with tests and explain the implementation.",
]
for prompt in prompts * 2:
    data = dict(model=sys.argv[1] if len(sys.argv) > 1 else "qwen4-35b-a3b",
                messages=[dict(role="user", content=prompt)],
                temperature=0, max_tokens=256, stream=True,
                chat_template_kwargs=dict(enable_thinking=False),
                stream_options=dict(include_usage=True))
    request = urllib.request.Request("http://127.0.0.1:8000/v1/chat/completions",
        json.dumps(data).encode(), {"Content-Type": "application/json"})
    start = time.monotonic()
    first = tokens = None
    with client.open(request, timeout=120) as response:
        for line in response:
            if not line.startswith(b"data: ") or line.strip() == b"data: [DONE]":
                continue
            chunk = json.loads(line[6:])
            if chunk.get("usage"):
                tokens = chunk["usage"]["completion_tokens"]
            if chunk["choices"]:
                delta = chunk["choices"][0]["delta"]
                if delta.get("content") or delta.get("reasoning_content") or delta.get("reasoning"):
                    last = time.monotonic()
                    first = first or last
    if not first or not tokens or last == first:
        raise RuntimeError("Missing streaming timing or token count")
    rate = (tokens - 1) / (last - first)
    print(f"{prompt[:12]}: {tokens} tokens, first in {first-start:.3f}s, {rate:.1f} tok/s",
          flush=True)
