let
  # OpenCode and the engines must agree on model IDs and context lengths.
  models = (builtins.fromJSON (builtins.readFile ./opencode.json)).providers.pomelo.models;
  qwen4 = prefix: ple: {
    arch = "qwen4exp_q4_lite";
    exe = "engine/strata";
    tokenizer = "${prefix}pack40/tokenizer";
    reasoning_effort = "off";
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
      "2"
      "--spec-min-p"
      "0.5"
    ];
  };
  coder = "coder/Qwen3.8-Flash-Next-GSQ-RCO-IQ1_M";
  nemo = "nemo/NemoChonk-Nano-95B-A7B";
  profiles = {
    qwen4-35b-a3b = qwen4 "" "../qwen4/Qwen4-35B-A3B-UD-Q4_K_S-00002-of-00002.gguf";
    qwen4-35b-a3b-uncensored = qwen4 "atomic-" "atomic-ple.gguf";
    "qwen3.8-flash-next-coder" = {
      family = "coder";
      exe = "coder/engine/strata";
      tokenizer = "coder/pack/tokenizer";
      mtp = false;
      drafting = "off";
      args = [
        "--pack"
        "coder/pack"
        "--native"
        "${coder}-00001-of-00002.gguf"
        "--ple-gguf"
        "${coder}-00002-of-00002.gguf"
        "--expert-profile"
        "src/terminal/data/expert-profile-coder.bin"
        "--resident-budget-gib"
        "10"
      ];
    };
    nemochonk-compact = {
      family = "nemochonk";
      arch = "nemochonk";
      exe = "nemo/engine/strata-nemochonk";
      tokenizer = "nemo/tokenizer-serve";
      reasoning_effort = "none";
      drafting = "off";
      nemochonk_dmtp5 = "${nemo}-DMTP5.strata";
      args = [
        "--model"
        "${nemo}-Compact.strata"
        "--dmtp5"
        "${nemo}-DMTP5.strata"
        "--ram-gib"
        "10"
        "--vram-gib"
        "13"
      ];
    };
  };
in
assert builtins.attrNames profiles == builtins.attrNames models;
builtins.mapAttrs (
  id: profile:
  let
    ctx = toString models.${id}.limit.context;
  in
  profile
  // {
    model_name = id;
    backend = "cuda";
    gpu = [ 0 ];
    cwd = ".";
    args =
      profile.args
      ++ (
        if profile.family or "" == "nemochonk" then
          [
            "--ctx"
            ctx
          ]
        else
          [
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
          ]
      );
  }
) profiles
