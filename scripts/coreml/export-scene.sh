#!/bin/bash
# Run with the conversion environment active. Only public model files are fetched.
set -euo pipefail
src="$(cd "$(dirname "$0")" && pwd)"
work="${OTRANS_WORK:-$(mktemp -d "${TMPDIR:-/tmp}/otrans-scene.XXXXXX")}"
echo "Working directory: $work"
cd "$work"
scene="https://huggingface.co/anonimkaq4/manga-page-element-segmentation/resolve/31ae4cc62337c28e8ab748030e5aaee41e05999f/snapshots/yolo11m_1024_synthetic_mangaseg"
magi="https://huggingface.co/ragavsachdeva/magi/resolve/15ad498ad45093ad3b833d625728220c6309ad99"
curl --proto '=https' --proto-redir '=https' -fsSL --retry 3 "$scene/best.safetensors" -o best.safetensors
curl --proto '=https' --proto-redir '=https' -fsSL --retry 3 "$magi/config.json" -o config.json
curl --proto '=https' --proto-redir '=https' -fsSL --retry 3 --max-filesize 500000 --range 0-499999 "$magi/model.safetensors" -o header
for range in 173456-703903 3328420-3331503 346526128-520533179 2062105788-2063157439; do
    curl --proto '=https' --proto-redir '=https' -fsSL --retry 3 --max-filesize 175000000 --range "$range" "$magi/model.safetensors" -o "$range"
done
shasum -a 256 -c "$src/link.sha"
export HF_HUB_OFFLINE=1 TRANSFORMERS_OFFLINE=1 YOLO_OFFLINE=true YOLO_CONFIG_DIR="$work" MPLCONFIGDIR="$work"
python3 "$src/scene.py"
python3 "$src/link.py"
mkdir -p compiled
for name in Scene Link; do
    xcrun coremlcompiler compile "$name.mlpackage" compiled
done
echo "Compiled models available in $work/compiled"
