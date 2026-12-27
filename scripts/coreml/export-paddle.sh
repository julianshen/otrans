#!/bin/bash
# Offline build. Supply the three files from the pinned official snapshot.
set -euo pipefail
src="$(cd "$(dirname "$0")" && pwd)"
source_dir="${1:?Pass the directory containing config.json, preprocessor_config.json and model.safetensors}"
out="${OTRANS_WORK:-$(mktemp -d "${TMPDIR:-/tmp}/otrans-paddle.XXXXXX")}"
export HF_HUB_OFFLINE=1 HF_HUB_DISABLE_TELEMETRY=1 PYTHONDONTWRITEBYTECODE=1
"${PYTHON:-python3}" "$src/paddle.py" "$source_dir" "$out"
xcrun coremlcompiler compile "$out/PaddleSmall.mlpackage" "$out"
echo "Copy $out/PaddleSmall.mlmodelc and $out/paddle.json to Models/MangaOCR/."
