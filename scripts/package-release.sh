#!/bin/bash
# Run in a clean checkout under /private/tmp. No personal signing identity or models.
set -euo pipefail
cd "$(dirname "$0")/.."
version="$(plutil -extract CFBundleShortVersionString raw Info.plist)"
name="OTrans-$version-macos-arm64"
mkdir -p dist
stage="$(mktemp -d "$PWD/dist/package.XXXXXX")"
root="$stage/$name"
app="$root/OTrans.app"
export COPYFILE_DISABLE=1
CODE_SIGN_IDENTITY=- OTRANS_EXTERNAL_MODELS=1 OTRANS_APP_DEST="$app" ./scripts/build-app.sh
[[ "$(lipo -archs "$app/Contents/MacOS/OTrans")" == arm64 ]]
cp README.md MODEL-LICENSES.md Install-MLX.command "$root/"
mkdir -p "$root/scripts/coreml" "$root/ThirdParty"
cp scripts/{fetch-hy-mlx.sh,fetch-models.sh,hy-mlx.sha256} "$root/scripts/"
cp scripts/coreml/{README.md,*.py,*.sh,link.sha} "$root/scripts/coreml/"
for file in .build/checkouts/*/{LICENSE*,NOTICE*} .build/checkouts/mlx-swift/Source/Cmlx/*/LICENSE* \
    .build/checkouts/mlx-swift-lm/Libraries/MLXCXGrammar/xgrammar/LICENSE; do
    [[ -f "$file" ]] || continue
    parent="$(basename "$(dirname "$file")")"
    mkdir -p "$root/ThirdParty/$parent"
    cp "$file" "$root/ThirdParty/$parent/"
done
cp Package.resolved "$root/ThirdParty/"
if find "$root" \( -type l -o -name '*.mlmodelc' -o -name '*.safetensors' -o -name '*.onnx' -o -name '*.bin' -o -name '*.DS_Store' \) -print | grep .; then
    echo "Unexpected release content" >&2
    exit 1
fi
if LC_ALL=C grep -arlF '/Users/' "$root"; then
    echo "User path in release. Build from a clean directory under /private/tmp." >&2
    exit 1
fi
(
    cd "$stage"
    zip -Xqr "$name.zip" "$name"
    ln -s /Applications "$name/Applications"
    hdiutil create -quiet -fs HFS+ -format UDZO -volname "OTrans $version" \
        -srcfolder "$name" "$name.dmg"
    hdiutil verify -quiet "$name.dmg"
    shasum -a 256 "$name.dmg" "$name.zip" > SHA256SUMS
)
mv "$stage/$name.dmg" "$stage/$name.zip" "$stage/SHA256SUMS" dist/
echo "dist/$name.dmg and dist/$name.zip"
