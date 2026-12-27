# 模型來源與散布範圍

OTrans 的 Git 儲存庫與公開 DMG 和 ZIP 均不含模型、詞表、轉換後的 Core ML 權重或第三方漫畫。下載工具直接向原發布者取檔。個人建置的 App 可能含本機權重，請勿直接當成公開版上傳。以下記錄目前固定版本的授權依據，外部發行時請依實際使用情境重新確認。

| 模型 | 上游條件與處理 |
| --- | --- |
| [Tencent Hy-MT3 1.8B](https://huggingface.co/tencent/Hy-MT3-1.8B) / [illitan MLX 4-bit](https://huggingface.co/illitan/Hy-MT3-1.8B-4bit/tree/4c409dc781de38d5d869dd5048d0590340bb0d7d) | Apache-2.0。下載時保留並驗證 Tencent 的 LICENSE.txt，權重已由 illitan 量化。 |
| [Manga OCR base](https://huggingface.co/kha-white/manga-ocr-base/tree/aa6573bd10b0d446cbf622e29c3e084914df9741) | 模型卡標示 Apache-2.0。本機拆分為 Encoder、Step，使用原始詞表。僅涵蓋辨識器。 |
| [PP-OCRv6_small_rec](https://huggingface.co/PaddlePaddle/PP-OCRv6_small_rec_safetensors/tree/fe049fb103f57443fe8840c54ed06b702f3c1de5) | 模型卡標示 Apache-2.0。本機轉成固定尺寸，另輸出 CTC 索引與字典。 |
| [Comic Text Detector](https://github.com/dmMaze/comic-text-detector) | 程式庫列 GPL-3.0。[所用 ONNX 檔的發行頁](https://github.com/zyddnys/manga-image-translator/releases/tag/beta-0.3)及檔案內未找到這份權重的獨立散布條款。保守處理，僅從上游下載及本機轉換。 |
| [Scene 分割](https://huggingface.co/anonimkaq4/manga-page-element-segmentation#usage-and-license) | 模型卡標示 other，要求另核對 MangaSeg、Manga109-s 與 Ultralytics 條件。未確認可自由再散布。僅明確指定 --with-scene 時下載。 |
| [MAGI 說話者關聯](https://huggingface.co/ragavsachdeva/magi#license-and-citation) | 作者列出個人、研究、非商業與非營利用途，其他用途須另洽作者。未確認可一般公開再散布。僅明確指定 --with-scene 時取用部分權重。 |
| [Hy-MT3 GGUF](https://huggingface.co/tencent/Hy-MT3-1.8B-GGUF) / [TranslateGemma](https://huggingface.co/google/translategemma-4b-it) | 前者列 Apache-2.0，後者適用 [Gemma 條款第 3 節](https://gemma.ai/resources/terms/) 的使用及再散布條件。由使用者另行安裝到 Ollama。自訂模型依各自條款。 |
| Apple Vision / Apple 翻譯 | 使用 macOS 系統 API，由系統管理資源。此專案不擷取或散布 Apple 模型。 |

[Apache-2.0 第 4 節](https://www.apache.org/licenses/LICENSE-2.0#redistribution) 允許有條件再散布，包括附上授權全文、標明修改、保留適用的著作權及歸屬聲明，並依上游 NOTICE 要求處理。[ONNX 本身的授權](https://github.com/onnx/onnx/blob/main/LICENSE) 不足以判定第三方模型的權利。改用 Core ML 也不會自動變更權重授權。

[轉換流程與版本](scripts/coreml/README.md)列有來源及轉換差異。Release 的 ThirdParty 目錄附 Swift 相依套件及內含元件的授權檔，這些條款各自適用於對應元件。此清單未替 OTrans 原始碼指定開源授權。

## 僅供本機測試的候選

[ogkalu/comic-text-and-bubble-detector](https://huggingface.co/ogkalu/comic-text-and-bubble-detector) 的模型卡標示 Apache-2.0，RT-DETR-v2 可分類氣泡、氣泡內文字和氣泡外文字。可另行執行 [Core ML 實驗](scripts/coreml/README.md#ogkalu-偵測器實驗)，由上游取得固定版本權重。App 預設仍使用原偵測器。混合模式可選擇在本機載入 ogkalu，私用打包需明確指定 `OTRANS_INCLUDE_OGKALU=1`。[Manga OCR ONNX](https://huggingface.co/onnx-community/manga-ocr-base-ONNX) 是現有辨識器的另一種格式。兩者都未納入預設安裝與公開發行包。
