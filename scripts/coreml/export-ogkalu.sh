#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ -e Models/Experimental/Ogkalu.mlmodelc ]]; then
    echo "Already installed: Models/Experimental/Ogkalu.mlmodelc"
    exit 0
fi
mkdir -p .build
work="$(mktemp -d "$PWD/.build/ogkalu.XXXXXX")"
trap 'rm -rf "$work"' EXIT
src="${OTRANS_OGKALU_SOURCE:-$work}"
if [[ "$src" == "$work" ]]; then
    rev=16e8a622f91fabc6b5b65c96d32d1183f8843546
    for file in config.json preprocessor_config.json model.safetensors; do
        curl --proto '=https' --proto-redir '=https' -fsSL --retry 3 \
          "https://huggingface.co/ogkalu/comic-text-and-bubble-detector/resolve/$rev/$file" -o "$src/$file"
    done
fi
export HF_HUB_OFFLINE=1 HF_HUB_DISABLE_TELEMETRY=1 PYTHONDONTWRITEBYTECODE=1
uv run --no-project --isolated --python 3.12 --with 'torch==2.8.0,transformers==4.57.6,torchvision==0.23.0,coremltools==9.0,numpy==2.2.6,safetensors==0.8.0,pillow' python scripts/coreml/ogkalu.py "$src" "$work"
xcrun coremlcompiler compile "$work/Ogkalu.mlpackage" "$work"
mkdir -p Models/Experimental
test ! -e Models/Experimental/Ogkalu.mlmodelc
mv "$work/Ogkalu.mlmodelc" Models/Experimental/
