{ data }:
let
  # OpenCode and the engines must agree on model IDs and context lengths.
  models = (builtins.fromJSON (builtins.readFile ./opencode.json)).providers.pomelo.models;
  # CPU readers leave the 4080's VRAM to the expert cache.
  reader = exe: mmproj: model: {
    exe = "${exe}/strata-vision";
    inherit mmproj model;
    gpu = false;
    max_tokens = 1024;
    threads = 8;
  };
  qwen4 = prefix: ple: mmproj: ctx: {
    arch = "qwen4exp_q4_lite";
    exe = "engine/strata";
    tokenizer = "${prefix}pack40/tokenizer";
    reasoning_effort = "off";
    # Retain the history before a short final message, including edited retries.
    env.STRATA_CACHE_MESSAGE_BOUNDARY = "1";
    vision = reader "engine" mmproj "${prefix}trunk.gguf";
    args = [
      "--pack"
      "${prefix}pack40"
      "--native"
      "${prefix}trunk.gguf"
      "--native-dense-gguf"
      "${prefix}trunk.gguf"
      "--ple-gguf"
      ple
      "--expert-profile"
      "expert-profile.bin"
      "--mtp"
      "${prefix}mtp"
      "--spec"
      "4"
      "--spec-min-p"
      "0.5"
      # Expert weights only. Long prompts and the vision reader use additional RAM.
      "--resident-budget-gib"
      "10"
      "--expert-cache"
      "auto"
      "--max-context"
      ctx
      "--kv"
      "int8"
      "--prefill"
      "auto"
      "--vram-reserve-mib"
      "1024"
    ];
  };
  profiles = {
    # The vision probe runs from the engine directory, so it needs absolute paths.
    inkling-2-mini-sq-15 = ctx: {
      arch = "inkling2_loop";
      exe = "inkling/engine/strata-inkling";
      tokenizer = "inkling/tokenizer";
      parallel = 1;
      reasoning_effort = "off";
      drafting = "off";
      slot_cache_mib = 0;
      conversation_cache_gb = 0;
      args = [
        "--native"
        "${data}/inkling/Inkling-2-Mini-SQ-15.strata"
        "--vision"
        "${data}/inkling/Inkling-2-Mini-Vision-v2.strata"
        "--vision-reader"
        "cpu"
        "--max-context"
        ctx
        "--vram-reserve-mib"
        "1280"
        "--kv"
        "fp8"
      ];
    };
    "muse-glimmer-1.5-30b-uncensored" = ctx: {
      arch = "muse-glimmer";
      exe = "glimmer/engine/strata-glimmer";
      tokenizer = "glimmer/tokenizer";
      parallel = 1;
      reasoning_effort = "off";
      args = [
        "--model"
        "${data}/glimmer/Muse-Glimmer-1.5-30B-Uncensored-RCO-10650M-IQ3_S_RCO.gguf"
        "--mmproj"
        "${data}/glimmer/mmproj-Muse-Glimmer-1.5-30B-Q8_0.gguf"
        "--vision-mode"
        "cpu"
        "--capacity"
        ctx
        "--kv"
        "q8_0"
        "--kv-swa"
        "q8_0"
        "--draft"
        "${data}/glimmer/dflash-Muse-Glimmer-1.5-30B-Q4_0.gguf"
        "--draft-k"
        "7"
      ];
    };
    qwen4-35b-a3b =
      qwen4 "" "../qwen4/Qwen4-35B-A3B-UD-Q4_K_S-00002-of-00002.gguf"
        "vision/qwen4-mmproj-BF16.gguf";
    qwen4-35b-a3b-uncensored = qwen4 "atomic-" "atomic-ple.gguf" "vision/atomic-mmproj-BF16.gguf";
  };
in
assert builtins.attrNames profiles == builtins.attrNames models;
builtins.mapAttrs (
  id: profile:
  profile (toString models.${id}.limit.context)
  // {
    model_name = id;
    backend = "cuda";
    gpu = [ 0 ];
    cwd = ".";
  }
) profiles
