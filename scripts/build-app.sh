#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product OTrans
bin="$(swift build -c release --show-bin-path)"
dest="${OTRANS_APP_DEST:-$PWD/dist/OTrans.app}"
mkdir -p "$(dirname "$dest")"
stage="$(mktemp -d "$PWD/.build/package.XXXXXX")"
app="$stage/OTrans.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
# Distribution builds must not inherit weights from the developer checkout.
if [[ ${OTRANS_EXTERNAL_MODELS:-0} != 1 ]]; then
    if [[ -d Models/MangaOCR ]]; then
        ocr="$app/Contents/Resources/MangaOCR"
        mkdir -p "$ocr"
        for name in Detector Encoder Step; do
            test -s "Models/MangaOCR/$name.mlmodelc/coremldata.bin"
            cp -R "Models/MangaOCR/$name.mlmodelc" "$ocr/"
        done
        install -m 644 Models/MangaOCR/vocab.txt "$ocr/"
        if [[ -s Models/MangaOCR/Scene.mlmodelc/coremldata.bin && -s Models/MangaOCR/Link.mlmodelc/coremldata.bin ]]; then
            cp -R Models/MangaOCR/{Scene,Link}.mlmodelc "$ocr/"
        fi
        if [[ -s Models/MangaOCR/PaddleSmall.mlmodelc/coremldata.bin && -s Models/MangaOCR/paddle.json ]]; then
            cp -R Models/MangaOCR/PaddleSmall.mlmodelc "$ocr/"
            install -m 644 Models/MangaOCR/paddle.json "$ocr/"
        fi
    fi
    if [[ ${OTRANS_INCLUDE_OGKALU:-0} == 1 ]]; then
        test -s Models/Experimental/Ogkalu.mlmodelc/coremldata.bin
        mkdir -p "$app/Contents/Resources/Experimental"
        cp -R Models/Experimental/Ogkalu.mlmodelc "$app/Contents/Resources/Experimental/"
    fi
    manifest="$PWD/scripts/hy-mlx.sha256"
    weights="Models/Hy-MT3-1.8B-4bit"
    if [[ -d "$weights" ]]; then
        (cd "$weights"; shasum -a 256 -c "$manifest")
        mkdir -p "$app/Contents/Resources/Hy-MT3-1.8B-4bit"
        while read -r hash name; do
            install -m 644 "$weights/$name" "$app/Contents/Resources/Hy-MT3-1.8B-4bit/"
        done < "$manifest"
    else
        echo "MLX weights absent. Run scripts/fetch-hy-mlx.sh to enable MLX." >&2
    fi
fi
test -s "$bin/mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib"
for resource in "$bin"/{mlx-swift_Cmlx,swift-crypto_Crypto,swift-transformers_Hub}.bundle; do
    cp -R "$resource" "$app/Contents/Resources/"
done
install -m 755 "$bin/OTrans" "$app/Contents/MacOS/OTrans"
install -m 644 Info.plist "$app/Contents/Info.plist"
mkdir "$stage/OTrans.iconset"
swift scripts/app-icon.swift "$stage/OTrans.iconset"
iconutil -c icns "$stage/OTrans.iconset" -o "$app/Contents/Resources/OTrans.icns"
if [[ ${OTRANS_EXTERNAL_MODELS:-0} == 1 ]]; then
    strip -S "$app/Contents/MacOS/OTrans"
fi
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign "${CODE_SIGN_IDENTITY:--}" "$app"
codesign --verify --strict "$app"
if [[ -e "$dest" ]]; then mv "$dest" "$stage/previous.app"; fi
if ! mv "$app" "$dest"; then
    if [[ -d "$stage/previous.app" ]]; then mv "$stage/previous.app" "$dest"; fi
    exit 1
fi
echo "$dest"
