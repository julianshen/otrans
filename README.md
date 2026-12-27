# OTrans

在 Apple Silicon Mac 上閱讀日文漫畫。切到閱讀視窗按 **⇧⌘T**，OTrans 會擷取該視窗、辨識日文，將繁體中文覆蓋在原位。直書由右至左排列，譯文不攔截點擊。翻譯在本機執行，無需雲端 API 金鑰。

## 安裝公開版

1. 使用 Apple Silicon Mac 和 macOS 14 以上版本，下載 [最新 Release](https://github.com/julianshen/otrans/releases/latest) 的 **OTrans-1.0.0-macos-arm64.dmg**。如需校驗，請將 `SHA256SUMS` 一併下載，在下載目錄執行 `grep '[.]dmg$' SHA256SUMS | shasum -a 256 -c -`。另提供 ZIP，請解壓後保留整個資料夾。
2. 打開 DMG，將 **OTrans.app** 拖到 **Applications（應用程式）**。公開版採 ad hoc 簽章，未經 Apple 公證，macOS 可能阻擋啟動。若有疑慮可從下方原始碼自行編譯。
3. 在磁碟映像或解壓目錄雙擊 **Install-MLX.command**，下載並核對約 1 GB 的 Hy-MT3 1.8B 4-bit。已有相同版本會自動驗證並略過下載。完成後退出磁碟映像，從「應用程式」啟動 OTrans。使用 Apple 翻譯或已安裝的本機 Ollama 可略過下載，啟動後請在設定選擇引擎。
4. 在選單列設定中點「前往授權」，於「系統設定 → 隱私權與安全性 → 螢幕錄製」或「螢幕與系統音訊錄製」允許 OTrans，依提示結束並重開。切回漫畫按 **⇧⌘T**。按第二次可取消或隱藏。若瀏覽器快捷鍵衝突，可在設定更改，例如 ⌥⌘J。

**公開版不含權重**。未加裝漫畫模型時使用 Apple Vision，搭配 MLX 不需 Python、Xcode 或 Ollama。模型安裝到 `~/Library/Application Support/OTrans/Models/`，毋須修改 App。網路僅用於取得軟體、套件及模型，安裝完成後可離線閱讀。

## 跨氣泡合句翻譯

在「設定 → 本機翻譯」選 MLX，可切換「跨氣泡合句翻譯（實驗）」。這個版本預設開啟，儲存設定會清除舊頁面快取。它與 OCR 引擎分開控制，使用「Manga 混合」時可以先拆開相連的氣泡，再判斷哪些話需要一起翻。

OTrans 根據閱讀順序、相對位置、說話者線索和日文句尾，將同頁相鄰的兩到三框送成一句。把整句繁中譯文依標點、詞界與原譯文的對應位置切開後，每個片段回到原有框位和方向。其他對話沿用原本的整頁結果。合句多一次本機推論，切點不可靠時保留逐框翻譯。若整頁只有一組，會先合句，必要時才逐框重試。中文與日文語序不同，斷詞仍可能不自然。關閉這個選項即可使用先前的逐框方式。

## 安裝漫畫專用 OCR

請先閱讀[各模型使用及再散布條件](MODEL-LICENSES.md)。在裝有完整 Xcode 和 [uv](https://docs.astral.sh/uv/) 的 Mac，結束 OTrans，於磁碟映像或解壓目錄執行下列命令。請預留數 GB 空間給模型、下載快取及轉換環境。

```sh
./scripts/fetch-models.sh --install
```

這個命令會取得 MLX、Comic Text Detector、Manga OCR 和 PaddleOCR。它核對上游檔案 SHA-256，在隔離的 Python 3.12 環境轉出 Core ML，並執行數值檢查。Python 僅用於轉換。重新啟動後可在「設定 → 日文辨識」選取 Manga OCR。首次使用且沒有指定 OCR 時，已安裝的 Manga OCR 優先於 Vision。舊設定會保留仍可用的選項。

- 僅安裝漫畫 OCR 可加 `--ocr-only`。僅安裝翻譯模型可加 `--mlx-only`。
- 選用的「Manga + 氣泡」還需要 Scene 與 MAGI。確認符合使用條件後再執行 `./scripts/fetch-models.sh --install --ocr-only --with-scene`。
- 已安裝的 MLX 會重新核對雜湊。已齊備的 Core ML 組件會略過轉換。遇到殘缺組件時，先將相應目錄移到別處備份再重試。[模型轉換細節](scripts/coreml/README.md)

## 從原始碼建置

需 Swift 6.2 以上、Xcode 與 Metal Toolchain。若缺少 Metal，先執行 `xcodebuild -downloadComponent MetalToolchain`。首次解 SwiftPM 相依套件需要網路。

```sh
git clone https://github.com/julianshen/otrans.git
cd otrans
./scripts/fetch-models.sh      # 需要 uv。僅使用 Apple Vision 時可加 --mlx-only
./scripts/build-app.sh
open dist/OTrans.app
```

省略 `--install` 會將模型放入專案的 `Models/`，由打包腳本複製到個人使用的 App。App 優先使用內建的同一組模型。若需自有簽章，可執行 `CODE_SIGN_IDENTITY="Apple Development" ./scripts/build-app.sh`。簽章或安裝路徑變動可能需要重新授權。建立無模型的公開 DMG 和 ZIP 則在乾淨的 `/private/tmp` 工作目錄執行 `./scripts/package-release.sh`。

## 閱讀與隱私

- 把 Kindle、BookWalker、瀏覽器或其他閱讀視窗切到最前方，待翻頁動畫結束後按快捷鍵。選單列會顯示「翻譯中…」，可點選單查看階段。處理中再按會取消。
- 白底黑字的譯文會蓋在辨識到的文字區域。直書保留由上而下、從右到左的閱讀順序，橫排則維持橫排。滑鼠點擊、滾動和鍵盤操作仍送到原 App。移動視窗時譯文會跟隨。切換視窗、改變視窗大小或視窗標題變更時會隱藏譯文。若兩個分頁標題相同，請自行隱藏舊譯文。
- 在「設定 → 換頁偵測」選擇換頁行為。預設為「隱藏舊譯文」，翻頁後會撤下譯文並停止偵測，再按 ⇧⌘T 翻譯新頁。「自動翻譯新頁」要先按一次快捷鍵啟動，換頁時撤下舊譯文，等畫面穩定再翻譯。遇到沒讀出日文的頁面仍會等候下一頁。
- 再按快捷鍵可隱藏同頁譯文、取消翻譯或停止等候。切換前景視窗、視窗標題變更或調整大小會停止偵測。移動視窗時譯文會跟隨。自動模式遇到擷取或翻譯錯誤會停止，原因會顯示在選單。
- 換頁偵測和快捷鍵隱藏都比對視窗內部亮度，讓閱讀器工具列淡出後仍能一鍵隱藏同頁譯文。局部小改動可能被忽略，大幅捲動、浮動面板或動畫可能觸發換頁。快取仍比對完整截圖，工具列變化後重新顯示可能需要重譯。
- 為了提早暫藏舊譯文，偵測期間會比對系統提供的按鍵、滑鼠左鍵和捲動事件總次數，不讀鍵值、輸入內容或點擊位置。若次數有變化但畫面沒換，穩定後會恢復譯文。無關的操作也可能短暫隱藏譯文。模擬翻頁未必更新這些計數，若只靠畫面差異，舊譯文可能在切換瞬間短暫可見。
- 快取以整張視窗影像的尺寸和 RGBA 像素計算 SHA-256，只在記憶體保留最近 24 頁的譯文和位置。同一視窗會暫記稱呼的漢字和假名讀音，出現可用的新對照時會清掉舊譯文快取。改用其他視窗翻譯、儲存設定、選「清除快取與人名」或結束都會清空。若同一閱讀器換書但標題沒變，請手動清除。
- 若截圖中央近乎全黑或透明，會提示可能受到 DRM 保護。這是影像特徵判斷，純黑場景也可能觸發。部分遮罩、灰底或系統直接拒絕擷取可能會顯示其他錯誤。不同書籍或閱讀模式的保護行為可能不同，本程式不繞過擷取限制。

## 辨識與翻譯

Manga OCR 使用 Core ML 先偵測文字位置，再依方向及欄位讀字。PaddleOCR 只複核部分低信心欄位。「Manga + 氣泡」另用分割及人物關聯，人物編號僅在同頁有效。手寫字、小字和複雜背景仍可能漏辨。

「Manga 混合」是[另行安裝的實驗選項](scripts/coreml/README.md#ogkalu-偵測器實驗)。CTD 仍先跑，沒有框、直書信心偏低或疑似兩泡合併時，才呼叫本機 ogkalu 複核。拆框要求兩個氣泡各自支持文字位置，補框需要兩種裁切讀出相同文字。載入或推論失敗時沿用 CTD。預設的 Manga OCR 不會啟動這個模型。

Hy-MT3 會檢查末句的一般否定、義務、禁止與不必做的語氣，避免前一句的「不」掩蓋漏譯。日文和中文各只有一個可對應的稱謂時，可在同頁和後續頁面沿用片假名譯名。只在目前閱讀視窗記憶，換書時可選「清除快取與人名」。若初譯漏掉已標示的專名或語氣矛盾，單框也能使用背景提示重譯。每頁共用一次最多八框的背景請求，候選仍須通過人稱、數字、疑問、譯名及語氣等檢查。首個譯名仍可能有誤，疑問、引文和部分雙重否定會略過語氣判斷。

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

## 本機處理與限制

- **Capture** 依前景程序和視窗前後順序選出一般視窗，以 ScreenCaptureKit 擷取單一視窗，不含游標與陰影。啟動翻譯後，用 ScreenCaptureKit 監看單一目標視窗的低解析度影像變化，最長邊 640 像素，不含音訊。只保留最新的 64 × 48 灰階通知。另約每 0.36 秒比對縮圖，忽略邊緣，換頁後需兩次穩定取樣才自動翻譯。即使命中快取也會在顯示前再核對畫面。縮圖只在本機記憶體中使用，僅將 OCR 文字交給所選的本機翻譯引擎。

- **Translate** 三種引擎共用人名、口語修正、繁體轉換與框位映射。Apple 以每框一個請求批次提交，依識別碼配回原框，若有缺漏、重複識別碼或無法翻譯的標點，改為逐框處理。Apple 的批次介面不保證每框共用上下文。換引擎無法補回 OCR 漏掉的文字。

- **Overlay** 使用透明、無邊框、不接收滑鼠事件的 NSPanel，依正規化座標還原到視窗，按框大小自動調整字級。遇到很長的譯文或小框，建議先放大原頁。
- 首次 Vision 辨識或載入模型可能比較慢。若 Vision 初始化失敗，請檢查磁碟與記憶體可用量並重試。

## 驗證

在原始碼目錄執行。整合測試需備妥對應模型、服務和權限。

```sh
swift test -c release
# 載入本機 MLX 權重測試短句，無需啟動 Ollama
OTRANS_MLX_E2E=1 swift test -c release --filter HyMLXTests
# 也可從已打包的 App檢查模型、詞表與 Metal 資源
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
