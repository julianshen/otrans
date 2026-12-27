# OTrans 進階安裝與測試

**繁體中文** · [English](setup.en.md)

[回到快速開始](../README.md) · [實作與實測](how-otrans-works.md)

只用 Apple Vision 和 MLX 時，照快速開始安裝即可。下列指令供想改用其他模型、建置 App 或重現測試的人使用。

## 核對下載檔

從 [Release](https://github.com/julianshen/otrans/releases/tag/v1.0.0) 下載安裝檔與 `SHA256SUMS`，放在同一個資料夾。在該資料夾的「終端機」執行與下載格式對應的一行。輸出應為 `OK`。若不符，請勿開啟該檔。

```sh
grep '[.]dmg$' SHA256SUMS | shasum -a 256 -c -
grep '[.]zip$' SHA256SUMS | shasum -a 256 -c -
```

## 安裝時遇到權限提示

[Issue #1](https://github.com/julianshen/otrans/issues/1) 回報安裝模型時接連出現權限問題。回報中沒有附錯誤訊息。另在 Mac mini 上用 Safari 下載 v1.0.0 的 DMG 實測，拖入「應用程式」成功，但 macOS 先後攔下映像檔內的 `Install-MLX.command` 和「應用程式」內的 OTrans，兩次都顯示 Apple 無法驗證檔案。此時還沒進到螢幕錄製授權。請依你看到的訊息判斷。

- **macOS 警告無法驗證開發者或 App。** v1.0.0 公開版使用 ad hoc 簽章，尚未經 Apple 公證。請先核對檔案與下載來源，並參考 [Apple 的開啟 App 安全說明](https://support.apple.com/zh-tw/102445)。校驗碼只能確認檔案與發行版本一致，無法驗證開發者身分。
- **終端機顯示 `Permission denied`。** 請保持 DMG 掛載，或將整份 ZIP 解壓縮。`Install-MLX.command` 會依序透過兩支腳本取得模型。在安裝工具所在目錄執行 `ls -l Install-MLX.command scripts/fetch-models.sh scripts/fetch-hy-mlx.sh`，檢查三個檔案是否齊全且有執行權限。公開包內三者都有執行權限。模型安裝在個人的資源庫，不需要 `sudo`。
- **App 能啟動，但讀不到畫面。** 請確認螢幕錄製權限授予的是「應用程式」內的 OTrans，結束並重新開啟。移動 App 或更換簽章後可能需要重新授權。

若仍遇到問題，可在 issue 提供 macOS 版本、DMG 或 ZIP、第一個出錯的檔名及錯誤原文。請遮掉帳號與私人路徑，無需附上漫畫內容。

## 安裝漫畫專用 OCR

請先閱讀[各模型使用及再散布條件](../MODEL-LICENSES.md)，準備完整 Xcode 和 [uv](https://docs.astral.sh/uv/)，並預留數 GB 空間給模型、下載快取及轉換環境。

結束 OTrans，打開 DMG。在「終端機」執行 `cd "/Volumes/OTrans 1.0.0"` 進入磁碟映像。若使用 ZIP，請切到解壓後有 `Install-MLX.command` 的目錄。接著執行下列命令。

```sh
./scripts/fetch-models.sh --install
```

這個命令會取得 MLX、Comic Text Detector、Manga OCR 和 PaddleOCR。它核對上游檔案 SHA-256，在隔離的 Python 3.12 環境轉出 Core ML，並執行數值檢查。Python 僅用於轉換。重新啟動後可在「設定 → 日文辨識」選取 Manga OCR。首次使用且沒有指定 OCR 時，已安裝的 Manga OCR 優先於 Vision。舊設定會保留仍可用的選項。

- 僅安裝漫畫 OCR 可加 `--ocr-only`。僅安裝翻譯模型可加 `--mlx-only`。
- 選用的「Manga + 氣泡」還需要 Scene 與 MAGI。確認符合使用條件後再執行 `./scripts/fetch-models.sh --install --ocr-only --with-scene`。
- 已安裝的 MLX 會重新核對雜湊。已齊備的 Core ML 組件會略過轉換。遇到殘缺組件時，先將相應目錄移到別處備份再重試。[模型轉換細節](../scripts/coreml/README.md)

安裝後請重新開啟 OTrans，選擇「設定 → 日文辨識 → Manga OCR」，按「測試 OCR」再儲存。要試用「Manga 混合」，還需依[額外偵測器的轉換說明](../scripts/coreml/README.md#ogkalu-偵測器實驗)在可寫入的原始碼目錄操作。

## 選擇翻譯引擎

從選單列開啟「設定 → 本機翻譯 → 翻譯引擎」，切換後按「儲存」。下一次按 ⇧⌘T 就會使用新引擎。儲存會停止目前的自動翻譯並清空快取與人名記憶。切回 Ollama 可繼續使用原本的模型與位址。

- **Apple 翻譯**（macOS 15 以上）使用系統的日文 → 繁體中文（台灣）翻譯，不需要安裝或啟動 Ollama。若語言尚未就緒，按「準備語言」並依系統指示下載。下載需要網路，完成後可離線閱讀。可按「測試翻譯」用自製例句檢查結果。已安裝的語言可供其他 App 使用。
- **MLX**（Apple Silicon）固定使用 [illitan 轉換的 Hy-MT3 1.8B 4-bit](https://huggingface.co/illitan/Hy-MT3-1.8B-4bit/tree/4c409dc781de38d5d869dd5048d0590340bb0d7d)，用 MLX Swift 在本機載入。沒有遠端下載或失敗後改送伺服器的路徑。測試會真的翻譯自製短句，切換前單獨測試會在結束後卸載模型。
- **Ollama**（macOS 14 以上）預設使用 Hy-MT3 1.8B，也可選 TranslateGemma 或自訂本機模型。舊版設定會沿用原本的 Ollama 選項。三種引擎都在本機執行，失敗時不會改用其他引擎。
- Apple 使用 [TranslationSession](https://developer.apple.com/documentation/translation/translationsession) 在裝置上翻譯。Apple 說明系統可能收集不含原文與譯文的效能與 API 使用資訊。在支援[翻譯策略](https://developer.apple.com/documentation/translation/translationsession/strategy)的系統與建置版本，OTrans 優先要求已就緒的高品質模式，其次為低延遲模式。實際模型由系統依裝置及語言決定。

使用 Ollama 時，啟動本機服務後另行下載所選模型。

```sh
ollama serve
# 在另一個終端機執行
ollama pull hf.co/tencent/Hy-MT3-1.8B-GGUF:Q4_K_M
# 或 ollama pull translategemma:4b
```

## 從原始碼建置

需 Swift 6.2 以上、Xcode 與 Metal Toolchain。若缺少 Metal，先執行 `xcodebuild -downloadComponent MetalToolchain`。首次解 SwiftPM 相依套件需要網路。

```sh
git clone https://github.com/julianshen/otrans.git
cd otrans
./scripts/fetch-models.sh      # 需要 uv。僅使用 Apple Vision 時可加 --mlx-only
./scripts/build-app.sh
open dist/OTrans.app
```

省略 `--install` 會將模型放入專案的 `Models/`，由打包腳本複製到個人使用的 App。App 優先使用內建的同一組模型。若需自有簽章，可執行 `CODE_SIGN_IDENTITY="Apple Development" ./scripts/build-app.sh`。簽章或安裝路徑變動可能需要重新授權。建立無模型的公開 DMG 和 ZIP 則在不含使用者名稱的乾淨暫存目錄執行 `./scripts/package-release.sh`。

## 驗證

在原始碼目錄執行。整合測試需備妥對應模型、服務和權限。涉及閱讀器的測試會擷取視窗，部分會輸出辨識文字。請只對自己允許處理的畫面啟用，不要將私人記錄提交到儲存庫。

```sh
swift test -c release
# 載入本機 MLX 權重測試短句，無需啟動 Ollama
OTRANS_MLX_E2E=1 swift test -c release --filter HyMLXTests
# 也可從已打包的 App 檢查模型、詞表與 Metal 資源
dist/OTrans.app/Contents/MacOS/OTrans --verify-mlx
# 額外測試由環境變數啟用
OTRANS_COMPARE=1 swift test --filter ModelPresetTests
OTRANS_MODEL=hf.co/tencent/Hy-MT3-1.8B-GGUF:Q4_K_M swift test --filter LiveTests.testLocalTranslation
OTRANS_E2E=hf.co/tencent/Hy-MT3-1.8B-GGUF:Q4_K_M swift test --filter VisionTests.testWindowToOverlay
# Apple 離線整合測試需 Xcode 26、macOS 26 以上及已安裝的日文和繁中語言
OTRANS_APPLE_E2E=1 swift test --filter VisionTests.testAppleWindowToOverlay
OTRANS_MANGA_E2E=1 swift test --filter VisionTests.testMangaWindowToOverlay
OTRANS_KINDLE=1 swift test --filter LiveTests.testKindleCapture
OTRANS_KINDLE_PAGE=16 swift test --filter LiveTests.testNumberedKindlePage
```

一般測試包含合成的日文橫直混排頁、分群、座標、黑畫面、快取、批次回退及本機設定。端到端測試會開啟自製的日文視窗，檢查兩次截圖雜湊、OCR、本機翻譯、覆蓋位置、背景透明度及點擊穿透設定。
