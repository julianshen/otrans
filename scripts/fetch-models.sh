#!/bin/bash
# Download only from upstream. Python is confined to the optional Core ML export.
set -euo pipefail
cd "$(dirname "$0")/.."
root="${OTRANS_MODELS_DIR:-$PWD/Models}"
mode=all
scene=no
for arg in "$@"; do
    case "$arg" in
        --install) root="$HOME/Library/Application Support/OTrans/Models" ;;
        --mlx-only) mode=mlx ;;
        --ocr-only) mode=ocr ;;
        --with-scene) scene=yes ;;
        *) echo "Usage: $0 [--install] [--mlx-only | --ocr-only] [--with-scene]" >&2; exit 2 ;;
    esac
done
if [[ $mode == mlx && $scene == yes ]]; then exit 2; fi
mkdir -p "$root"
root="$(cd "$root" && pwd)"
lock="$root/.setup-lock"
mkdir "$lock" || { echo "Check for another installer or stale lock: $lock" >&2; exit 1; }
work=""
cleanup() {
    if [[ -n "$work" ]]; then rm -rf "$work"; fi
    rmdir "$lock"
}
trap cleanup EXIT
if [[ $mode != ocr ]]; then OTRANS_MODELS_DIR="$root" ./scripts/fetch-hy-mlx.sh; fi
if [[ $mode == mlx ]]; then exit 0; fi

dest="$root/MangaOCR"
# Do not merge fragments of an interrupted or incompatible export.
check_group() {
    local n=0 name file
    for name in "$@"; do
        file="$dest/$name"
        if [[ -e "$file" ]]; then
            if [[ $name == *.mlmodelc ]]; then file="$file/coremldata.bin"; fi
            [[ -s "$file" ]] || { echo "Incomplete: $file" >&2; exit 1; }
            n=$((n+1))
        fi
    done
    if ((n > 0 && n < $#)); then echo "Partial model set in $dest. Move it aside and retry." >&2; exit 1; fi
    [[ $n == "$#" ]]
}
fetch() {
    echo "Downloading ${1##*/}"
    curl --proto '=https' --proto-redir '=https' -fsSL --retry 3 "$1" -o "$2"
}
prepare() {
    if ! command -v uv >/dev/null || ! xcrun --find coremlcompiler >/dev/null; then
        echo "Core ML export requires uv and Xcode (see README.md)." >&2
        exit 1
    fi
    if [[ -z "$work" ]]; then work="$(mktemp -d "$root/.export.XXXXXX")"; fi
    export OTRANS_WORK="$work/$1"
    mkdir -p "$OTRANS_WORK" "$dest"
}
convert() {
    local script="$1"
    shift
    uv run --no-project --isolated --python 3.12 --with "$1" bash "$script" "${@:2}"
}
publish() {
    local from="$1" name
    shift
    for name in "$@"; do
        if [[ "$name" == *.mlmodelc ]]; then test -s "$from/$name/coremldata.bin"; else test -s "$from/$name"; fi
    done
    for name in "$@"; do mv "$from/$name" "$dest/"; done
}
base=(Detector.mlmodelc Encoder.mlmodelc Step.mlmodelc vocab.txt)
if ! check_group "${base[@]}"; then
    prepare manga
    export OTRANS_SOURCE="$work/upstream"
    mkdir -p "$OTRANS_SOURCE/model"
    fetch https://github.com/zyddnys/manga-image-translator/releases/download/beta-0.3/comictextdetector.pt.onnx "$OTRANS_SOURCE/detector.onnx"
    url=https://huggingface.co/kha-white/manga-ocr-base/resolve/aa6573bd10b0d446cbf622e29c3e084914df9741
    for file in config.json preprocessor_config.json special_tokens_map.json tokenizer_config.json vocab.txt pytorch_model.bin; do
        fetch "$url/$file" "$OTRANS_SOURCE/model/$file"
    done
    convert scripts/coreml/export.sh 'torch==2.8.0,transformers==4.57.6,coremltools==9.0,onnx==1.18.0,onnxruntime==1.23.2,numpy==2.2.6,pillow'
    publish "$OTRANS_WORK/MangaOCR" "${base[@]}"
fi
if ! check_group PaddleSmall.mlmodelc paddle.json; then
    prepare paddle
    url=https://huggingface.co/PaddlePaddle/PP-OCRv6_small_rec_safetensors/resolve/fe049fb103f57443fe8840c54ed06b702f3c1de5
    for file in config.json preprocessor_config.json model.safetensors; do
        fetch "$url/$file" "$OTRANS_WORK/$file"
    done
    convert scripts/coreml/export-paddle.sh 'torch==2.9.1,transformers==5.27.1,coremltools==9.0,numpy==2.3.5,safetensors==0.8.0,pillow==13.0.0' "$OTRANS_WORK"
    publish "$OTRANS_WORK" PaddleSmall.mlmodelc paddle.json
fi
if [[ $scene == yes ]] && ! check_group Scene.mlmodelc Link.mlmodelc; then
    prepare scene
    convert scripts/coreml/export-scene.sh 'torch==2.8.0,torchvision==0.23.0,transformers==4.40.2,timm==0.9.16,coremltools==9.0,numpy==2.2.6,ultralytics==8.3.235,safetensors==0.8.0'
    publish "$OTRANS_WORK/compiled" Scene.mlmodelc Link.mlmodelc
fi
echo "Ready: $dest"
