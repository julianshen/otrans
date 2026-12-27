#!/bin/bash
# Optional developer tool. Model export is separate from building and running OTrans.
set -euo pipefail
cd "$(dirname "$0")/../.."
root="${OTRANS_SOURCE:-$HOME/Library/Application Support/OTrans/MangaOCR-v1}"
export OTRANS_SOURCE="$root" TRANSFORMERS_OFFLINE=1 HF_HUB_OFFLINE=1 HF_HUB_DISABLE_TELEMETRY=1
export PYTHONDONTWRITEBYTECODE=1
test -d "$root/model"
( cd "$root"
verify() {
    printf '%s  %s\n' "$1" "$2" | shasum -a 256 --check --status
}
while read -r digest name; do
    verify "$digest" "model/$name"
done <<'MODELS'
8c0e395de8fa699daaac21aee33a4ba9bd1309cfbff03147813d2a025f39f349 config.json
af4eb4d79cf61b47010fc0bc9352ee967579c417423b4917188d809b7e048948 preprocessor_config.json
303df45a03609e4ead04bc3dc1536d0ab19b5358db685b6f3da123d05ec200e3 special_tokens_map.json
d775ad1deac162dc56b84e9b8638f95ed8a1f263d0f56f4f40834e26e205e266 tokenizer_config.json
344fbb6b8bf18c57839e924e2c9365434697e0227fac00b88bb4899b78aa594d vocab.txt
c63e0bb5b3ff798c5991de18a8e0956c7ee6d1563aca6729029815eda6f5c2eb pytorch_model.bin
MODELS
verify 1a86ace74961413cbd650002e7bb4dcec4980ffa21b2f19b86933372071d718f detector.onnx
)
work="${OTRANS_WORK:-$(mktemp -d "${TMPDIR:-/tmp}/otrans-coreml.XXXXXX")}"
python="${PYTHON:-python3}"
"$python" scripts/coreml/convert.py "$work" detector fp32
"$python" scripts/coreml/convert.py "$work" ocr
mkdir -p "$work/MangaOCR"
for name in Detector Encoder Step; do
    xcrun coremlcompiler compile "$work/$name.mlpackage" "$work/MangaOCR"
done
cp "$work/vocab.txt" "$work/MangaOCR/"
echo "Compiled models available in $work/MangaOCR"
