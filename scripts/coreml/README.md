# 重新產製 Manga OCR 的 Core ML 模型

一般使用請先讀[授權說明](../../MODEL-LICENSES.md)。安裝 Xcode 與 uv 後，在專案根目錄執行 `./scripts/fetch-models.sh --ocr-only` 即可從上游取檔並在隔離環境轉出 Manga OCR、文字偵測器與 Paddle。另加 `--install` 可供公開版 App 使用。以下是個別步驟與重新轉換時的細節。

## 來源

`OTRANS_SOURCE` 預設為舊安裝的 `~/Library/Application Support/OTrans/MangaOCR-v1`。需要以下本機檔案。

- `detector.onnx` 取自 [Comic Text Detector](https://github.com/dmMaze/comic-text-detector) 的 [ONNX 發行檔](https://github.com/zyddnys/manga-image-translator/releases/download/beta-0.3/comictextdetector.pt.onnx)。
- `model/` 取自 [kha-white/manga-ocr-base 指定版本](https://huggingface.co/kha-white/manga-ocr-base/tree/aa6573bd10b0d446cbf622e29c3e084914df9741)。所需六個檔案和 SHA-256 列在 `export.sh`。不會自動下載權重。

## 轉檔環境

本次的轉換環境是 Python 3.12、torch 2.8.0、transformers 4.57.6、coremltools 9.0、onnx 1.18.0、onnxruntime 1.23.2、numpy 2.2.6。匯出使用 Xcode 的 coremlcompiler，最低部署版本指定為 macOS 14。coremltools 對 torch 2.8.0 會提示未經該版本測試，需保留數值檢查及實際 Swift 推論驗證。

在已備妥這些工具的環境執行下列命令。

```sh
PYTHON="$(command -v python3)" ./scripts/coreml/export.sh
```

腳本先核對權重，接著在暫存目錄輸出三個編譯模型和詞表，最後列出路徑。核對成功後，將整個輸出目錄作為 `Models/MangaOCR`，再執行 Swift 測試與打包。請勿混用不同版本的詞表及模型。

- 偵測器保留區塊預測和第一張行遮罩，使用 FP32。轉換前以隨機圖比對重建的 PyTorch 計算與 ONNX Runtime 的結果。
- 影像編碼器採 FP16，含兩層交叉注意力的鍵和值投影。解碼器用 FP32，每步處理四個候選。轉檔前將四步快取式計算與原始模型的整段輸出對照。
- Swift 固定使用 224 × 224 輸入、6144 詞元、四候選、最長 128 詞元和禁止重複三詞元組的設定。更換架構時需同步更新 Swift 的張量形狀、解碼規則與測試。


## 實驗用漫畫分割與關聯

原來的三個模型可獨立轉換。實驗功能另需以下兩個模型。日常編譯及 App 執行皆不依賴 Python。僅在需要重新轉換時，使用隔離的 Python 3.12 環境，安裝下列套件並執行腳本。

```sh
pip install torch==2.8.0 torchvision==0.23.0 transformers==4.40.2 timm==0.9.16 coremltools==9.0 numpy==2.2.6 ultralytics==8.3.235 safetensors==0.8.0
./scripts/coreml/export-scene.sh
```

腳本從固定版本取得權重，核對 SHA-256，在暫存目錄以隨機輸入比對 PyTorch 與 Core ML 後編譯。驗證通過後將產出的兩個 .mlmodelc 放進 Models/MangaOCR，保留原有三個模型和詞表。

- Scene 使用 [Manga Page Element Segmentation](https://huggingface.co/anonimkaq4/manga-page-element-segmentation/tree/31ae4cc62337c28e8ab748030e5aaee41e05999f) 的 YOLO11m synthetic_mangaseg 權重。輸入為 1024 方形，左上對齊，右下補灰。FP16 輸出轉回 FP32，由 Swift 做類別內抑制與 32 個原型遮罩加權。
- Link 採用 [MAGI](https://huggingface.co/ragavsachdeva/magi/tree/15ad498ad45093ad3b833d625728220c6309ad99) 的 Conditional DETR、對話判別和文字人物配對頭，依[作者實作](https://huggingface.co/ragavsachdeva/magi/blob/15ad498ad45093ad3b833d625728220c6309ad99/modelling_magi.py)取第 301 號關聯 token（從 0 起算）。不載入其 OCR、跨格人物聚類或遠端程式碼。本機版將閱讀帶縮放至 800 × 800，文字與人物各取前 32 個候選，與上游等比例縮放和完整候選有差異。FP32，以 CPU 執行，避免這台 Mac 第二次載入 GPU 圖時遇到的 E5RT 例外。
- 本輪為本機實驗。分割模型卡另列 MangaSeg、Manga109-s 與 Ultralytics 的使用條件，MAGI 限定使用情境。請確認符合上游條款後才使用 `--with-scene`。

## PP-OCRv6_small 低信心欄位複核

使用 [PaddlePaddle 官方 PP-OCRv6_small_rec_safetensors](https://huggingface.co/PaddlePaddle/PP-OCRv6_small_rec_safetensors/tree/fe049fb103f57443fe8840c54ed06b702f3c1de5)。來源標示 Apache-2.0。保留固定版本的 `config.json`、`model.safetensors`、`preprocessor_config.json` 在同一個資料夾，轉換時比對 SHA-256。建置用的 Python 和原權重不需要放進 App。

在隔離的 Python 3.12 環境執行以下指令。套件與權重事先備妥後，匯出流程離線執行。

```sh
pip install torch==2.9.1 transformers==5.27.1 coremltools==9.0 numpy==2.3.5 safetensors==0.8.0 Pillow==13.0.0
scripts/coreml/export-paddle.sh /path/to/PP-OCRv6_small_rec_safetensors
```

以 CPU、FP32 驗證四組合成日文。Core ML 與 Torch 的 CTC 解碼需一致，最大信心分數差需小於等於 0.01。coremltools 9 對此 Torch 版本有未經測試警告，匯出只保證固定形狀 1 × 3 × 48 × 960。CTC 最大值與索引由模型輸出，Swift 端合併連續重複字碼、移除空白。使用字典原始順序，索引 0 為 blank。每次最多 20 個字格，更長欄位分段辨識。

將匯出目錄內的 `PaddleSmall.mlmodelc` 和 `paddle.json` 放入 `Models/MangaOCR`，執行 `swift test --filter PaddleSmallTests`，確認實際推論測試沒有跳過。兩個檔案齊備時 `scripts/build-app.sh` 才會打包這個選用模型。

## ogkalu 偵測器實驗

在專案根目錄執行。使用 Apple Silicon、Xcode、Metal Toolchain 和 uv。需先準備一般 Manga OCR 及 MLX 模型。實驗檔只放在 `Models/Experimental/`，不會變更 App 設定或覆蓋現有 Detector。

```sh
./scripts/fetch-models.sh
./scripts/coreml/export-ogkalu.sh
OTRANS_OGKALU_E2E=1 swift test -c release --filter OgkaluTests
```

可指定 `OTRANS_OGKALU_SOURCE` 為已備妥三個檔案的絕對路徑。轉換採用 [ogkalu 固定版本](https://huggingface.co/ogkalu/comic-text-and-bubble-detector/tree/16e8a622f91fabc6b5b65c96d32d1183f8843546) 的 safetensors、config.json 和 preprocessor_config.json，先核對 SHA-256。固定 640 × 640 預算錨框，以 FP32 匯出 300 組 sigmoid 分數與中心寬高。合成圖會雙向比對 PyTorch 和 Core ML 的高分框，檢查類別、分數與座標。coremltools 9 對 torch 2.8 有未驗證版本警告。

### 啟用 CTD 混合模式

轉換成功後在根目錄建立獨立的本機 App。先結束原本執行的 OTrans，兩者共用設定和快捷鍵。打開新 App 後，於「設定 → 日文辨識」選擇「Manga 混合」，按「測試 OCR」確認兩組模型可載入，再儲存。切回「Manga OCR」即可停用。公開發行模式不會打包模型。

```sh
OTRANS_INCLUDE_OGKALU=1 OTRANS_APP_DEST="$PWD/dist/Hybrid/OTrans.app" ./scripts/build-app.sh
open dist/Hybrid/OTrans.app
```

也可將編譯好的 `Ogkalu.mlmodelc` 整個目錄安裝至 `~/Library/Application Support/OTrans/Models/Experimental/`，再重新啟動含混合功能的 App。只有在一般 Manga OCR 與該模型均可用時才列出選項。混合模式每頁最多啟動一次輔助偵測，各試兩次拆框與補漏。首次推論含模型載入。使用者明確按下「測試 OCR」時也會載入模型。

### 單獨比較兩個偵測器

Swift 測試預設產生兩個日文氣泡。另可設定 `OTRANS_COMPARE_IMAGE` 為自備圖片的絕對路徑進行單圖比較。原版和新版以 ABBA 順序執行，輸出原始框數、辨識框數、偵測秒數、含偵測的 OCR 秒數與 MLX 翻譯秒數。測試不輸出圖文。比較時仍需載入原偵測器以便對照，新版推論不使用它的預測。

實測結果見 原始碼目錄的 `Benchmarks/Ogkalu.md`。
