# OTrans setup, builds and tests

[繁體中文](setup.md) · **English**

[Quick start](../README.en.md) · [How OTrans works](how-otrans-works.en.md)

For Apple Vision and MLX, follow the quick start. This guide covers installation problems, optional models, custom builds and tests.

## Verify your download

Download the installer and `SHA256SUMS` from the [v1.0.0 release](https://github.com/julianshen/otrans/releases/tag/v1.0.0). In Terminal, switch to the folder containing both files. Run the line for the format you downloaded. Expect the filename followed by `OK`. If verification fails, stop and check the download.

```sh
grep '[.]dmg$' SHA256SUMS | shasum -a 256 -c -
grep '[.]zip$' SHA256SUMS | shasum -a 256 -c -
```

## Installation warnings

[Issue #1](https://github.com/julianshen/otrans/issues/1) reports repeated permission prompts while installing the model. The report did not include the exact error. In a separate test on a Mac mini, we downloaded the v1.0.0 DMG in Safari and copied OTrans into Applications successfully. macOS then blocked two files separately, first `Install-MLX.command` on the disk image and then OTrans in Applications. Both alerts said Apple could not verify the file. This happened before the screen recording prompt. Match the message you see to the steps below.

- **macOS warns about the developer or the app.** The v1.0.0 public build is ad hoc signed and has no Apple notarization. Verify the source and checksum, then consult [Apple’s guide to Mac app warnings](https://support.apple.com/en-us/102445). A matching checksum confirms the file matches the release. It does not establish developer identity.
- **Terminal reports `Permission denied`.** Leave the entire disk image mounted, or extract the entire ZIP before launching `Install-MLX.command`. It calls `scripts/fetch-models.sh`, which calls `scripts/fetch-hy-mlx.sh`. From the folder containing the installer, use `ls -l Install-MLX.command scripts/fetch-models.sh scripts/fetch-hy-mlx.sh` to inspect all three. Each ships with execute permissions. The model installer writes to your own Library and should not require `sudo`.
- **OTrans opens but cannot capture the reader.** Check Screen Recording for the copy in Applications, then quit and reopen it. Moving or signing the app again can require fresh permission.

If it still fails, include the macOS version, DMG or ZIP, the first failing filename and the exact error in the issue. Remove usernames and private paths. No book screenshots are needed.

## Install Manga OCR

Review the [model terms and upstream sources (中文)](../MODEL-LICENSES.md). Install the full Xcode app and [uv](https://docs.astral.sh/uv/). Allow several GB for weights, caches and conversion.

Quit OTrans. With the DMG mounted, run `cd "/Volumes/OTrans 1.0.0"` in Terminal. For the ZIP, switch to the extracted folder containing `Install-MLX.command`. Then run the following command.

```sh
./scripts/fetch-models.sh --install
```

This installs the MLX weights, Comic Text Detector, Manga OCR and PaddleOCR. The installer verifies upstream checksums, converts OCR models to Core ML in an isolated Python 3.12 environment and checks numerical results. Python is only needed during conversion.

- Add `--ocr-only` to skip MLX or `--mlx-only` to skip OCR.
- For **Manga + 氣泡** (Manga with bubbles), review the Scene and MAGI conditions before running `./scripts/fetch-models.sh --install --ocr-only --with-scene`.
- The installer rechecks existing MLX files and skips complete Core ML components. If it reports an incomplete group, back up the affected folder and move it aside before retrying. See [model conversion details (中文)](../scripts/coreml/README.md).

Reopen OTrans. Go to **設定 → 日文辨識** (Japanese recognition), select Manga OCR, click **測試 OCR** (Test OCR) and save. A first launch prefers Manga OCR when installed. Existing valid selections are preserved.

To try **Manga 混合** (Hybrid), install Manga OCR first. In a writable source checkout, run `./scripts/coreml/export-ogkalu.sh`. Copy the resulting `Models/Experimental/Ogkalu.mlmodelc` directory into `~/Library/Application Support/OTrans/Models/Experimental/`, creating the parent directory if needed. Restart the app, select the hybrid option and test OCR. See the [detector comparison](how-otrans-works.en.md#why-keep-ctd) and [export notes (中文)](../scripts/coreml/README.md#ogkalu-偵測器實驗).

## Choose a translation engine

In **設定 → 本機翻譯 → 翻譯引擎** (Settings → Local translation → Engine), choose an engine and click **儲存** (Save). Saving stops automatic translation and clears the page cache and remembered names. Press ⇧⌘T in the reader to start again. If translation fails, OTrans keeps your selected engine.

- **MLX** runs [illitan’s 4-bit Hy-MT3 1.8B](https://huggingface.co/illitan/Hy-MT3-1.8B-4bit/tree/4c409dc781de38d5d869dd5048d0590340bb0d7d) in the app. The test translates a short sentence. If you test MLX while another engine is selected, OTrans unloads the model afterward.
- **Apple 翻譯** (Apple Translation, macOS 15+) uses Japanese and Traditional Chinese (Taiwan). Click **準備語言** to download missing language resources, then **測試翻譯** to try a sentence. Other apps can share the language packs. When supported, OTrans prefers an installed high-fidelity model, then the low-latency option. The system chooses the model based on device and language support. See [translation strategies](https://developer.apple.com/documentation/translation/translationsession/strategy). Read [TranslationSession](https://developer.apple.com/documentation/translation/translationsession) for Apple’s on-device processing and usage information.
- **Ollama** defaults to Hy-MT3 1.8B. You can choose TranslateGemma or supply a local tag. OTrans remembers the server address and model when you switch away. Start the local server if needed, then pull a model in a separate Terminal window.

```sh
ollama serve
# In another Terminal window
ollama pull hf.co/tencent/Hy-MT3-1.8B-GGUF:Q4_K_M
# Or use ollama pull translategemma:4b
```

## Build from source

Install Swift 6.2 or later, Xcode and the Metal Toolchain. If Metal is missing, run `xcodebuild -downloadComponent MetalToolchain`. The first SwiftPM build fetches dependencies.

```sh
git clone https://github.com/julianshen/otrans.git
cd otrans
./scripts/fetch-models.sh      # Requires uv. Add --mlx-only for Apple Vision.
./scripts/build-app.sh
open dist/OTrans.app
```

Without `--install`, models go into `Models/` in the checkout. The build script copies them into your personal app, where bundled models take precedence. To sign a personal build, run `CODE_SIGN_IDENTITY="Apple Development" ./scripts/build-app.sh`. A signature or path change may require new screen recording permission. To produce a public DMG and ZIP without weights, run `./scripts/package-release.sh` from a clean temporary checkout whose path contains no username.

## Run tests

Run commands from the source root. Integration tests need the corresponding models, services and permissions. Reader tests can capture windows and print recognized text. Only enable them with material you have permission to process, and keep private output out of Git.

```sh
swift test -c release
# Load MLX and translate a sentence without starting Ollama
OTRANS_MLX_E2E=1 swift test -c release --filter HyMLXTests
# Verify the packaged app, tokenizer and Metal resources
dist/OTrans.app/Contents/MacOS/OTrans --verify-mlx

# Optional integrations
OTRANS_COMPARE=1 swift test --filter ModelPresetTests
OTRANS_MODEL=hf.co/tencent/Hy-MT3-1.8B-GGUF:Q4_K_M swift test --filter LiveTests.testLocalTranslation
OTRANS_E2E=hf.co/tencent/Hy-MT3-1.8B-GGUF:Q4_K_M swift test --filter VisionTests.testWindowToOverlay
# The offline Apple integration test needs Xcode 26, macOS 26+ and both language packs
OTRANS_APPLE_E2E=1 swift test --filter VisionTests.testAppleWindowToOverlay
OTRANS_MANGA_E2E=1 swift test --filter VisionTests.testMangaWindowToOverlay
OTRANS_KINDLE=1 swift test --filter LiveTests.testKindleCapture
OTRANS_KINDLE_PAGE=16 swift test --filter LiveTests.testNumberedKindlePage
```

The default suite covers mixed vertical and horizontal text, grouping, coordinates, black frames, caching, batch retries and local settings. Window-to-overlay tests open a synthetic Japanese page and check two capture hashes, OCR, translation, placement, transparency and click-through behavior.
