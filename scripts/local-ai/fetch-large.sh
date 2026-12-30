#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
cd "$HOME/.local/share/strata-q4"
fetch() {
  local file=$1 hash=$2 url=$3
  mkdir -p "$(dirname "$file")"
  if [[ -f $file ]] && echo "$hash  $file" | sha256sum -c --status; then return; fi
  curl -fL --retry 5 -C - -o "$file.part" "$url"
  if ! echo "$hash  $file.part" | sha256sum -c -; then
    rm -f "$file.part"
    exit 1
  fi
  mv "$file.part" "$file"
}
nemo=https://huggingface.co/strata-engine/NemoChonk-Nano-95B-A7B-Preview-Strata/resolve/d0bfcb0caf0f74feb6537c84bc82a1efff98fb36
coder=https://huggingface.co/ISTA-DASLab/Qwen3.8-Flash-Next-GSQ-RCO-Coder-GGUF/resolve/9f47b00b7e93105076cd26ec6bb67c5c2db96d04/IQ1_M
release=https://github.com/Niko1221/Strata/releases/download/v0.2.45
case ${1:-all} in
  qwen4)
    q4=https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF/resolve/3260a77d6f04ad2a5b227b1915b6a1d148140fad/UD-Q4_K_S
    base=Qwen4-35B-A3B-UD-Q4_K_S
    fetch "../qwen4/$base-00001-of-00002.gguf" abc32169ddeeec56f2a246a9372d2456ffe03073b5ef0fd901a9f38fe77f3080 "$q4/$base-00001-of-00002.gguf"
    fetch "../qwen4/$base-00002-of-00002.gguf" 419b93856e79a6f2338160d98d3b6b75042c57786af92c3010405b7b808dc4b4 "$q4/$base-00002-of-00002.gguf"
    atomic=https://huggingface.co/AtomicChat/Qwen4-35B-A3B-Uncensored-GGUF/resolve/15a106ab34b68be0f4198355b9292c4d92fa9a3b
    base=Qwen4-35B-A3B-Uncensored-AD-IQ4_XS
    fetch "../qwen4/$base-00001-of-00002.gguf" 75b95aff33b71cbe5d90eb971aa3e98864f77eb46bb27321ff096f10f5f51135 "$atomic/$base-00001-of-00002.gguf"
    fetch "../qwen4/$base-00002-of-00002.gguf" e9fc67c0527a3c4f3e38f58da39378a276bd32f9b4583968964c75e45ac0b1f4 "$atomic/$base-00002-of-00002.gguf"
    ;;
  tokenizer)
    fetch nemo/tokenizer/chat_template.jinja e4e23e1b23855c04f60e1b70371cf91e6d1f925e7e720b816a5df4ec5bcbf093 "$nemo/tokenizer/chat_template.jinja"
    fetch nemo/tokenizer/generation_config.json cb53cc295b30798eca63e152db641fd89ef51bc06908fb1d99327d1a90998906 "$nemo/tokenizer/generation_config.json"
    fetch nemo/tokenizer/tokenizer_config.json 2d171e0b4de9e8064a80bd6a4e3b50e419d32dff0bc2b1a84581bfda941e9347 "$nemo/tokenizer/tokenizer_config.json"
    fetch nemo/tokenizer/config.json 3fd9a94bfee93cfed66adb442b2913a5d5e63e38f86b3abd17476aa395ce4ef6 "$nemo/tokenizer/config.json"
    fetch nemo/tokenizer/params.json 71eac6d54e6636845b090254b840e7950992e0be5ff4a0fe0ef5e8fa03b4a297 "$nemo/tokenizer/params.json"
    ;;
  nemo)
    fetch nemo/Compact.strata 27d479070590101277acbeed0efdc0c525b0ee06bbc5b14d464e208560a60812 "$nemo/NemoChonk-Nano-95B-A7B-Compact.strata"
    fetch nemo/DMTP5.strata af6e03223b72cf7533fee38bd378751f35c94bb081b6051ea75d68ab227aa86a "$nemo/NemoChonk-Nano-95B-A7B-DMTP5.strata"
    fetch nemo/tokenizer/tekken.json 27aeaa4a09f008272de4fb4636d39e11822ac0fe6b6c7431344a191d8f1bb70c "$nemo/tokenizer/tekken.json"
    fetch nemo/tokenizer/tokenizer.json d1a79d6979bfe8037c6ef5cb42812ce9e0740261cdcdcd3e42e6e0d7d81547e3 "$nemo/tokenizer/tokenizer.json"
    ;;
  coder)
    base=Qwen3.8-Flash-Next-GSQ-RCO-IQ1_M
    fetch "coder/$base-00001-of-00002.gguf" bfa3644db4adfff072fc946c20994f2909d2cf89879d83f80a4c811d4016c211 "$coder/$base-00001-of-00002.gguf"
    fetch "coder/$base-00002-of-00002.gguf" 316b46f3a2dbd68c900f43136ab9449f9dcc3725dfd8c794847c204bc161e113 "$coder/$base-00002-of-00002.gguf"
    ;;
  engines)
    fetch engine.tar.gz b05784a8328cbe0921af430a30e5d5912e0f54877ea9f1feff153fc577f57fce "$release/strata-q4-lite-0.1.97-linux-x86_64-cuda-cuda13.tar.gz"
    fetch coder/engine.tar.gz 691f44f108405abf2a4bfeec713cb62475ba2f7abbc8d8a4c4ddabcacb98bdc7 "$release/strata-engine-0.1.97-linux-x86_64-cuda-cuda13.tar.gz"
    fetch nemo/engine.tar.gz 94b15d05d6edc456c8066e2eaf91e941ebfd18efd579cfd07f9d268bbd9dc52c "$release/strata-nemochonk-0.1.97-linux-x86_64-cuda-cuda13.tar.gz"
    for dir in . coder nemo; do
      if [[ -x "$dir/engine/strata" || -x "$dir/engine/strata-nemochonk" ]]; then continue; fi
      mkdir -p "$dir/engine"
      tar xzf "$dir/engine.tar.gz" -C "$dir/engine"
    done
    ;;
  all)
    for part in engines qwen4 coder nemo tokenizer; do bash "$here/fetch-large.sh" "$part"; done
    ;;
  *) echo "Unknown download group: $1" >&2; exit 2 ;;
esac
