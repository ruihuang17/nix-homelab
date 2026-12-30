# Local Strata models on Pomelo

In OpenCode, select **Pomelo Local** under `/models`. The choice applies to
the current session. All profiles accept text and expose tool calls.

| Model ID | Weights | Context / max output |
| --- | --- | --- |
| `pomelo/qwen4-35b-a3b` | Unsloth UD-Q4_K_S | 262,144 / 32,768 |
| `pomelo/qwen4-35b-a3b-uncensored` | AtomicChat AD-IQ4_XS | 262,144 / 32,768 |
| `pomelo/qwen3.8-flash-next-coder` | ISTA-DASLab IQ1_M, expert-pruned for code | 131,072 / 32,768 |
| `pomelo/nemochonk-compact` | Mistral NemoChonk Nano 95B-A7B Preview, Strata Compact | 131,072 / 32,768 |

The new profiles start with conservative context sizes. Coder omits the
optional draft layer. NemoChonk uses DMTP5 and offers `off`, `low`, `high`
and `max` reasoning effort. See [opencode.json](opencode.json) for variant
settings. The Qwen4 profiles each have their own MTP layer and tokenizer.

## Installation

[Pomelo's NixOS module](../../hosts/pomelo/desktop/local-ai.nix) owns the
`qwen.service` user unit, FHS runtime, router and installer. [profiles.nix](profiles.nix)
generates each engine configuration with the context limit in [opencode.json](opencode.json).
Building the system does not download model weights or run inference.

After switching to the NixOS configuration, run `setup-local-ai` as the
desktop user, then `systemctl --user start qwen.service`. The service starts
automatically on subsequent logins. Allow 270 GB of disk space for a fresh
installation. To prepare the files before switching, run
`nix run .#nixosConfigurations.pomelo.config.system.build.setup-local-ai`
from the repo root.

OpenCode gets the `pomelo` provider from [opencode.json](opencode.json) through
`homelab.opencode.providers`, written to `/etc/opencode/opencode.json` by
[modules/opencode](../../modules/opencode/default.nix). That file overrides
user config, so remove any hand-copied `providers.pomelo` from
`~/.config/opencode/opencode.jsonc` after switching.

- `~/.local/share/qwen4/` holds the original Qwen4 shards. Keep them:
  standard Qwen4 reads the second shard directly.
- `~/.local/share/strata-q4/` holds the engine packages, Strata source,
  Python dependencies and converted files. [atomic-ple.py](atomic-ple.py) expands
  AtomicChat's Q4_1 embedding blocks to Q5_1 by zeroing the extra bits.
- [fetch-large.sh](fetch-large.sh) pins the CUDA engines and model downloads.

### One-time migration from the user-installed unit

The old `~/.config/systemd/user/qwen.service` overrides the NixOS unit.
After switching, confirm `/etc/systemd/user/qwen.service` exists, wait for
active requests to finish, and move the old unit aside. Existing prepared
models can be reused. The following commands interrupt inference:

```sh
test -f /etc/systemd/user/qwen.service || exit 1
systemctl --user disable --now qwen.service
mv -n ~/.config/systemd/user/qwen.service ~/.config/systemd/user/qwen.service.pre-nix
systemctl --user daemon-reload
systemctl --user show qwen.service -p FragmentPath -p DropInPaths
```

Confirm the fragment comes from NixOS and no old `strata.conf` drop-in
overrides `ExecStart`, then run `systemctl --user start qwen.service`.

## Runtime and memory

[router.py](router.py) accepts chat completions on `http://127.0.0.1:8000/v1`,
plus model listing and health queries. Keep it on loopback; it has no API key.
The router serializes requests, loads the selected engine on demand, and
releases it on a model change or after ten minutes idle.

The service leaves system RAM uncapped. Applying `MemoryHigh=16G`
to an already loaded Qwen4 caused severe reclaim stalls on Pomelo. Both Qwen4
profiles retain their original memory settings. Coder budgets 10 GiB for CPU
experts; NemoChonk budgets 10 GiB for its pinned host tier. Other allocations
and file cache also count. SSD reads can slow down large prompts.

```sh
systemctl --user show qwen.service -p MemoryCurrent -p MemoryHigh -p MemorySwapCurrent
systemctl --user stop qwen.service   # free GPU memory for gaming
systemctl --user start qwen.service
```

For later benchmarking, `benchmark.py` takes the model ID without `pomelo/`.
It sends two short prompts twice, reporting time to first token and generation
speed. The first request can include model loading.

### Deferred tests (manual only)

- Compare Coder and NemoChonk at 131,072, 204,800 and 262,144 tokens.
  Match engine and OpenCode limits for each run. With 32,768 reserved for
  output, allow at most 98,304, 172,032 and 229,376 input tokens respectively,
  including templates, system instructions and tools. Record actual counts.
  Separately try a 200,000-token input at 262,144 capacity on all four models.
- Evaluate the 16 GiB RAM target by adjusting expert budgets at cold start in
  an isolated process. Leave the live service uncapped. On the larger models, vary one memory
  control at a time. Track peak service RAM, swap, reclaim, SSD reads and VRAM.
  Stop if sustained paging makes the desktop unresponsive.
- Repeat identical multi-file coding tasks, retrieval at varied positions,
  streamed tool calls and follow-ups. Check edits against tests, tool arguments,
  retrieval accuracy and premature compaction. Compare median cold startup,
  fresh and cached time to first token, prompt and decode rates, and total time
  to a correct result. Restore the configured defaults after each comparison.
