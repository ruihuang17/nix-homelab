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
  vision)
    fetch vision/qwen4-mmproj-BF16.gguf db3ccef727493272bd338ca87a3e186caaf5fe442118de1c561f7e07ac15a70e https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF/resolve/3260a77d6f04ad2a5b227b1915b6a1d148140fad/mmproj-BF16.gguf
    fetch vision/atomic-mmproj-BF16.gguf 50f12922161be273b5c369663863f9e6f9d64023eaabc367905154fa5a8a7ae1 https://huggingface.co/AtomicChat/Qwen4-35B-A3B-Uncensored-GGUF/resolve/15a106ab34b68be0f4198355b9292c4d92fa9a3b/mmproj-Qwen4-35B-A3B-BF16.gguf
    ;;
  glimmer)
    g=https://huggingface.co/AtomicChat/Muse-Glimmer-1.5-30B-Uncensored-GGUF/resolve/e7a89419e5ef0e888720dd2eca9c7e76fdbfb9a2
    fetch glimmer/Muse-Glimmer-1.5-30B-Uncensored-RCO-10650M-IQ3_S_RCO.gguf 4f6695bf45e374ca2115ba8c8c2989314474f6d72f16bd2af273a53f2ddf69f8 "$g/Muse-Glimmer-1.5-30B-Uncensored-RCO-10650M-IQ3_S_RCO.gguf"
    fetch glimmer/dflash-Muse-Glimmer-1.5-30B-Q4_0.gguf ade49be1cfe1eb9c697431ebd0c86533529207ce19bebc8b98d1ecabe755611a "$g/dflash-Muse-Glimmer-1.5-30B-Q4_0.gguf"
    # Strata's CPU picture reader takes Q8_0; it is 1.8 GB smaller than AtomicChat's F16.
    fetch glimmer/mmproj-Muse-Glimmer-1.5-30B-Q8_0.gguf c4710bf65bd1434e801932207a8912944b0b00153c748949fd76b266f7e5eb48 https://huggingface.co/unsloth/Muse-Glimmer-1.5-30B-GGUF/resolve/3fd47b689ebdc2e160b537717cae869a85e1811a/mmproj-Muse-Glimmer-1.5-30B-Q8_0.gguf
    fetch glimmer/engine.tar.gz 139f6f2052eb0b86a5d89669f95ce495464c48ad37695710e20940bf346a17ec "$release/strata-glimmer-0.1.97-linux-x86_64-cuda-cuda13.tar.gz"
    if [[ ! -x glimmer/engine/strata-glimmer ]]; then
      mkdir -p glimmer/engine
      tar xzf glimmer/engine.tar.gz -C glimmer/engine
    fi
    ;;
  inkling)
    i=https://huggingface.co/strata-engine/Inkling-2-Mini-Strata/resolve/5623ceb47d7a01db827460ce1c23e7818a75661b
    fetch inkling/Inkling-2-Mini-SQ-15.strata 2ea32eed533afba257e2cbee7b073dc2c3da80fe55d1d2d794779b5498e30737 "$i/Inkling-2-Mini-SQ-15.strata"
    fetch inkling/Inkling-2-Mini-Vision-v2.strata 34a176505276729b58744fc9ee40a5005bbff9a590d8e1f7dbe82baf33ef07d5 "$i/Inkling-2-Mini-Vision-v2.strata"
    fetch inkling/tokenizer.json 7f332727f9a3f093dd452a39cc978e6757627e5dad1b0673aa4e75174f236dd6 "$i/tokenizer.json"
    # The Inkling engine is last published in release v0.2.33.
    fetch inkling/engine.tar.gz d2122af7192c21bc59660f2582f84bfb0232dca13b22f5d19103661e88e54e3a https://github.com/Niko1221/Strata/releases/download/v0.2.33/strata-inkling-0.1.83-linux-x86_64-cuda-cuda13.tar.gz
    if [[ ! -x inkling/engine/strata-inkling ]]; then
      mkdir -p inkling/engine
      tar xzf inkling/engine.tar.gz -C inkling/engine
    fi
    ;;
  engines)
    fetch engine.tar.gz b05784a8328cbe0921af430a30e5d5912e0f54877ea9f1feff153fc577f57fce "$release/strata-q4-lite-0.1.97-linux-x86_64-cuda-cuda13.tar.gz"
    if [[ ! -x engine/strata ]]; then
      mkdir -p engine
      tar xzf engine.tar.gz -C engine
    fi
    ;;
  all)
    for part in engines qwen4 vision glimmer inkling; do bash "$here/fetch-large.sh" "$part"; done
    ;;
  *) echo "Unknown download group: $1" >&2; exit 2 ;;
esac
