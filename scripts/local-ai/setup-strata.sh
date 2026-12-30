#!/usr/bin/env bash
# Called by setup-local-ai after verifying the downloads.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$HOME/.local/share/strata-q4
env=${QWEN_ENV:?Run setup-local-ai}/bin/qwen-env
mkdir -p "$root"
cd "$root"
rev=d339af10f7739b49ffcf49349250d7aef39a45a3
if [[ ! -d src ]]; then
  git clone --depth 1 --branch v0.2.46 --sparse --filter=blob:none https://github.com/Niko1221/Strata.git src
fi
[[ $(git -C src rev-parse HEAD) == "$rev" ]] || { echo "Unexpected Strata revision" >&2; exit 1; }
git -C src sparse-checkout set terminal/{data,serve,strata_cli,strata_control,tools}
"$env" uv pip install --python /usr/bin/python3.12 --target "$root/runtime" \
  --only-binary :all: -r src/terminal/requirements.txt
tool() {
  "$env" PYTHONPATH="$root/runtime" /usr/bin/python3.12 "src/terminal/tools/$1.py" "${@:2}"
}
prepare() {
  local shard="../qwen4/$1-00001-of-00002.gguf" trunk="${2}trunk.gguf" pack="${2}pack40" mtp="${2}mtp"
  if [[ ! -s "$trunk" ]]; then
    tool qwen4_split_gguf --gguf "$shard" --out "$trunk.part"
    mv "$trunk.part" "$trunk"
  fi
  if [[ ! -s "$pack/tokenizer/vocab.json" || ! -s "$pack/native_experts.txt" ]]; then
    tool iq_pack --gguf "$trunk" --out "$pack" --compat-bf16
  fi
  if [[ ! -s "$mtp/draft_vocab.bin" ]]; then
    tool qwen4_mtp_rt --gguf "$shard" --out "$mtp" --experts native
    cp src/terminal/data/draft_vocab.bin "$mtp/"
  fi
}
prepare Qwen4-35B-A3B-UD-Q4_K_S ""
prepare Qwen4-35B-A3B-Uncensored-AD-IQ4_XS atomic-
if [[ ! -s atomic-ple.gguf ]]; then
  "$env" PYTHONPATH="$root/runtime:$root/src/terminal/tools" /usr/bin/python3.12 \
    "$here/atomic-ple.py" ../qwen4/Qwen4-35B-A3B-Uncensored-AD-IQ4_XS-00002-of-00002.gguf atomic-ple.gguf
fi
if [[ ! -s expert-profile.bin ]]; then
  tool make_profile --no-base --n-layer 40 --n-expert 256 --out expert-profile.bin
fi

# Inkling's pack embeds the template; the BPE vocabulary ships separately.
export_tokenizer() {
  local family=$1 model=$2 out=$1/tokenizer file
  for file in vocab.json merges.txt token_type.json tokenizer.json chat_template.jinja; do
    if [[ ! -s $out/$file ]]; then
      "$env" LD_LIBRARY_PATH="$root/$family/engine:/run/opengl-driver/lib" \
        "$family/engine/strata-$family" --export-tokenizer "$model" "$out"
      if [[ $family == inkling ]]; then
        tool inkling_tokenizer --hf-json inkling/tokenizer.json \
          --template "$out/chat_template.jinja" --out "$out"
      fi
      break
    fi
  done
}
export_tokenizer glimmer glimmer/Muse-Glimmer-1.5-30B-Uncensored-RCO-10650M-IQ3_S_RCO.gguf
export_tokenizer inkling inkling/Inkling-2-Mini-SQ-15.strata
