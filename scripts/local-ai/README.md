# Local Strata models on Pomelo

In OpenCode, select **Pomelo Local** under `/models`. The choice applies to
the current session. All profiles accept text and images and expose tool
calls. Each profile reads images with its own vision file on the CPU.

| Model ID | Weights | Context / max output |
| --- | --- | --- |
| `pomelo/qwen4-35b-a3b` | Unsloth UD-Q4_K_S | 262,144 / 32,768 |
| `pomelo/qwen4-35b-a3b-uncensored` | AtomicChat AD-IQ4_XS | 262,144 / 32,768 |
| `pomelo/inkling-2-mini-sq-15` | SQ-15, drafting off | 131,072 / 4,096 |
| `pomelo/muse-glimmer-1.5-30b-uncensored` | IQ3_S_RCO, DFlash 7 | 262,144 / 4,096 |

Use a fresh session when switching to Inkling from a conversation longer
than 128K. Its cache reuses an exact prompt prefix on follow-ups. Editing
the previous prompt can force a full read even if only its last line changes.
For Glimmer image requests, allow room for thinking (tested with a 512-token
reasoning budget and 768 output tokens).

The Qwen4 profiles each have their own MTP layer and tokenizer.
See [opencode.json](opencode.json) for variant settings.

NemoChonk Nano 95B was tried and removed: it decoded at about 40 tokens/s
and its RAM tiers starved Pomelo's 32 GiB badly enough to freeze the desktop.

## Installation

[Pomelo's NixOS module](../../hosts/pomelo/desktop/local-ai.nix) owns the
`qwen.service` user unit, FHS runtime, router and installer. [profiles.nix](profiles.nix)
generates each engine configuration with the context limit in [opencode.json](opencode.json).
The router build runs its unit tests without model weights or a GPU.
To build just the router and profiles, run
`nix build .#nixosConfigurations.pomelo.config.system.build.local-ai`.

After switching to the NixOS configuration, run `setup-local-ai` as the
desktop user, then `systemctl --user start qwen.service`. The service starts
automatically on subsequent logins. Allow 230 GB of disk space for a fresh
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
- [fetch-large.sh](fetch-large.sh) pins the CUDA engines and model downloads,
  including the Qwen4 vision files in `strata-q4/vision/`. The default `all`
  includes Glimmer and Inkling. [setup-strata.sh](setup-strata.sh) prepares
  their tokenizers under `glimmer/tokenizer/` and `inkling/tokenizer/`.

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

### Diagnosing prompt rereads

```sh
journalctl --user -fu qwen.service -g 'prompt (messages|tokens|stream|no comparison)'
```

The router compares consecutive requests to the loaded model, including
requests from different sessions. `shared=12 first_diff=end->assistant`
means all 12 previous messages were sent unchanged and an assistant message
was appended. `shared=3 first_diff=tool->tool` means the fourth message
changed. `changed` lists changes to tool definitions, tool choice, template
options and reasoning effort. The comparison uses in-memory keyed hashes;
neither hashes nor message contents go into the journal.

For completed streams, `tokens` and `cached` come from Strata's final usage
record. The engine compares rendered tokens, so matching JSON messages
don't guarantee a matching checkpoint. A cancelled stream may have no usage
record. The expert cache percentage measures model weights.

Both Qwen4 profiles set `STRATA_CACHE_MESSAGE_BOUNDARY=1`. Strata can
checkpoint history before a short final message (at least 8,192 prefix
tokens, at most 1,024 tail tokens). This can add work during a fresh
prefill and cannot recover a prefix changed earlier in the conversation.

On an idle server, `benchmark-local-ai-cache qwen4-35b-a3b-uncensored`
tests edits and a disconnect during generation. This replaces the live
prompt. On Pomelo the short edit reused 30,027 of 30,039 tokens with
message-boundary checkpoints (177 ms), versus zero by default (4,358 ms)
or with `--prompt-cache-tail` alone (3,788 ms). This synthetic test does
not reproduce how OpenCode rewrites history after Stop.

### Qwen4 performance

Both Qwen4 profiles use a four-token MTP draft window and a 1024 MiB
VRAM reserve. On Pomelo, three synthetic 79K-context requests with tools
and a 3072-token thinking budget gave median Uncensored decode rates of
170, 159 and 164 tok/s for draft windows 2, 3 and 4 respectively at
temperature 1.0. One window-2 request ended early with a tool call.
Window 4 at temperature 0 reached 170 and 177 tok/s in two sets of three.
For predictable tasks, try `temperature: 0` in the request. For routine
edits, select `low` to cap reasoning at 1024 tokens. Both can change
answer quality. The earlier 200+ tok/s standard Qwen4 code benchmarks
used different prompts, sampling and VRAM settings.

The service leaves system RAM uncapped. Applying `MemoryHigh=16G`
to an already loaded Qwen4 caused severe reclaim stalls on Pomelo. Instead,
each Qwen profile budgets 10 GiB of RAM for the experts the GPU does not hold
(`--resident-budget-gib 10`); the rest are read from the model files. On
Pomelo this kept Qwen4 at 15.7–17.2 GiB in the initial tests. A live
Uncensored session with vision later reached about 21 GiB combined RSS.
Watch `MemAvailable` and `/proc/pressure/memory` as the context grows. Other allocations and
file cache also count. SSD reads can slow down large prompts.

```sh
systemctl --user show qwen.service -p MemoryCurrent -p MemoryHigh -p MemorySwapCurrent
systemctl --user stop qwen.service   # free GPU memory for gaming
systemctl --user start qwen.service
```

For later benchmarking, `benchmark.py` takes the model ID without `pomelo/`.
It sends two short prompts twice, reporting time to first token and generation
speed. The first request can include model loading.
