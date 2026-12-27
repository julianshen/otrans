# 從一頁日文漫畫到原位繁中翻譯｜OTrans 的實作與實測

**繁體中文** · [English](how-otrans-works.en.md)

[安裝 OTrans](../README.md) · [10 秒示範影片](https://github.com/julianshen/otrans/releases/download/v1.0.0/OTrans-Muse-10s.mp4) · [自行建置](setup.md)

試著看下面兩個氣泡。狗在聞地面，男孩喊著要出發。把日文交給翻譯模型之前，程式得先弄清楚哪些字屬於狗、哪一欄先讀，以及「！」應該跟著哪句話走。等中文回來，讀者可能早已翻頁。

![Muse 自製漫畫局部。左為日文原圖，右為同位置繁中直書，狗與男孩的氣泡各自保留。](images/muse-overlay.jpg)

*從同一段 Muse 示範影片擷取。左圖是日文原畫，右圖是 OTrans 的繁中覆蓋。下方「行くぞ、みんな！」譯成「大家，走吧！」，稱呼移到句首。這正是不能照原文字符數硬切譯文的原因。*

這篇記錄從第一個 Swift 原型到 [v1.0.0](https://github.com/julianshen/otrans/tree/v1.0.0) 的取捨。各輪有不同的測試畫面與程式版本，下文把調整用樣本、未參與調整的保留組、合成測試分開說明。速度資料來自開發期間的本機紀錄與文末的自製範例，影片經過剪輯，沒有用來計時。

**章節**　[視窗與快取](#視窗與快取) · [浮動視窗](#浮動視窗) · [直書與分框](#直書與分框) · [Core ML](#core-ml) · [分欄與複核](#分欄與複核) · [Ollama](#ollama) · [MLX Swift](#mlx-swift) · [跨氣泡翻譯](#跨氣泡翻譯) · [翻頁與驗證](#翻頁與驗證)

## 視窗與快取

![從擷取、辨識、翻譯到顯示。命中同頁快取時略過辨識與翻譯，顯示前仍核對視窗與頁面。](images/pipeline.svg)

SwiftUI 的 `MenuBarExtra` 顯示狀態與設定。[全域快捷鍵](../Sources/OTrans/Shortcut.swift) 用 Carbon 註冊按鍵組合，預設 ⇧⌘T。[Controller](../Sources/OTrans/App.swift) 在主執行環境協調任務。按鍵當下若正在翻譯，就取消工作。已顯示同一頁時，則隱藏譯文。真正開始處理新頁時，要先回答三個問題。

### 這是剛才那個視窗嗎？

[WindowTarget](../Sources/OTransCore/Capture/WindowCapture.swift) 先取得前景程式的 PID，再按 Quartz 的前後順序尋找該程式可見、一般層級且寬高至少 64 點的視窗。用視窗 ID 配對 `SCWindow`，建立 `SCContentFilter(desktopIndependentWindow:)`。擷取範圍限於這個視窗，排除陰影和游標，依 `pointPixelScale` 換算成像素。

瀏覽器換分頁時，視窗 ID 可能完全沒變。所以還要檢查標題雜湊、視窗尺寸及前景程式。只有位置改變時，面板可跟著平移。縮放視窗可能造成漫畫重排，舊框要捨棄。同名分頁仍可能通過這一關，還要再檢查畫面。

### 畫面可以辨識嗎？

[Page](../Sources/OTransCore/Capture/Page.swift) 將截圖畫進固定排列的 RGBA 緩衝區。避開邊欄，在中央一半寬、三分之二高的範圍取樣。若至少 99.5% 的樣點三色最大值都低於 14，會提示疑似黑畫面。預乘透明度讓全透明像素同樣接近黑色。

這只能看出影像特徵。純黑分鏡也會觸發，局部遮罩則可能通過。系統拒絕擷取、找不到視窗與截圖全黑是不同錯誤，應分別處理。OTrans 不嘗試繞過保護。

### 這頁值得再算一次嗎？

完整像素加上寬高做 SHA-256，排除原始緩衝區行尾填充與檔案中繼資料的干擾。[PageCache](../Sources/OTransCore/PageCache.swift) 只留最近使用的 24 筆譯文和框位，命中時把該筆移到隊尾。新學到的譯名、切換閱讀視窗或儲存設定，都可能使先前結果失效。

頁面快取要求像素一致，換頁偵測則容許微小差異。工具列淡出時，讀者還在同一頁，完整雜湊卻可能已經改變。兩種判斷分開，才能同時避免誤翻頁和錯拿舊譯文。

## 浮動視窗

一頁可能有數十個氣泡。[Overlay](../Sources/OTransCore/Overlay/Overlay.swift) 使用一個透明 `NSPanel` 和一張 `BubbleView` 畫布。所有框共享同一個視窗座標系，移動閱讀器時只需要改面板位置。

```swift
let panel = NSPanel(contentRect: .zero,
                    styleMask: [.borderless, .nonactivatingPanel],
                    backing: .buffered, defer: false)
panel.level = .floating
panel.isOpaque = false
panel.backgroundColor = .clear
panel.hasShadow = false
panel.ignoresMouseEvents = true
panel.hidesOnDeactivate = false
```

`.nonactivatingPanel` 讓閱讀器保有鍵盤焦點，`ignoresMouseEvents` 讓點擊及滾動穿過面板。兩個設定各解決一件事。面板還啟用 `canJoinAllSpaces`、`fullScreenAuxiliary` 與 `ignoresCycle`。暫藏時用 `orderOut` 保留畫布，確定換頁才清空。

### 從 Retina 截圖回到螢幕

假設主螢幕高 1,080 點，Quartz 回報視窗左上角在 (120, 100)，大小為 900 × 600 點。截圖有 1,800 × 1,200 像素，OCR 讀到的框為 (1,350, 240, 180, 360)。

| 步驟 | 計算 | 結果 |
|---|---|---|
| 定位最外層面板 | AppKit 的 y 用主螢幕高度減去視窗最下緣 | (120, 380, 900, 600) 點 |
| 把 OCR 框正規化 | x、寬除以 1,800，y、高除以 1,200 | (0.75, 0.20, 0.10, 0.30) |
| 還原畫布內的框 | 乘以畫布的寬、高 | (675, 120, 90, 180) 點 |
| 畫白底 | 向外擴 4 點並裁到畫布內 | (671, 116, 98, 188) 點 |

`BubbleView.isFlipped` 為真，所以畫布內仍從左上向下量。若把每個氣泡再上下翻轉一次，面板外框看似正確，右上方的文字卻會跑到右下方。白底不透明度為 0.93，文字再內縮 2 點。

橫排用二分搜尋，逐次量測斷行後的高度。[直書排版](../Sources/OTransCore/Overlay/VerticalLayout.swift) 把引號、括號、刪節號換成直排字形。假設有 N 個字、試排 C 欄，每欄要放 `ceil(N/C)` 字。格距取框寬除以 C、框高除以每欄字數、52 點三者的最小值。試完所有欄數後選格距最大的方案，以格距的 89% 設定字級。字從上往下，換欄往左。這也解釋了小框遇上冗長譯文時字為何會縮得很小。

## 直書與分框

### 先讓 Vision 讀一張橫直混排頁

[JapaneseOCR](../Sources/OTransCore/OCR/JapaneseOCR.swift) 使用 `VNRecognizeTextRequest` 第三版、`ja-JP` 和精確模式。直接辨識後，將左下為原點的正規化框轉成左上為原點的像素框。小字頁再看四個有重疊的局部區塊，捨棄貼裁切邊緣的殘字，避免同一行被收兩次。

[VerticalText](../Sources/OTransCore/OCR/VerticalText.swift) 另外尋找字格，把直欄的每個字按順序排成一條橫列。每個字仍然站直，整張圖不旋轉。辨識後用橫列編號回到原直欄。小假名緊靠主字右側時，會綜合字寬、間距和涵蓋範圍判斷是否為注音。單純刪掉所有窄行會一起刪掉短促的回答。

| 開發期對照 | Apple Vision | 當時的 Manga OCR |
|---|---:|---:|
| Kindle App 第 49–60 頁，可核正文完整吻合 | 24 / 48 | 48 / 48 |
| 同批 467 字，刪除、插入、替換 | 89、4、13 | 0、0、0 |
| 另列 14 處音效與喊聲，有找到框 | 13 | 9 |
| Dia Kindle 另一本書，可核正文完整吻合 | 28 / 29 | 27 / 29 |

比對前統一全半形，忽略排印標點與空白，保留長音。第 49–60 頁參與過調整，48 / 48 只說明這批正文。音效的「有框」也不表示文字一定正確。這兩列反向的結果，讓我們保留 Vision 選項，也讓 Manga OCR 在少字頁上有機會向 Vision 借用位置資訊。

### 為什麼留著 CTD？

[Comic Text Detector](../Sources/OTransCore/OCR/MangaDetector.swift) 同時預測文字區塊與字行遮罩。前者給整框，後者告訴我們哪些筆畫連在一起。先以 `物件分數 × 較高類別分數` 篩掉不高於 0.38 的候選，按分數保留框，交併比大於 0.38 的重疊候選會被抑制。兩個 0.38 衡量的是不同東西。

在行遮罩上，水平、垂直和斜角相鄰的像素都能連成一塊。程式用較高門檻 0.45 在全頁補找遺漏字行，進入已知框後改用 0.30。較長的連通區依方向與像素數投票，沒有方向票才看外框比例。所以寬氣泡裡的幾欄直書仍有機會被判為直書。

另一個候選 ogkalu 可同時找氣泡、泡內文字和泡外文字。在 [14 個畫面的直接替換試驗](../Benchmarks/Ogkalu.md) 中，兩版可核對的聯集有 90 組，吻合數從 85 變成 87。但 70 對可配對框的面積比中位數達 1.64，白底可能遮掉更多畫。兩版都漏掉的內容不在分母裡。

因此「Manga 混合」保留 CTD，只有完全無框或合格直書框出現低分、欄頂錯落與可疑空隙等訊號才啟動 [ogkalu](../Sources/OTransCore/OCR/OgkaluDetector.swift)。它吃 640 × 640 圖，輸出 300 組框和三類分數。[拆框檢查](../Sources/OTransCore/OCR/HybridDetection.swift) 要求兩個不同氣泡支持位置，重讀後還要保住原文。具體而言，新框合併後的字母數須在原框的一至兩倍之間，最長共同子序列至少覆蓋原字母數的四分之三。這裡按 Swift 的 `isLetter` 計數，包含假名和漢字。補漏則要兩次不同裁切讀出一致文字。

在另一批 15 個新畫面，輔助模型啟動 10 次，7 個畫面共拆開 8 處，沒有補回獨立漏框。逐頁配對的 OCR 耗時差中位數為 +77 毫秒。6 個保留畫面包含其中 7 處拆框。結果支持把它留給合框問題，仍不足以保證任意頁面都會少漏字。

## Core ML

最初的 Manga OCR 用 Python 跑。移到 Swift 時，最難保留的是「下一個字怎麼選」。換一套縮放方式，框可能偏幾個像素。選對第一個字，卻把第二步的歷史狀態交給另一條候選，後面也會一路錯下去。最後把工作拆成三個固定尺寸的模型，讓 Swift 明確掌握每次裁切、停止條件和候選搜尋。

![Encoder 對每個裁圖計算一次影像鍵值，Step 每步輸出候選分數，Swift 依父候選重排歷史狀態。](images/decoder.svg)

### 從權重到 Mac 可以載入的檔案

1. [取得模型的腳本](../scripts/fetch-models.sh) 從指定上游取回 CTD 的 ONNX 檔、Manga OCR 的模型設定、詞表和 PyTorch 權重。[匯出腳本](../scripts/coreml/export.sh) 核對 SHA-256。轉換用隔離的 Python 3.12 環境，App 執行時只需要編譯後的模型與詞表。
2. [convert.py](../scripts/coreml/convert.py) 針對這份 CTD 計算圖重建所需運算，保留區塊輸出和行遮罩的第一個通道。遇到不支援的節點就報錯。這套工具只處理指定的圖與權重，換成其他 ONNX 模型要重新檢查。
3. [ocr.py](../scripts/coreml/ocr.py) 讀出原始權重，拆成 `Encoder` 與 `Step`。前者每次裁圖做一次，後者每個解碼步驟做一次。模型設成推論模式，以固定形狀的範例做 `torch.jit.trace`。
4. `coremltools.convert` 的目標為 `mlprogram`，最低 macOS 14。先保存 `.mlpackage`，再以 `xcrun coremlcompiler compile` 編成 `.mlmodelc`。安裝時連同同一版 `vocab.txt` 放到 `MangaOCR/`。在 [LocalModels](../Sources/OTransCore/LocalModels.swift) 中，一個模型家族優先整組讀 App 資源，否則從 Application Support 讀，避免新舊檔案混搭。

| 元件 | 輸入與輸出 | 轉換精度 | Swift 允許的裝置 |
|---|---|---|---|
| Detector | `images [1,3,1024,1024]` → `blocks [1,64512,7]`、`lines [1,1,1024,1024]` | FP32 | CPU、GPU |
| Encoder | `pixels [1,3,224,224]` → `memory [4,197,768]` | 內部 FP16，輸出 FP32 | CPU、GPU |
| Step | 文字、位置、兩種記憶與遮罩 → `logits [4,6144]`、`fresh [4,4,768]` | FP32 | CPU |
| PaddleSmall（選用） | `pixels [1,3,48,960]` → `ids` 和 `scores`，各 `[1,120]` | FP32 | CPU |

這裡的裝置是 [MLModelConfiguration](../Sources/OTransCore/OCR/MangaOCR.swift) 允許排程的集合。設定 `.cpuAndGPU` 不保證每一層都跑 GPU。這條辨識路徑沒有指定 Neural Engine。精度、裝置、輸出資料型別是三個不同的選項。

### 像素排列也屬於模型的一部分

[MangaImage](../Sources/OTransCore/OCR/MangaImage.swift) 優先沿用來源 RGB 色彩空間，校正預乘透明度，再用固定亮度係數轉灰階。開發時改成一律轉 sRGB，某些偵測框就偏移了幾個像素。同一張圖肉眼看起來相同，對貼著字邊的框已足以改變結果。

偵測器把閱讀區長邊縮放到 1,024，保持比例，以 `114/255` 填滿剩餘空間。有效區從左上開始，反推座標時要除以縮放率，還要加回裁掉的左邊距。辨識器則把單框縮放到 224 × 224，亮度從 `[0,1]` 換到 `[-1,1]`。灰階平面複製成三個通道，按批次、通道、高、寬排列。

Swift 會以指標走訪 `MLMultiArray`。讀取前先核對資料型別、維度與各軸步幅，略過長度為一的軸。這樣才能安全地用 `i × 7` 定位第 i 個候選，或用 `beam × 6144` 找到一條解碼路徑的分數。若誤把非連續張量當連續記憶體，可能讀出看似合理的錯字。

### Encoder 的 197 與 4 各代表什麼？

224 像素的邊長除以 16 得到 14。每個 16 × 16 圖塊形成一個向量，14 × 14 共 196 個，再加一個分類詞元，得到 197 個位置。加上位置資訊後經過 12 層視覺 Transformer。每個位置有 768 個數值，拆成 12 個注意力頭，每頭 64 維。

在注意力中，查詢 Q 表示此刻要找的線索，鍵 K 決定各位置的匹配程度，值 V 則是取回來的內容。對這裡的 64 維注意力頭，計算為 `softmax(QKᵀ / 8 + mask) V`。除以 8 對應程式裡乘上 0.125。

每產生一個字，文字解碼器都要回看相同的圖片。於是 Encoder 順手算好兩層解碼器各自的影像 K 和 V，四組投影疊成 `[4,197,768]`。**這個 4 是兩層乘上 K、V，與四條文字候選恰巧同數。** 所有候選都可以讀同一份影像記憶。

### Step 如何只算新的一步？

[MangaDecoder.read](../Sources/OTransCore/OCR/MangaDecoder.swift) 從 `[CLS]` 的 ID 2 開始。每一步只傳當下詞元與位置，先看已生成的文字，再回看影像。兩層解碼器都這樣做，最後輸出詞表上每個候選的原始分數，也就是 logits。

| 輸入 | 形狀 | 用途 |
|---|---|---|
| `tokens` | `[4,1]` Int32 | 四條候選的目前詞元。第一步只有一條有效路徑，程式填滿固定尺寸，但只評估有效候選。 |
| `position` | `[1,1]` Int32 | 同一步共用的位置索引。 |
| `memory` | `[4,197,768]` | 圖片的交叉注意力 K、V，整框共用。 |
| `history` | `[4,4,127,768]` | 兩層各一對文字 K、V，依序存四條路徑的前綴。 |
| `mask` | `[1,1,1,128]` | 起始全填 −10,000，逐步把有效位置開為 0。 |

`Step` 把目前的 K、V 和歷史接在一起。第 0 步只能看目前詞元，到第 i 步再多看 i 個歷史位置。輸出 `fresh` 只包含這一步的新 K、V。每個 FP32 歷史緩衝區占 `4 × 4 × 127 × 768 × 4 = 6,242,304` 位元組。兩份交替使用約 11.9 MiB，還沒計入影像、權重和中間張量。

假設新一輪勝出的四條路徑分別來自上一輪的第 2、2、0、3 條。直接原地改寫會讓第 0 條在被取用前就消失。`advance` 從舊緩衝區按父索引複製有效前綴，接上對應的新 K、V，寫進另一份緩衝區。這是雙緩衝的理由。每步以 `autoreleasepool` 釋放短命的推論物件，並提供取消檢查點。

### 四條候選如何選出一句日文？

1. 先從每排 logits 減去最大值再做指數運算，降低數值溢出的機會。累積對數機率，跳過會生成重複三詞元組的續寫。
2. 從所有有效路徑選出最多八個續寫方案。排名靠前且輸出 `[SEP]`（ID 3）的路徑進入完成集合，其餘保留最多四條繼續走。
3. 有四條完成路徑就停止，最多走 127 步。起始詞元也占位置，總長度上限是 128。最終用累積對數分數除以生成長度平方排序。這是這份辨識器的搜尋設定。
4. 還原詞表，移除特殊詞元和空白，處理刪節號。若保留第二候選，還要把它的位置對回正規化後的字串。否則前面一個「…」展成三個點，後面的修正就會對錯字。

### 如何驗證轉換沒有悄悄改變輸出？

先測數值，再測讀者會看到的結果。轉檔前，固定隨機種子，用同一個張量比較 ONNX Runtime 和重建的 PyTorch 偵測圖，允許的相對與絕對誤差分別為 0.001、0.005。接著給原辨識器與拆出的版本四條指定序列，逐步比較前四步 logits，兩項容差都是 0.001。這些測試發生在匯出之前，還不能證明 Core ML 執行結果完全相同。

匯出後再以相同畫面跑 Python 與 Swift，逐框比對含標點的文字、位置、方向和順序。在原生 Kindle 及 Dia 合計 17 個畫面、88 框中，三輪結果都一致。兩邊也同時漏掉了一些音效。

| 同次移植對照 | Python 暖機 OCR 中位數 | Swift Core ML 暖機 OCR 中位數 | 兩邊正文相符數 |
|---|---:|---:|---:|
| Kindle App | 1.011 秒 | 0.291 秒 | 48 / 48 |
| Dia Kindle | 1.663 秒 | 0.473 秒 | 27 / 29 |

每個畫面取後兩輪的 OCR 耗時，包含分群。Python 在 CPU 上執行 ONNX Runtime 和 PyTorch，也包含 PNG 編碼與程序間傳輸。Swift 版的偵測和編碼可用 GPU，因此這次比較涵蓋整條辨識路徑，不能把差距全部歸因於 Swift 語言本身。前一節 Vision 對照來自另一輪，不能把兩張表拼成同一場競速。[環境與轉換命令](../scripts/coreml/README.md)

## 分欄與複核

有一個框含 38 欄、約 606 個字。它即使偵測得完全正確，也塞不進 128 個詞元的解碼上限。把整框縮進 224 × 224 後，平均每欄更只剩約六個像素。此時再讓模型讀一次同樣的縮圖，幫助有限。

![自製日文例句。由右向左標出直欄，先確認字格，再按序解碼。](images/columns.svg)

[DenseColumns](../Sources/OTransCore/OCR/DenseColumns.swift) 以水平、垂直兩個方向的墨跡分布估算欄距和字距，排除貫穿整框的線條。先看連續幾欄是否有規律，再把各欄主字切出，重排成短欄。對單欄檢查文字長度和信心，若可靠欄不到四分之三，就放棄這個切法。每頁最多嘗試 64 欄。遇到偵測結果全是零碎窄框時，[FragmentedColumns](../Sources/OTransCore/OCR/FragmentedColumns.swift) 會先嘗試還原矩形。

**候選校正有三層證據。**

- 主辨識結果中有可疑字時，改裁切留白重讀兩次。兩次要支持相同替代字，還要核對相鄰字及分數。遇到真正的結巴或重複音，不能把所有重字都當錯字。
- [CandidateContext](../Sources/OTransCore/OCR/CandidateContext.swift) 只從同一條前綴曾出現的候選中找替代字，參考附近原始辨識內容和已知人名。取證時不讀這輪剛修過的結果，避免誤改一次，後面每個框都跟著錯。
- [PaddleSmall](../Sources/OTransCore/OCR/PaddleSmall.swift) 專門複核可疑欄。將直書字格保持正向，排成高 48、寬 960 的橫條，單條最多 20 字。取回 120 個時間步的 ID 和分數，以 CTC 規則消除連續重複，再移除 blank。`A A blank A` 應還原為兩個 A。若第一讀有值得比對的差異，再把字格中的字由 46 像素縮為 40 像素，並對灰階值取平方根後讀第二次，由 [ColumnConsensus](../Sources/OTransCore/OCR/ColumnConsensus.swift) 限制替換範圍。每頁最多複核 24 欄。

把同一張圖交給三個版本，才看得出進步來自哪一步。下表每格是編輯距離與估計字元錯誤率（CER）。先統一全半形並移除排印符號，將刪除、插入和替換次數相加，再除以參考字數。

| 調整用密集正文 | 該輪舊版 | 只修分欄 | 分欄加 Paddle |
|---|---:|---:|---:|
| 21 欄，351 字 | 13 / 3.7% | 13 / 3.7% | 12 / 3.4% |
| 38 欄，606 字 | 493 / 81.4% | 39 / 6.4% | 37 / 6.1% |

第二段最大的改善來自重建分欄，額外辨識器在兩段合計少了三個編輯錯誤。這兩段都參與調整。其他新對話頁沒有觀察到 Paddle 改變結果，仍缺少更多同密度、未參與調整的長文頁。

手寫音效、黑底白字及網點還有另一個難題。密集格紋可能像一排規則文字，反白字則剛好顛倒前景與背景。可以從 [ScreenTone](../Sources/OTransCore/OCR/ScreenTone.swift)、[SubtitleInk](../Sources/OTransCore/OCR/SubtitleInk.swift) 和 [MangaEffects](../Sources/OTransCore/OCR/MangaEffects.swift) 看各自的筆畫與重讀檢查。輪廓高度變形或完全沒找到候選時，翻譯模型沒有原文可補。

## Ollama

最初用 Ollama 做模型比較，原因很實際。開著同一個閱讀器、給定同一份 OCR，換模型只需要換本機標籤。這也讓「日文讀錯」和「日文讀對卻翻錯」可以分開排查。

[LocalModel 與 Ollama](../Sources/OTransCore/Translate/Ollama.swift) 只接受本機 HTTP 回環位址，預設 `http://localhost:11434`。把 localhost 正規化為 127.0.0.1，拒絕網址中的帳密、查詢及額外路徑。`URLSession` 使用暫時設定並拒絕重新導向。翻譯前先送 `/api/show`，排除標有遠端主機或遠端模型的回應。送給本機服務的是文字和提示內容，圖片留在辨識端。

**不同模型的提示格式不能混用。** TranslateGemma 走 `/api/chat`，在使用者訊息裡指定日文、台灣繁中及只輸出譯文。Hy-MT3 的 GGUF 曾遇到服務套用聊天模板後丟失使用者文字，因此在 Swift 先組好包含特殊分隔符的單輪提示，再用 `/api/generate` 和 `raw: true` 送出。兩者皆關閉串流、溫度設為 0。以下是 Hy-MT3 的自製範例，提示用字與程式一致。

```text
<｜hy_begin▁of▁sentence｜><｜hy_User｜>将以下文本翻译为繁体中文，注意只需要输出翻译后的结果，不要额外解释：

[1] もう帰るの？
[2] まだだよ。<｜hy_Assistant｜>
```

整頁先以編號送出。初譯會保留每個框的編號，對可能連續的句子調整分隔方式。回覆要能按順序配回每一框。若漏號、截斷或多出解說，四框以上會在接近中間的語境邊界拆批，較小的批次再退回逐框。若只有一格殘留假名，可先帶相鄰句重試。未通過驗證時不猜譯文屬於哪個氣泡。

### 模型越大越值得等嗎？

以下是三次不同的比較。每一列內共用輸入，**請勿把不同列的秒數當成相同測試集上的排名**。

| 比較 | 做法 | 觀察 |
|---|---|---|
| TranslateGemma 4B 與 12B | 同三頁、沒有詞表和口語修正，暖機後各九次請求 | 每頁平均 1.22 與 6.49 秒。12B 在部分責問和命令語氣較好，仍會猜錯人物關係。 |
| TranslateGemma 4B 與 Hy-MT3 1.8B | Dia 六個有輸出的畫面、37 框，連續跑三輪 | 每輪六個畫面平均 6.68 與 4.74 秒。可比較的 28 框裡，Hy 較好 11、4B 較好 3、相近 9、兩者都有問題 5。 |
| Apple 翻譯與 Ollama Hy-MT3 | 原生 Kindle 12 頁、66 框，25 框適合判斷語意 | 暖機每頁中位數 1.04 與 0.70 秒。語意各勝 3、5 框，其餘 17 框平手。去掉其中一頁就會逆轉勝負。 |

[Apple 翻譯](../Sources/OTransCore/Translate/AppleTranslation.swift) 使用系統的日文與繁中語言資源，透過識別碼配回請求。批次提交方便對應，不能據此推定模型會共享整頁上下文。當讀者不想另外安裝模型服務時，這是 macOS 15 以上的另一個選項。

## MLX Swift

Core ML 在這個專案負責圖片到日文，MLX Swift 負責日文到中文。前者由 OTrans 明確控制影像尺寸和四條 OCR 候選，後者使用 [MLX Swift LM](https://github.com/ml-explore/mlx-swift-lm/tree/ca661dc6885f8603e911746838b60d312439a368) 的文字生成器。**兩者沒有共用模型權重、詞表或注意力快取。** 中間交換的是 [Dialogue](../Sources/OTransCore/OCR/Dialogue.swift) 陣列。

### 四位元到底存了什麼？

[安裝工具](../scripts/fetch-hy-mlx.sh) 下載的是已量化的 [illitan Hy-MT3 1.8B 4-bit](https://huggingface.co/illitan/Hy-MT3-1.8B-4bit/tree/4c409dc781de38d5d869dd5048d0590340bb0d7d)，無須在讀者的 Mac 上重新量化。它與 Ollama 測試所用的 GGUF Q4_K_M 來自同一模型家族，量化方式與實際檔案有別。比較結果包含這個差異。

直接看這份 `model.safetensors` 的表頭。第一層查詢投影的邏輯矩陣為 2,048 × 2,048，儲存時拆為三部分。

| 張量 | 檔內型別與形狀 | 意義 |
|---|---|---|
| `q_proj.weight` | U32 `[2048,256]` | 每個 32 位整數放 8 個 4 位數值，一列還原出 2,048 個值。 |
| `q_proj.scales` | BF16 `[2048,32]` | 每 64 個權重共用一個倍率，每列共 32 組。 |
| `q_proj.biases` | BF16 `[2048,32]` | 每組另有量化偏移。這是還原權重的偏移，與線性層的輸出偏置不同。 |

這份設定採用 affine 量化，可把一個近似權重理解成 `w ≈ scale × q + bias`。上例整數區占 2 MiB，倍率與偏移合計另占 256 KiB。第一層正規化權重仍是 BF16。四位元描述壓縮過的權重，無法用這個數字推算整個程序占用量。

安裝時用[清單](../scripts/hy-mlx.sha256)驗整組檔案的 SHA-256。啟動推論時，[HyMLX](../Sources/OTransMLX/HyMLX.swift) 再檢查必要檔案、權重大小 1,007,776,147 位元組、`hunyuan_v1_dense`、32 層、4 位元、每組 64 和結束詞元。這是相容性檢查，完整檔案校驗仍由安裝工具負責。

### 從模型目錄到第一個詞元

1. **定位資源。** 從 App 內或 `~/Library/Application Support/OTrans/Models/Hy-MT3-1.8B-4bit/` 找本機檔案。[打包腳本](../scripts/build-app.sh) 還要帶入 `mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib`。這是 MLX 計算用的 Metal 程式庫，單有權重仍無法完成 App 內推論。
2. **避免重複載入。** `HyMLX` 是 actor。第一個請求建立 `Task<ModelContainer, Error>`，在等待前先存起來。第二個請求即使在第一個暫停時進來，也能等待同一個工作。卸載時增加版本號、取消工作、丟棄參考並清理可回收快取。舊工作延遲失敗時，版本號能防止它清掉新工作。
3. **檢查模板。** `LocalLoader` 只從本機目錄載入 tokenizer。沿用 `Ollama.translateHy` 裡的文字組裝與回退邏輯，將生成函式換成 `model.perform`。這裡沒有建立 HTTP 客戶端。提示已含起始標記，所以 `addSpecialTokens` 關閉。編碼後確認開頭為 120000、120006，最後是 120007，避免多包一次聊天模板。
4. **限制長度。** 文字先切成詞元，一個日文字與一個詞元並不總是一一對應。OTrans 給提示和輸出合計 4,096 個詞元。帶背景的重譯另有 128 到 1,024 的輸出預算，兩個限制取較小值。沒有剩餘空間時回傳空結果，讓上層拆批處理。

### 一個詞元經過哪些計算？

![Hy-MT3 的 16 個查詢頭分成四組，每組共用一對鍵頭與值頭。](images/mlx-gqa.svg)

依本次權重設定與鎖定版的 [Hunyuan.swift](https://github.com/ml-explore/mlx-swift-lm/blob/ca661dc6885f8603e911746838b60d312439a368/Libraries/MLXLLM/Models/Hunyuan.swift)，隱藏向量長 2,048，16 個查詢頭各 128 維，只有 4 個鍵頭和 4 個值頭。這就是分組查詢注意力（GQA）。同一組裡的查詢可以問不同問題，讀取同一組 K、V。

每層先做 RMSNorm，投影出 Q、K、V，對 Q 和 K 加入旋轉位置資訊。位置偏移取自目前快取，生成第二個字時不會把它當成句子的開頭。注意力輸出投影後加回原向量。再做一次正規化，走 `down(silu(gate(x)) × up(x))` 的前饋層，中間寬度 6,144，最後再加回殘差。這裡的 6,144 是翻譯模型內部維度，碰巧與前面 Manga OCR 的詞表大小相同。

[TokenIterator](https://github.com/ml-explore/mlx-swift-lm/blob/ca661dc6885f8603e911746838b60d312439a368/Libraries/MLXLMCommon/Evaluate.swift) 分兩階段工作。先把提示讀進去，建立各層的 K、V，稱為 prefill。接著每次只追加新詞元，使用舊的 K、V 算下一步。這就是逐詞元解碼。MLX 會把下一詞元和快取狀態一起交給 `asyncEval`，讓待計算的更新不會一直串著之前的中間結果。OTrans 每次請求建新的 iterator，跨頁保留的是模型與明確收集的人名，不會接續上一頁全部的生成歷史。

可以估算這種快取的量級。假設單一序列，每個 K、V 數值用 2 位元組，32 層 × 2（K、V）× 4 頭 × 128 維 × 2 位元組，每詞元約 64 KiB。若完整保留 4,096 個位置，約為 256 MiB。這是按形狀推算的示例，實際配置還受到型別、分塊、暫存與配置器影響。程式中的 `Memory.cacheLimit = 128 * 1024 * 1024` 限制 MLX 可回收緩衝區的快取，沒有把模型或整個 App 限制在 128 MiB。

### 怎麼知道一段翻譯真的結束了？

下列節錄保留關鍵控制流程，完整實作見 [HyMLX.translatePage](../Sources/OTransMLX/HyMLX.swift)。

```swift
let ids = context.tokenizer.encode(text: prompt, addSpecialTokens: false)
let maxTokens = min(limit ?? 4096, 4096 - ids.count)
guard maxTokens > 0 else { return "" }
let parameters = GenerateParameters(maxTokens: maxTokens, temperature: 0)
var iterator = try TokenIterator(input: LMInput(tokens: MLXArray(ids)),
                                 model: context.model, parameters: parameters)
var output = [Int]()
while let token = iterator.next() {
    try Task.checkCancellation()
    if token == 120020 || token == 120001 {
        return context.tokenizer.decode(tokenIds: output, skipSpecialTokens: true)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    output.append(token)
}
return ""
```

溫度為零時，這版函式庫選分數最高的詞元。遇到結束標記才解碼為可用譯文。耗盡預算仍沒結束時，半截輸出很可能少了最後一框，程式讓上層重試。取消檢查放在生成迴圈內，使用者翻頁後不必等整段生成完畢才發現任務已過期。

### 速度與記憶體的取捨

這次在 M4 Pro、24 GiB 統一記憶體的 Mac 上，以 Release 建置測試。Kindle 兩頁共 19 框、Dia 三個畫面共 21 框。固定 OCR、順序、位置、人物提示和每輪人名起始狀態。先測獨立 Ollama，停掉後再跑 MLX。每種後端連續三輪，第一輪含初次載入，取第二、三輪平均。沒有計入擷取、OCR 和畫面繪製。

![同一份 OCR 暖機計時，Kindle 兩頁長文縮短最明顯，Dia 短句的差距很小。](images/latency.svg)

| 每輪五個畫面的翻譯總時間 | 第一輪 | 第二輪 | 第三輪 | 暖機平均 |
|---|---:|---:|---:|---:|
| Ollama · Hy-MT3 Q4_K_M | 31.37 秒 | 27.44 秒 | 28.28 秒 | 27.86 秒 |
| MLX · Hy-MT3 4-bit | 11.15 秒 | 9.20 秒 | 10.67 秒 | 9.94 秒 |

五個畫面合計約快 2.8 倍。Kindle 兩頁約 1,130 字，Dia 三個畫面合計約 210 字。單看 Dia，兩邊合計 1.96 與 1.84 秒，其中一頁 MLX 還慢了約 0.03 秒。這個結果不適合拿來承諾所有漫畫都快 2.8 倍。

[HyBenchmark](../Benchmarks/HyBenchmark/HyBenchmark.swift) 每 50 毫秒用 `proc_pid_rusage` 取樣。Ollama 端加總當下 Swift 測試程序、專用服務及子程序，MLX 只計含推論的 Swift 程序。實體記憶體占用（physical footprint）取樣峰值分別為 **939 MiB 與 1,955 MiB**。RSS 與 footprint 涵蓋範圍不同，不能相加。這組數字也沒有計入整個桌面與閱讀器。

人工對照原文與譯文，按完整可用、局部偏差、關鍵錯誤分三級。Ollama 為 27、6、7 框，MLX 為 27、9、4 框。逐框比較有 5 框進步、3 框退步、32 框同級。這是單人非盲評，仍含 OCR 帶入的錯誤。選 MLX 當預設的主要理由是長文速度與省去常駐服務。記憶體吃緊或想換模型，仍可選 Ollama。

## 跨氣泡翻譯

### 兩個框可以只翻一次

假設右框寫「明日の朝には」，左框接著寫「駅に着くよ」。右框只有時間，左框才有事件。合起來交給模型的日文是「明日の朝には駅に着くよ」。把兩框畫成一個白色大矩形，會蓋掉中間的線稿。讓它們各自獨立翻譯，又可能把第一段當成完整句子。

[SentenceTranslation](../Sources/OTransCore/Translate/SentenceTranslation.swift) 把視覺框與翻譯單位分開。原本的 `Dialogue` 保留框位、方向和頁內線索。翻譯前才建立相鄰索引區間，回填後用 `translationGroup` 做關聯。

| 處理階段 | 右框 | 左框 |
|---|---|---|
| OCR 讀序 | 明日の朝には | 駅に着くよ |
| 本機範例實際回填 | 明天早上就會 | 到達車站。 |
| 正規化位置（x, y, 寬, 高） | (0.80, 0.30, 0.06, 0.19) | (0.72, 0.30, 0.06, 0.19) |

程式先檢查相鄰、同方向、未完語法及說話者線索。不同分格、已知不同人物、明顯回應、音效和部分像插話的開頭會阻止合併。最多連三框、合計 80 字。同一人的提示可以放寬距離，仍需檢查句法。

混有其他台詞的頁面會先保留原本的編號批次結果。只把符合條件的區間組成額外請求，避免重編全頁號碼影響無關台詞。若整頁剛好只有一組，便先合譯。切回各框時，用 `NLTokenizer` 找中文詞界，參考標點、原文比例及原譯文中可對齊的片段。所有片段必須能拼回完整譯文，且每片都有文字或數字。切分失敗時保留逐框結果，必要時重跑逐框翻譯。

[合句單元測試](../Tests/OTransCoreTests/SentenceTranslationTests.swift) 使用可控的假翻譯器，給定「明天早上，就會到車站了。」後，核對切點、框位、方向與合句編號。上表則來自實際 MLX 推論。兩者在「就會」的歸屬上不同，顯示「字沒丟、框沒移」仍不保證切點最自然。

### 知道誰在說話，能改善翻譯嗎？

「Manga + 氣泡」的 [Scene](../Sources/OTransCore/OCR/MangaScene.swift) 在 1,024 邊長的輸入上預測物件與遮罩。[SpeechLink](../Sources/OTransCore/OCR/SpeechLink.swift) 則把同一閱讀區重採樣為 800 × 800，按通道正規化後交給 MAGI 的文字與人物關聯模型。它輸出各 32 筆文字、人物候選和 32 × 32 的連結矩陣。先確認文字對得上氣泡，再在同一分格內找有明確優勢的人物候選。Scene 允許 CPU、GPU，Link 使用 CPU。

頁內編號只能描述這一頁的偵測結果。下一格同一個角色可能被畫成另一個物件，不能拿編號當永久姓名。八個畫面共 65 框，56 框對到氣泡、12 框找到候選人物，只有一對相鄰框新增「同一人」判斷。當輪兩版的文字、位置與譯文均相同。可重現的連結仍需要人工判斷是否正確。

另外，[ReadingNames](../Sources/OTransCore/Translate/ReadingNames.swift) 只在稱呼提供足夠證據時學名字，例如原文與譯文各只有一個可配對的帶銜稱呼。對照留在同一閱讀視窗的記憶體。第一個音譯本身可能就錯，若在同一視窗換書又沒改標題，可手動「清除快取與人名」。

### 讓重譯有理由，也要能拒絕它

[HyPolarity](../Sources/OTransCore/Translate/HyPolarity.swift) 分開處理否定、禁止、義務和無須做某事。例如「行かない」和「行かなくてはいけない」都有否定形式，後者卻表示必須去。只搜尋中文裡有沒有「不」，很容易讓前句的否定掩蓋後句的語意反轉。

[HyContext](../Sources/OTransCore/Translate/HyContext.swift) 用編號描述回應、延續與說話者關係，一次背景請求最多八框。[HyRevision](../Sources/OTransCore/Translate/HyRevision.swift) 先找初譯可指出的問題，例如殘留假名、數字不合、問句消失、明示人稱相反或漏掉必要名字。候選除了要修好問題，還不能無故改變其他人稱、否定、疑問和已知姓名。日文省略了主語時，這些檢查也可能沒有足夠線索判定對錯。

兩輪不同的試驗可以看出限制。

- **收緊重譯條件。** 88 框中，採用重譯的數量由 14 降為 0，兩版人工可接受數同為 65。保留組同為 45 / 58。沒有採用不等於沒有發出請求，這一輪無法估算新條件實際放行的品質。
- **視覺框與合句分離。** 另測 23 個新畫面、189 框，及 5 個舊案例、64 框。新畫面只有一組採用合句，且參與診斷。10 個保留畫面共 72 框都未觸發。合計四組都在 Jump+，其中有兩組語意或分配改善，一組銜接較順但專名不穩，另一組誤把插話接到上一句。實際觸發時，兩輪共八組配對的額外翻譯時間中位數為 0.201 秒。

兩輪擷取中，這 253 框的順序、位置和方向都相同，未加入合句的 245 框譯文未變。比對的是交給面板的框位，沒有逐像素測量氣泡輪廓。保留組沒有觸發正例，所以 v1.0.0 在 MLX 下雖預設開啟，仍標為實驗並可關閉。

## 翻頁與驗證

### 先撤掉錯頁，再等畫面穩定

讀者從 A 快速翻過 B 到 C，若 A 的推論最後才回來，最糟的情況是 C 上蓋著 A 的台詞。[Controller](../Sources/OTrans/App.swift) 在畫面變更時先取消舊工作，在快取命中與新翻譯完成後也都要通過 `stillCurrent` 才能顯示。

| 訊號 | 做法 | 可以決定什麼 |
|---|---|---|
| [輸入活動](../Sources/OTransCore/Capture/TurnActivity.swift) | 約每 22 毫秒檢查按鍵、左鍵與捲動的事件總數，變化後等 0.32 秒安靜期 | 可暫藏舊面板。無需讀取按鍵內容、滑鼠位置，也不據此認定已翻頁。 |
| [視窗影像串流](../Sources/OTransCore/Capture/WindowChanges.swift) | 最長邊 640 像素，不擷取音訊，佇列只保留最新一個灰階樣本 | 可立即發現變動。動畫影格不能累計成穩定確認。 |
| [定時取樣](../Sources/OTransCore/Capture/PageChange.swift) | 約每 0.36 秒比對一次，若待確認畫面又變了就歸零 | 自動模式在候選畫面之後，再有兩次穩定確認才啟動下一頁。 |

縮圖被壓成 64 × 48 灰階，略過邊緣後切成 8 × 6 格。每格 7 × 6 個樣點，亮度差超過 22 才算變動，格內至少 4 點變動才算該格有變。必須至少 4 格且合計 48 點變動才算換頁。游標或小按鈕通常影響有限。大幅捲動、選單展開和動畫仍可能誤觸，模擬翻頁也可能沒更新輸入計數。

### 第 62 頁為何等了 22.55 秒？

那頁只有三個正文框。從時間戳回看，Vision 的整窗請求開始後，過了 18.919 秒才進到第一個分區，稍後才查詢 Ollama。舊版核心單測 OCR 又花了 23.11 秒。耗時集中在少字頁的選用補框工作。日誌出現 E5RT 錯誤，但不足以判斷框架內部原因。

修正方式是讓 [SupplementalDetection](../Sources/OTransCore/OCR/SupplementalDetection.swift) 在獨立工作中搜尋，每次有自己的結果通道。主流程最多等 1.25 秒，能先取到的批次就使用。通道結束後，舊請求晚到的結果無法混進新頁。若前次同步請求尚未結束，下一次直接略過選用補框，避免持續累積。這個時限只適用於 Manga OCR 的輔助搜尋，沒有套在使用者主動選用的 Apple Vision 上。

修正後同一頁三輪 OCR 為 1.63、0.25、0.25 秒。另一次簽署 App 實測從翻頁到看到三框約 4.99 秒，還包含等待畫面穩定、擷取、翻譯與觀察間隔。把這些時間分開，才能知道下一次應該優化哪一段。

### 從按鍵到畫面，還要驗哪些事情？

| 開發期實機觀察 | Kindle App | Dia Kindle | Dia Jump+ |
|---|---:|---:|---:|
| 顯示譯文的畫面 | 6 / 6 | 5 / 6 | 6 / 6 |
| 每組五次一般自動換頁，至面板顯示中位數 | 3.00 秒 | 3.32 秒 | 5.63 秒 |
| 快速雙翻後，最終面板符合目標 | 6 / 6 | 6 / 6 | 6 / 6 |

前兩欄取第三輪，Jump+ 使用另一次獨立版本。Dia 第一個畫面沒有讀到文字，下一頁能自動恢復。快速雙翻用目標頁面板的像素雜湊比對，前兩欄各有五次命中快取，Jump+ 六次全部命中。這能測錯頁與快取行為，不能據此保證從未翻過的新頁也一樣快，更不能排除兩次取樣間極短暫的殘影。

同一輪兩個 Kindle 閱讀器有 11 個面板與視窗外框吻合，重繪的 99 框都看到文字墨跡。人工校讀卻只有 63 框意思可接受，26 框有偏差，10 框有關鍵錯誤。**位置正確、偵測完整、日文讀對、中文譯對，必須分開驗證。**

### 自己動手重現

先按[進階安裝](setup.md)在原始碼目錄備妥工具。SwiftPM 執行檔從專案的 `Models/` 讀權重，公開版 App 則讀 Application Support。只裝過 DMG 的讀者若想跑下面的開發測試，請留意這個差異。

```sh
# 在專案根目錄下載及核對本機 MLX 權重
./scripts/fetch-models.sh --mlx-only

# 自製的兩個直書氣泡。每輪印出 JSON，含文字、秒數和記憶體取樣
swift run -c release HyBenchmark mlx 3 < docs/sample-page.json

# 另有本機 Ollama 和相同家族的 GGUF 時才跑這行
swift run -c release HyBenchmark ollama 3 < docs/sample-page.json
```

[範例輸入](sample-page.json) 只含自製日文和框位。撰文時實跑 MLX 三輪，兩框譯文每輪相同。初次含模型載入約 1.83 秒，其後約 0.11、0.08 秒，未計編譯。這是測試工具的最小例子，沒有經過截圖和 OCR。版本更新或裝置不同都可能影響結果。

有兩點容易導致比較失真。第一，以上 Ollama 指令沒指定服務 PID，記憶體只計測速程式。要與前面的取樣口徑一致，需把專用服務網址、服務 PID 依序加在輪數之後。第二，目前工具使用 MLX 預設的實驗合句，Ollama 保留原編號批次。若只想比較底層推論，要在本機測試副本呼叫 `HyMLX.shared.translate(page.rows, names: context, groupSentences: false)`，或選擇不會合句的輸入。前面的五頁比較完成於合句功能加入之前。

```sh
# 不需要真實書頁的分欄、複核與回填測試
swift test -c release --filter 'DenseColumnsTests|PaddleSmallTests|SentenceTranslationTests'

# 有 MLX 權重時，驗證實際生成、取消與批次回退
OTRANS_MLX_E2E=1 swift test -c release --filter HyMLXTests

# 需另備 Manga OCR 和 ogkalu。以合成氣泡比較兩個偵測器
OTRANS_OGKALU_E2E=1 swift test -c release --filter OgkaluTests

# 已安裝的 App 可單獨檢查模型和 Metal 資源
/Applications/OTrans.app/Contents/MacOS/OTrans --verify-mlx
```

撰文時啟用 MLX 和 ogkalu 整合測試，上述五組共 26 項通過。合成圖的 CTD、ogkalu 各跑兩次，四次都得到兩個偵測框和兩筆辨識結果。這能檢查載入與基本流程，不能代替漫畫校讀。

若要驗證新方法，先固定畫面和分組，再調規則。比較翻譯時兩版共用相同 OCR，換偵測器時則共用同一張圖。對每個畫面重拍，調換新舊版執行順序，保留冷啟動與異常慢的樣本。以自有漫畫標出所有氣泡，包含沒有任何模型找到的框，才有辦法估算全頁漏框率。只核對已偵測到的裁圖時，應如實標成可見範圍內的校讀。

[回到 OTrans](../README.md) · [轉換模型](../scripts/coreml/README.md) · [模型來源與使用條件](../MODEL-LICENSES.md) · [測試程式](../Tests/OTransCoreTests)
