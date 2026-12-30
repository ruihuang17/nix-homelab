"""Expand AtomicChat's Q4_1 embedding blocks to Q5_1 without requantizing."""
import struct
import sys
from pathlib import Path

import numpy as np
from gguf_reader import GGUFFile

source, target = map(Path, sys.argv[1:])
gguf = GGUFFile(source)
tensor = next(t for t in gguf.tensors if t.name == "per_layer_token_embd.weight")
if tensor.type_name != "Q4_1" or len(tensor.shape) != 2 or tensor.shape[0] % 32:
    raise ValueError(f"Unexpected embedding tensor: {tensor}")
name = tensor.name.encode()
header = b"GGUF" + struct.pack("<IQQQ", 3, 1, 0, len(name)) + name
header += struct.pack("<IQQIQ", 2, *tensor.shape, 7, 0)
header += bytes(-len(header) % 32)
temp = target.with_suffix(".part")
with source.open("rb") as src, temp.open("wb") as dst:
    dst.write(header)
    src.seek(gguf.data_start + tensor.offset)
    remaining = tensor.elements // 32
    while remaining:
        n = min(remaining, 1 << 20)
        block = np.frombuffer(src.read(n * 20), dtype=np.uint8).reshape(n, 20)
        # Same half-precision scale, minimum and nibbles. All fifth bits are zero.
        out = np.zeros((n, 24), dtype=np.uint8)
        out[:, :4] = block[:, :4]
        out[:, 8:] = block[:, 4:]
        dst.write(out)
        remaining -= n
check = GGUFFile(temp)
if temp.stat().st_size != check.data_start + check.tensors[0].expected_bytes():
    raise ValueError("Invalid Q5_1 output size")
temp.replace(target)
