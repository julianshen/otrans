#!/bin/bash
# Explicit setup only. The app never invokes this script.
set -euo pipefail
cd "$(dirname "$0")/.."
rev=4c409dc781de38d5d869dd5048d0590340bb0d7d
manifest="$PWD/scripts/hy-mlx.sha256"
root="${OTRANS_MODELS_DIR:-$PWD/Models}"
dir="$root/Hy-MT3-1.8B-4bit"
mkdir -p "$root"
if [[ -d "$dir" ]]; then
    (cd "$dir"; shasum -a 256 -c "$manifest")
    exit
fi
stage="$(mktemp -d "$root/.hy-mlx.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
while read -r hash name; do
    echo "Hy-MT3  $name"
    curl --proto '=https' --proto-redir '=https' -fsSL --retry 3 \
        "https://huggingface.co/illitan/Hy-MT3-1.8B-4bit/resolve/$rev/$name" -o "$stage/$name"
done < "$manifest"
(cd "$stage"; shasum -a 256 -c "$manifest")
mv "$stage" "$dir"
