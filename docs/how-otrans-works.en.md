# How OTrans translates manga in place on a Mac

[繁體中文](how-otrans-works.md) · **English**

[Install OTrans](../README.en.md) · [Watch the 10-second demo](https://github.com/julianshen/otrans/releases/download/v1.0.0/OTrans-Muse-10s.mp4) · [Build from source](setup.en.md#build-from-source)

Look at the two speech bubbles below. The dog is sniffing the ground. The boy is calling everyone to set off. Before a translation model sees a single word, the app has to work out which words belong to the dog, which column comes first and where the exclamation mark belongs. By the time the Chinese translation comes back, the reader may have turned the page.

![Two crops from the original Muse comic. Japanese on the left and vertical Traditional Chinese on the right occupy the same two bubbles.](images/muse-overlay.jpg)

*Both frames come from the Muse demo. In the lower bubble, Japanese “行くぞ、みんな！” becomes “大家，走吧！” in Traditional Chinese. “Everyone” moves from the end of the sentence to the beginning. Splitting a translation by the original character counts can put words in the wrong bubble.*

This article follows the project from its first Swift prototype to [v1.0.0](https://github.com/julianshen/otrans/tree/v1.0.0). The experiments used different builds and pages. We distinguish pages used for tuning, held-out pages that never informed a change, and synthetic tests. Timings come from local development runs and the example at the end. The edited video illustrates the result.

**Contents** · [Window capture](#window-capture-and-caching) · [Overlay](#the-floating-overlay) · [Vertical text](#vertical-text-and-detection) · [Core ML](#core-ml) · [Dense columns](#dense-columns-and-second-reads) · [Ollama](#ollama) · [MLX Swift](#mlx-swift) · [Cross-bubble translation](#translating-across-bubbles) · [Page turns and tests](#page-turns-and-validation)

## Window capture and caching

![An exact cache hit skips OCR and translation. Both paths recheck the window and page before display.](images/pipeline.en.svg)

SwiftUI’s `MenuBarExtra` exposes status and settings. The [global shortcut](../Sources/OTrans/Shortcut.swift) uses Carbon to register ⇧⌘T by default. The [controller](../Sources/OTrans/App.swift) coordinates tasks on the main actor. Pressing the shortcut during translation cancels the task. Pressing it again on a translated page hides the overlay. Before handling a new page the controller asks three questions.

### Is this still the same window?

[WindowTarget](../Sources/OTransCore/Capture/WindowCapture.swift) gets the frontmost process ID, then walks Quartz’s front-to-back list of visible windows. It picks a normal-layer window belonging to that process, at least 64 points across in each dimension. The window ID identifies the matching `SCWindow`. An `SCContentFilter(desktopIndependentWindow:)` isolates that window, excludes the overlay, and lets the app capture it without the cursor or shadow. The app converts points to pixels using `pointPixelScale`.

A browser can switch tabs without changing the window ID. OTrans also checks the title hash, dimensions and foreground process. Moving the window just moves the overlay. Resizing can reflow the page, so the old boxes become invalid. Tabs with identical titles can still pass these checks, which is one reason to check the pixels too.

### Is the captured page readable?

[Page](../Sources/OTransCore/Capture/Page.swift) draws the capture into a fixed RGBA layout. To avoid sidebars and controls, it samples the middle half of the width and the middle two-thirds of the height. If at least 99.5% of samples have all three color channels below 14, the app flags a possible black frame. Premultiplied alpha makes transparent pixels appear black too.

A dark scene can trigger this warning. A partial mask can escape it. Permission denial, a missing window and a black image are separate failure cases. OTrans respects capture restrictions.

### Do we need to run inference again?

The SHA-256 input includes the dimensions and all pixels in the fixed layout. Row padding and file metadata cannot change the key. [PageCache](../Sources/OTransCore/PageCache.swift) keeps up to 24 results with their positions in memory. A hit moves an entry to the end of the queue. Learning a new name, changing reading windows or saving preferences can invalidate previous translations.

Cache lookup requires exact pixels. Page-turn detection tolerates small differences. A fading toolbar can change the full hash while leaving the reader on the same page. Separating the two tests prevents a toolbar animation from triggering a translation while still protecting against an incorrect cache hit.

## The floating overlay

[Overlay](../Sources/OTransCore/Overlay/Overlay.swift) draws every bubble in one transparent `NSPanel` with a single `BubbleView`. Moving the reader only requires moving one panel, even when dozens of translations are visible.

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

`.nonactivatingPanel` leaves keyboard focus in the reader. `ignoresMouseEvents` lets clicks and scrolling pass through. The panel also uses `canJoinAllSpaces`, `fullScreenAuxiliary` and `ignoresCycle`. When a page turn looks possible, `orderOut` temporarily hides the panel without discarding the canvas. The app clears it once the page change is confirmed.

### Mapping Retina pixels back to the screen

Suppose the primary screen is 1,080 points tall. Quartz reports a 900 × 600 point window with its top-left corner at (120, 100). The image is 1,800 × 1,200 pixels. OCR returns a rectangle at (1,350, 240) with size 180 × 360.

| Step | Calculation | Result as (x, y, width, height) |
|---|---|---|
| Position the panel | For AppKit’s y coordinate, subtract the window’s bottom edge from the primary screen height | (120, 380, 900, 600) points |
| Normalize the OCR box | Divide x and width by 1,800, y and height by 1,200 | (0.75, 0.20, 0.10, 0.30) |
| Restore the box inside the canvas | Scale by the width and height in points | (675, 120, 90, 180) points |
| Draw the backing | Expand by four points on each side and clip to the canvas | (671, 116, 98, 188) points |

`BubbleView.isFlipped` is true. Inside it, y grows down from the top left. Flipping each bubble a second time can put an upper-right caption in the lower right, even with the outer panel perfectly aligned. The backing is white at 0.93 opacity and the text sits two points inside it.

Horizontal layout uses a binary search over font sizes, measuring wrapped text at each step. [VerticalLayout](../Sources/OTransCore/Overlay/VerticalLayout.swift) substitutes vertical forms for quotation marks, brackets and ellipses. For N characters in C columns, each column needs `ceil(N/C)` rows. The cell pitch is the smallest of the available width per column, available height per row and 52 points. OTrans tries every column count and picks the largest pitch, then sets type at 89% of that pitch. Characters advance down each column, starting on the right. A long translation in a tiny bubble can still become hard to read.

## Vertical text and detection

### Teaching Vision to read a mixed page

[JapaneseOCR](../Sources/OTransCore/OCR/JapaneseOCR.swift) uses revision 3 of `VNRecognizeTextRequest` in accurate mode with `ja-JP`. It converts Vision’s normalized, bottom-left rectangles to top-left pixel coordinates. For fine print on large pages, four overlapping crops give the recognizer more pixels. Discarding detections cut by a crop boundary helps avoid duplicate or truncated lines.

[VerticalText](../Sources/OTransCore/OCR/VerticalText.swift) also locates character cells. It lays the glyphs from each vertical column into a horizontal row, keeping each glyph upright. The row number maps the result back to its source column. Small kana beside the main characters may be *furigana*, a pronunciation guide. The app compares width, spacing and overlap along the column. Deleting every narrow strip would also delete short replies.

| Development comparison | Apple Vision | Manga OCR at the time |
|---|---:|---:|
| Exact matches on readable body text, Kindle app pages 49–60 | 24 / 48 | 48 / 48 |
| Deletions, insertions and substitutions over 467 characters | 89, 4, 13 | 0, 0, 0 |
| Sound effects and shouts with a detected box | 13 / 14 | 9 / 14 |
| Exact body-text matches on a different book in Dia’s Kindle reader | 28 / 29 | 27 / 29 |

The comparison normalized character widths, ignored whitespace and typesetting punctuation, and kept the long vowel mark. Pages 49–60 helped tune the rules. The perfect score only describes that subset. Finding a box around a sound effect says little about its transcription. Vision remains available and can suggest extra locations on sparse pages in the Manga OCR path.

### Why keep CTD?

[Comic Text Detector](../Sources/OTransCore/OCR/MangaDetector.swift) predicts text blocks and a line mask. The blocks locate whole regions. The mask shows which strokes are connected. The app multiplies objectness by the higher class score and discards candidates scoring 0.38 or less. It processes the rest in descending score order and suppresses candidates with an intersection over union above 0.38 against a retained box. Those two identical thresholds measure different things.

The mask uses eight-connected components, so diagonally adjacent pixels can belong together. A 0.45 threshold finds extra lines across the page. Within a known box the threshold drops to 0.30. Elongated components vote on orientation by pixel count. Box proportions break ties. A wide bubble can therefore hold several vertical columns.

The alternative ogkalu detector recognizes bubbles, text inside bubbles and text outside them. In a [14-screen comparison](../Benchmarks/Ogkalu.md), exact matches rose from 85 to 87 out of 90 reviewable units in the union of both detectors. But across 70 matched boxes the median area ratio was 1.64. A much larger white backing can hide artwork. Regions missed by both detectors were outside the denominator.

In **Manga 混合** (Hybrid), CTD goes first. The [ogkalu model](../Sources/OTransCore/OCR/OgkaluDetector.swift) runs when there are no blocks or when eligible vertical blocks show low confidence, staggered column tops or a suspicious gutter. It takes a 640 × 640 image and returns 300 boxes with three class scores each. [Split validation](../Sources/OTransCore/OCR/HybridDetection.swift) looks for two distinct supporting bubbles. The merged children must contain one to two times as many letters as the parent and preserve a longest common subsequence covering at least three-quarters of the original letters. Swift’s `isLetter` includes kana and kanji. Recovering a missing box requires matching text from two different crops.

On a different set of 15 new screens, the second detector ran 10 times. It split eight merged regions on seven screens and recovered no standalone missing boxes. The median paired OCR cost was 77 ms. Six held-out screens accounted for seven of the splits. This is stronger evidence for correcting merged boxes than for increasing recall across a page.

## Core ML

Manga OCR started out in Python. Porting it to Swift meant preserving how it picks the next character. A different resize algorithm can move a box by a few pixels. Even if the first character is right, handing the wrong candidate’s history to the next step can derail the rest of the sentence. We split the work into three models with fixed input shapes. Swift handles cropping, stopping and candidate search.

![The encoder computes image keys and values once per crop. Step scores continuations and Swift reorders history by parent beam.](images/decoder.en.svg)

### From weights to files a Mac can load

1. The [download script](../scripts/fetch-models.sh) retrieves the CTD ONNX file and the Manga OCR configuration, vocabulary and PyTorch weights from pinned upstream sources. The [export script](../scripts/coreml/export.sh) verifies SHA-256 checksums. Conversion uses an isolated Python 3.12 environment. The running app needs only the compiled models and vocabulary.
2. [convert.py](../scripts/coreml/convert.py) reconstructs the operations in this particular CTD graph. It keeps the block output and the first channel of the line mask. Unsupported nodes stop conversion. A different ONNX graph would need its own review.
3. [ocr.py](../scripts/coreml/ocr.py) splits the original weights between `Encoder`, which runs once per crop, and `Step`, which runs once per decoding step. Both models run in evaluation mode when `torch.jit.trace` records their operations on fixed-shape examples.
4. `coremltools.convert` targets `mlprogram` for macOS 14 or later. We save a `.mlpackage`, compile it to `.mlmodelc` with `xcrun coremlcompiler compile` and install it alongside the matching `vocab.txt` in `MangaOCR/`. [LocalModels](../Sources/OTransCore/LocalModels.swift) looks for a complete model family in the app bundle first, then in Application Support. This keeps different versions from getting mixed.

| Component | Inputs and outputs | Conversion precision | Devices Swift allows |
|---|---|---|---|
| Detector | `images [1,3,1024,1024]` → `blocks [1,64512,7]` and `lines [1,1,1024,1024]` | FP32 | CPU, GPU |
| Encoder | `pixels [1,3,224,224]` → `memory [4,197,768]` | FP16 internally, FP32 output | CPU, GPU |
| Step | Tokens, position, two kinds of memory and a mask → `logits [4,6144]` and `fresh [4,4,768]` | FP32 | CPU |
| PaddleSmall (optional) | `pixels [1,3,48,960]` → `ids` and `scores`, both `[1,120]` | FP32 | CPU |

[MLModelConfiguration](../Sources/OTransCore/OCR/MangaOCR.swift) specifies which devices the scheduler can use. With `.cpuAndGPU`, individual layers may still run on the CPU. This OCR path excludes the Neural Engine. Compute precision, device selection and output data type are independent choices.

### Pixel layout is part of the model

[MangaImage](../Sources/OTransCore/OCR/MangaImage.swift) preserves the source RGB color space where possible, accounts for premultiplied alpha and converts to grayscale with fixed luminance coefficients. During development, converting every image to sRGB shifted some boxes by a few pixels. The images looked identical to us. The difference mattered for a crop that barely enclosed the last stroke.

The detector scales the longer side of the reading area to 1,024 pixels, preserving the aspect ratio. The image starts at the top left and padding takes the value `114/255`. Mapping detections back means dividing by the scale factor and restoring the cropped left margin. The recognizer resizes each box to 224 × 224, maps luminance from `[0,1]` to `[-1,1]` and duplicates the grayscale plane across three channels in batch, channel, height, width order.

Swift reads `MLMultiArray` through pointers. It checks data types, dimensions and strides first, ignoring strides for axes of length one. Only then can it safely use `i × 7` to find candidate i or `beam × 6144` to find the scores for one path. Assuming a strided tensor is contiguous can produce surprisingly plausible wrong characters.

### Why does the encoder output have dimensions 197 and 4?

A 224-pixel side fits 14 patches of 16 pixels. Each 16 × 16 patch becomes a vector. The 196 patches plus one classification token give 197 positions. After adding position information, the vectors pass through 12 vision transformer layers. Each position has 768 values, split across 12 attention heads with 64 dimensions each.

In attention, the query Q describes what we are looking for, keys K determine how well each position matches and values V hold the information to retrieve. For a 64-dimensional head the calculation is `softmax(QKᵀ / 8 + mask) V`. The code multiplies by 0.125 to divide by eight.

Every new character looks back at the same image. The encoder precomputes image K and V for both decoder layers and stacks those four projections into `[4,197,768]`. **The 4 counts two layers times two projections.** The four candidate paths happen to have the same count. They all share this image memory.

### How does Step compute just one new token?

[MangaDecoder.read](../Sources/OTransCore/OCR/MangaDecoder.swift) starts with `[CLS]`, ID 2. At each step it sends only the current token and position alongside the cached state. Each of the two decoder layers attends first to the text so far and then to the image. The output contains raw scores, or logits, for every token in the vocabulary.

| Input | Shape | Purpose |
|---|---|---|
| `tokens` | `[4,1]` Int32 | Current tokens for four paths. At the first step only one is active. The code fills the fixed-size input and evaluates just the active path. |
| `position` | `[1,1]` Int32 | Position index shared by all paths at this step. |
| `memory` | `[4,197,768]` | Image keys and values for cross-attention, shared across the crop. |
| `history` | `[4,4,127,768]` | One pair of text K and V per layer, storing the prefix of each of four paths. |
| `mask` | `[1,1,1,128]` | Starts at −10,000 everywhere. Valid positions open up one by one as their values change to zero. |

`Step` combines the current K and V with the history. At step zero only the current token is visible. Step i adds i earlier positions. The output `fresh` contains only the new keys and values. Each FP32 history buffer takes `4 × 4 × 127 × 768 × 4 = 6,242,304` bytes. Two alternating buffers take about 11.9 MiB before counting the image, weights or intermediate tensors.

Suppose the four winning paths descend from parents 2, 2, 0 and 3. Updating in place would overwrite path 0 before the third winner could read it. Instead, `advance` copies each valid prefix from the old buffer by parent index, appends that parent’s new K and V and writes the result into the other buffer. Each step also drains short-lived inference objects in an `autoreleasepool` and checks for cancellation.

### How do four paths become one Japanese sentence?

1. Subtract the maximum logit in each row before exponentiation to reduce overflow. Accumulate log probabilities and skip continuations that repeat a trigram.
2. Choose up to eight continuations across all active paths. High-ranking paths ending in `[SEP]` (ID 3) enter the completed set. Up to four other paths continue.
3. Stop after four completed paths or 127 steps. The start token brings the total limit to 128. This recognizer ranks final paths by cumulative log score divided by the square of generated length.
4. Map IDs back through the vocabulary, strip special tokens and spaces, and normalize ellipses. Map any runner-up characters to positions in the normalized string too. Expanding one “…” into three dots would otherwise shift every subsequent correction.

### How did we check the conversion?

We compared numbers first, then what a reader sees. Before export, a fixed random seed produced identical inputs for ONNX Runtime and the reconstructed PyTorch detector. Relative and absolute tolerances were 0.001 and 0.005. We then fed four prescribed sequences to the original and split recognizers and compared logits at each of the first four steps with both tolerances set to 0.001. These checks precede export, so they leave the Core ML runtime untested.

After export, we ran Python and Swift on the same screens, comparing text including punctuation, position, orientation and order. Across 17 screens and 88 boxes in the Kindle app and Dia, all three runs agreed. Both implementations also missed some of the same sound effects.

| Port comparison | Median warm Python OCR | Median warm Swift Core ML OCR | Main text matching the reference in both |
|---|---:|---:|---:|
| Kindle app | 1.011 s | 0.291 s | 48 / 48 |
| Kindle in Dia | 1.663 s | 0.473 s | 27 / 29 |

Timings include grouping and use the last two runs per screen. Python ran ONNX Runtime and PyTorch on the CPU and paid for PNG encoding and interprocess transfer. Swift could schedule detection and encoding on the GPU. The difference measures the entire OCR pipeline. The earlier Vision comparison used a separate run, so the tables cannot be combined into a single ranking. [Environment and conversion commands](../scripts/coreml/README.md)

## Dense columns and second reads

One box held 38 columns and roughly 606 characters. Even a perfect detection would exceed the 128-token decoding limit. Resizing the whole thing to 224 × 224 leaves about six pixels per column. Rereading the same thumbnail offers little help.

![An original Japanese example. Identify columns from right to left, locate character cells and decode them in reading order.](images/columns.en.svg)

[DenseColumns](../Sources/OTransCore/OCR/DenseColumns.swift) measures the horizontal and vertical distributions of ink to estimate column and character spacing. It excludes lines spanning the box, looks for a regular pattern across adjacent columns and rearranges the main characters into shorter columns. Each column must pass length and confidence checks. If fewer than three quarters are reliable, the split is discarded. The budget is 64 columns per page. When detection yields narrow fragments, [FragmentedColumns](../Sources/OTransCore/OCR/FragmentedColumns.swift) first tries to reconstruct a rectangle.

**Three sources of evidence guide corrections.**

- For a suspicious character, reread the crop twice with different margins. Both reads must support the same alternative, and neighboring characters and scores must agree. Genuine stutters and repeated sounds make blanket deduplication risky.
- [CandidateContext](../Sources/OTransCore/OCR/CandidateContext.swift) considers only alternatives the recognizer proposed for the same prefix. It consults nearby raw readings and known names. It ignores corrections made in the current pass so one error cannot propagate to every later box.
- [PaddleSmall](../Sources/OTransCore/OCR/PaddleSmall.swift) checks suspect columns. It keeps each vertical character upright and lays up to 20 cells across a 48 × 960 strip. It returns IDs and scores for 120 time steps. CTC decoding collapses adjacent repeats before removing blanks, so `A A blank A` becomes two As. If a difference merits another look, the second pass shrinks the glyphs from 46 to 40 pixels and takes the square root of grayscale values. [ColumnConsensus](../Sources/OTransCore/OCR/ColumnConsensus.swift) limits which characters can change. The budget is 24 columns per page.

We ran three versions on identical images to isolate the effect of each change. Each cell reports edit distance and estimated character error rate (CER). After normalizing full-width and half-width forms and stripping typographic marks, we divide the sum of deletions, insertions and substitutions by the reference character count.

| Dense text used for tuning | Previous version | Column reconstruction only | Reconstruction + Paddle |
|---|---:|---:|---:|
| 21 columns, 351 characters | 13 / 3.7% | 13 / 3.7% | 12 / 3.4% |
| 38 columns, 606 characters | 493 / 81.4% | 39 / 6.4% | 37 / 6.1% |

Reconstructing the columns accounted for most of the gain in the second passage. Paddle saved three edits across both passages. We tuned on both. Paddle made no visible changes on fresh dialogue pages. We still need held-out prose at comparable density.

Handwritten sound effects, white lettering on black and halftone screens pose different problems. A grid can look like evenly spaced type. Reversed text swaps foreground and background. See [ScreenTone](../Sources/OTransCore/OCR/ScreenTone.swift), [SubtitleInk](../Sources/OTransCore/OCR/SubtitleInk.swift) and [MangaEffects](../Sources/OTransCore/OCR/MangaEffects.swift) for stroke checks and rereads. When distorted lettering produces no candidate, the translator has no source text to work with.


## Ollama

Ollama made early model comparisons simple. With the reader open and OCR results fixed, we could switch models by changing a local tag. That helped separate a misread Japanese sentence from an accurate reading that translated poorly.

[LocalModel and Ollama](../Sources/OTransCore/Translate/Ollama.swift) accept only HTTP loopback addresses, defaulting to `http://localhost:11434`. The client normalizes localhost to 127.0.0.1, rejects credentials, queries and extra paths, uses an ephemeral `URLSession` and refuses redirects. Before translating it calls `/api/show` and rejects responses identifying a remote host or model. The local service receives text and instructions. Images stay with the recognizer.

**Each model needs its own prompt format.** TranslateGemma uses `/api/chat` with a user message specifying Japanese, Traditional Chinese for Taiwan and translation-only output. With Hy-MT3 GGUF, applying a server-side chat template once dropped the user text. Swift now builds the single-turn prompt with its special delimiters and sends it to `/api/generate` with `raw: true`. Both paths disable streaming and use temperature zero. Here is an original example with the exact Hy-MT3 instruction to translate into Traditional Chinese and return only the result. The dialogue means “Going home already?” and “Not yet.”

```text
<｜hy_begin▁of▁sentence｜><｜hy_User｜>将以下文本翻译为繁体中文，注意只需要输出翻译后的结果，不要额外解释：

[1] もう帰るの？
[2] まだだよ。<｜hy_Assistant｜>
```

The first pass numbers the entire page, retaining each box’s ID and adjusting separators for possible continuations. The response must map back to every box in order. For missing numbers, truncation or extra commentary, batches of four or more split near the middle at a contextual boundary. Smaller batches fall back to individual boxes. If just one box still contains kana, the app can first retry it with its neighbors. If validation fails, the app avoids guessing which bubble a translation belongs to.

### Is a larger model worth the wait?

Each row below compares models on identical inputs. **The three rows use different test sets.** Compare timings within each row.

| Comparison | Method | Observations |
|---|---|---|
| TranslateGemma 4B vs. 12B | Same three pages, glossary and colloquial corrections disabled, nine warm requests each | 1.22 vs. 6.49 s per page on average. 12B handled some accusations and commands better but still misread relationships. |
| TranslateGemma 4B vs. Hy-MT3 1.8B | Six Dia screens with output, 37 boxes, three consecutive rounds | Mean time for all six screens was 6.68 vs. 4.74 s. Of 28 comparable boxes, Hy won 11, 4B won 3, 9 were similar and both struggled on 5. |
| Apple Translation vs. Ollama Hy-MT3 | 12 Kindle app pages, 66 boxes, 25 suitable for judging meaning | Median warm time was 1.04 vs. 0.70 s per page. Apple won 3 boxes and Hy won 5, with 17 ties. Removing one particular page reversed the ranking. |

[Apple Translation](../Sources/OTransCore/Translate/AppleTranslation.swift) uses system Japanese and Traditional Chinese resources and maps responses back by ID. Batch submission makes alignment convenient but tells us little about how much context the model shares across requests. On macOS 15 or later it provides another option for readers who want to avoid installing a model server.

## MLX Swift

Core ML turns images into Japanese. MLX Swift turns Japanese into Chinese. OTrans controls image sizes and the four OCR paths directly. For translation it uses the text generator in [MLX Swift LM](https://github.com/ml-explore/mlx-swift-lm/tree/ca661dc6885f8603e911746838b60d312439a368). **The two stages have separate weights, vocabularies and attention caches.** They exchange an array of [Dialogue](../Sources/OTransCore/OCR/Dialogue.swift) values.

### What gets stored in four bits?

The [installer](../scripts/fetch-hy-mlx.sh) downloads [illitan’s Hy-MT3 1.8B 4-bit](https://huggingface.co/illitan/Hy-MT3-1.8B-4bit/tree/4c409dc781de38d5d869dd5048d0590340bb0d7d), already quantized. The Ollama comparison uses a GGUF Q4_K_M from the same model family. The files and quantization schemes differ, and that difference is part of the comparison.

Look at the header of `model.safetensors`. The first layer’s query projection is logically a 2,048 × 2,048 matrix, stored in three parts.

| Tensor | Type and shape on disk | Meaning |
|---|---|---|
| `q_proj.weight` | U32 `[2048,256]` | Each 32-bit integer packs eight 4-bit values, yielding 2,048 values per row. |
| `q_proj.scales` | BF16 `[2048,32]` | One scale per 64 weights, or 32 groups per row. |
| `q_proj.biases` | BF16 `[2048,32]` | One offset per group for reconstructing weights. This is separate from a linear layer’s output bias. |

With affine quantization, we can approximate a weight as `w ≈ scale × q + bias`. The packed integers above occupy 2 MiB. Scales and offsets take another 256 KiB. The first normalization layer still uses BF16 weights. Four bits describes the compressed weights and tells us little about total process memory.

The installer checks every file against a [SHA-256 manifest](../scripts/hy-mlx.sha256). At inference time [HyMLX](../Sources/OTransMLX/HyMLX.swift) checks the required files, the exact weight file size of 1,007,776,147 bytes, `hunyuan_v1_dense`, 32 layers, four bits, groups of 64 and the end tokens. This runtime check covers compatibility. Full file verification happens at installation.

### From the model folder to the first token

1. **Locate resources.** Look in the app bundle or `~/Library/Application Support/OTrans/Models/Hy-MT3-1.8B-4bit/`. The [packaging script](../scripts/build-app.sh) must also include `mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib`. MLX needs that Metal library to run inside the app.
2. **Load once.** `HyMLX` is an actor. The first request creates a `Task<ModelContainer, Error>` and stores it before awaiting it. Another request arriving while the first is suspended can await the same task. Unloading increments a generation counter, cancels the task, drops references and clears reusable buffers. The counter prevents a delayed failure from clearing a newer task.
3. **Check the template.** `LocalLoader` loads the tokenizer from a local directory only. The code reuses prompt construction and fallbacks from `Ollama.translateHy`, substituting `model.perform` for generation. This path creates no HTTP client. The prompt already contains a start marker, so `addSpecialTokens` is off. Checking for 120000 and 120006 at the start and 120007 at the end catches accidental double wrapping.
4. **Bound the length.** Tokenize first. One Japanese character need not correspond to one token. OTrans allows 4,096 tokens for prompt and output combined. Contextual retries have an additional output budget of 128 to 1,024 tokens. The smaller limit wins. An empty result signals the caller to split a batch when no space remains.

### What happens to a token?

![Hy-MT3 divides 16 query heads into four groups. Each group shares one key head and one value head.](images/mlx-gqa.en.svg)

The model configuration and pinned [Hunyuan.swift](https://github.com/ml-explore/mlx-swift-lm/blob/ca661dc6885f8603e911746838b60d312439a368/Libraries/MLXLLM/Models/Hunyuan.swift) specify a hidden size of 2,048, 16 query heads of 128 dimensions each, four key heads and four value heads. This is grouped-query attention (GQA). Queries in the same group can ask different questions of the same keys and values.

Each layer applies RMSNorm, projects Q, K and V and adds rotary position information to Q and K. The current cache supplies the position offset so the second token keeps its place in the sequence. The projected attention output is added to the original vector. A second normalization leads into a feed-forward network computing `down(silu(gate(x)) × up(x))` with an intermediate width of 6,144, followed by another residual addition. That width happens to match the size of the Manga OCR vocabulary.

[TokenIterator](https://github.com/ml-explore/mlx-swift-lm/blob/ca661dc6885f8603e911746838b60d312439a368/Libraries/MLXLMCommon/Evaluate.swift) starts with **prefill**, reading the prompt and building K and V for each layer. During **decoding** it appends one token at a time and reuses those keys and values. MLX passes the next token and cache state together to `asyncEval` so pending updates do not keep a growing chain of earlier intermediate results alive. OTrans creates a new iterator per request. Across pages it retains the model and explicitly collected names. Generation history ends with the request.

For a single sequence with two bytes per K or V value, the cache works out to 32 layers × 2 (K and V) × 4 heads × 128 dimensions × 2 bytes, or about 64 KiB per token. Retaining all 4,096 positions would take about 256 MiB. Actual allocations depend on data types, chunking, temporary storage and the allocator. `Memory.cacheLimit = 128 * 1024 * 1024` limits MLX’s cache of reusable buffers. The model and the app can each use more than 128 MiB.

### How do we know a translation finished?

Here is the essential control flow from [HyMLX.translatePage](../Sources/OTransMLX/HyMLX.swift).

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

At temperature zero this library version picks the highest-scoring token. OTrans decodes a usable answer only after an end marker. If the budget runs out first, a partial answer could omit the last bubble, so the caller gets an empty result and can retry. Checking cancellation inside the loop lets a page turn interrupt generation.

### Speed and memory trade-offs

We tested a Release build on an M4 Pro Mac with 24 GiB of unified memory. Two Kindle pages contained 19 boxes and three Dia screens contained 21. We fixed the OCR text, order, positions, speaker hints and initial names for each round. We ran an isolated Ollama service, stopped it, then ran MLX. Each backend ran three consecutive rounds. The first includes loading, and the warm mean uses rounds two and three. These times exclude capture, OCR and drawing.

![Warm timings with identical OCR. The largest gain came on two long Kindle pages. Short Dia lines showed little difference.](images/latency.en.svg)

| Translation time for all five screens | Round 1 | Round 2 | Round 3 | Warm mean |
|---|---:|---:|---:|---:|
| Ollama · Hy-MT3 Q4_K_M | 31.37 s | 27.44 s | 28.28 s | 27.86 s |
| MLX · Hy-MT3 4-bit | 11.15 s | 9.20 s | 10.67 s | 9.94 s |

MLX was about 2.8× faster across these five screens. The two Kindle pages contained roughly 1,130 characters, while the three Dia screens totaled about 210. For Dia alone, the totals were 1.96 and 1.84 seconds. MLX was about 0.03 seconds slower on one screen. The overall ratio depends heavily on how much text a page contains.

[HyBenchmark](../Benchmarks/HyBenchmark/HyBenchmark.swift) sampled `proc_pid_rusage` every 50 ms. For Ollama it summed the Swift benchmark, the dedicated server and its children at each sample. For MLX it measured the Swift process doing inference. Sampled peak physical footprints were **939 MiB for Ollama and 1,955 MiB for MLX**. RSS and footprint have different coverage and cannot be added. These figures exclude the rest of the desktop and the reader.

One reviewer compared source and translation without blinding and rated each box usable, partly off or critically wrong. Ollama scored 27, 6 and 7 boxes respectively. MLX scored 27, 9 and 4. Five boxes improved, three regressed and 32 stayed in the same category. These ratings include errors inherited from OCR. We chose MLX as the default for its speed on long passages and because it needs no background server. Ollama remains available for tighter memory budgets or different models.


## Translating across bubbles

### Two bubbles, one sentence

Suppose the right bubble says “明日の朝には” (by tomorrow morning) and the left continues “駅に着くよ” (we’ll reach the station). The right bubble gives the time, the left gives the event. Together they read “明日の朝には駅に着くよ”. One large white rectangle would cover the artwork in between. Translating the pieces independently risks treating a time phrase as a complete thought.

[SentenceTranslation](../Sources/OTransCore/Translate/SentenceTranslation.swift) separates visual regions from translation units. Each `Dialogue` keeps its geometry, orientation and page cues. Just before translation, the app groups adjacent indices. After mapping the translated pieces back, it links them with `translationGroup`.

| Stage | Right bubble | Left bubble |
|---|---|---|
| OCR in reading order | 明日の朝には | 駅に着くよ |
| Actual local translation after splitting | 明天早上就會 | 到達車站。 |
| Normalized position (x, y, width, height) | (0.80, 0.30, 0.06, 0.19) | (0.72, 0.30, 0.06, 0.19) |

The app checks adjacency, shared orientation, unfinished syntax and speaker clues. Different panels, known different speakers, clear replies, sound effects and some openings that suggest an interruption block a merge. Groups are limited to three boxes and 80 characters. Evidence of a shared speaker relaxes the distance limit, but syntax still matters.

On a page with other dialogue, the original numbered batch result stays available. Only eligible spans get an extra request, keeping unrelated lines under their original numbers. If the page contains exactly one group, the app tries a joint translation first. To split the result, `NLTokenizer` finds Chinese word boundaries. Punctuation, source length ratios and matching fragments in the original translation help rank the cuts. The pieces must reconstruct the full translation and each must contain a letter or number. If splitting fails, OTrans keeps the individual translations or requests them again.

The [sentence grouping tests](../Tests/OTransCoreTests/SentenceTranslationTests.swift) use a controlled translator returning “明天早上，就會到車站了。” to check the split, geometry, orientation and group ID. The table above uses real MLX output. They assign “就會” (roughly “will”) to different bubbles. Even when every character survives and every box stays in place, the cut can still sound awkward.

### Does knowing the speaker help?

In **Manga + 氣泡** (Manga + Bubbles), [Scene](../Sources/OTransCore/OCR/MangaScene.swift) predicts objects and masks on a 1,024-pixel square. [SpeechLink](../Sources/OTransCore/OCR/SpeechLink.swift) resamples the same reading area to 800 × 800 and normalizes each channel for MAGI’s text-to-character association model. It returns 32 text candidates, 32 character candidates and a 32 × 32 link matrix. OTrans first matches text to a bubble, then looks for a person with a clear lead in the same panel. Scene allows CPU and GPU. Link runs on the CPU.

Object IDs are local to a page. The same person might be a new detection in the next panel, so an ID cannot serve as a permanent name. Across eight screens with 65 boxes, 56 matched bubbles and 12 had a candidate speaker. Only one adjacent pair gained a shared-speaker link. Text, positions and translations matched across both versions in this trial. A reproducible link still needs human review.

[ReadingNames](../Sources/OTransCore/Translate/ReadingNames.swift) learns names only when forms of address supply enough evidence. For example, both source and translation may contain a single matching name with an honorific. Mappings stay in memory for the reading window. The first transliteration can be wrong. When switching books in a window whose title stays the same, use **清除快取與人名** (Clear Cache and Names) to start over.

### When should a second translation replace the first?

[HyPolarity](../Sources/OTransCore/Translate/HyPolarity.swift) distinguishes negation, prohibition, obligation and lack of obligation. Both “行かない” (won’t go) and “行かなくてはいけない” (must go) contain negative forms. Searching for a single Chinese “不” (not) can let a negative in one clause hide a reversal in another.

[HyContext](../Sources/OTransCore/Translate/HyContext.swift) describes replies, continuations and speaker relationships by number, with up to eight boxes per contextual request. [HyRevision](../Sources/OTransCore/Translate/HyRevision.swift) looks for specific defects in the first translation, such as leftover kana, mismatched numbers, a lost question, reversed explicit pronouns or a missing name. A candidate must fix the defect while preserving unrelated pronouns, negation, questions and known names. When Japanese omits the subject, these checks may have too little evidence to judge.

Two separate trials illustrate the limits.

- **Stricter revision criteria.** Across 88 boxes, accepted revisions fell from 14 to zero. Manual review found 65 acceptable boxes in each version, including 45 of 58 in the held-out set. Requests can still run even when no revision is accepted. With zero acceptances, this trial tells us little about the quality of revisions that would pass.
- **Separate visual boxes and sentence groups.** We tested 189 boxes on 23 fresh screens and 64 boxes on five earlier examples. Only one new group was accepted on the fresh screens, and it went into diagnosis. None of the 72 boxes on 10 held-out screens triggered grouping. All four groups across both sets came from Jump+. Two improved in meaning or placement, one flowed better but had an unstable proper name, and one incorrectly attached an interruption to the previous sentence. Across eight paired observations over two runs, triggering this feature added a median 0.201 seconds of translation time.

Both captures agreed on order, position and orientation for all 253 boxes. The 245 boxes outside sentence groups kept their translations. We compared geometry sent to the overlay, without measuring bubble outlines pixel by pixel. With no positive cases in the held-out set, grouping remains experimental in v1.0.0. It is on by default for MLX and can be turned off.

## Page turns and validation

### Hide the old page before waiting for the next one

Imagine flipping quickly from A through B to C. If inference for A finishes last, dialogue from A could cover C. [Controller](../Sources/OTrans/App.swift) cancels old work when the page changes. Both cache hits and fresh translations must pass `stillCurrent` before display.

| Signal | Mechanism | What it can establish |
|---|---|---|
| [Input activity](../Sources/OTransCore/Capture/TurnActivity.swift) | Check event counts for keys, left clicks and scrolling about every 22 ms. Wait for 0.32 s of quiet after a change. | Temporarily hide the old panel. This needs neither key contents nor pointer positions. Input alone cannot establish a page turn. |
| [Window stream](../Sources/OTransCore/Capture/WindowChanges.swift) | Limit the long side to 640 pixels, omit audio and keep only the newest grayscale sample. | Detect movement promptly. Animation frames cannot count toward stability confirmations. |
| [Timed samples](../Sources/OTransCore/Capture/PageChange.swift) | Compare about every 0.36 s and reset the count if the candidate changes. | Automatic translation starts after the candidate and two further stable observations. |

The app reduces the thumbnail to 64 × 48 grayscale pixels, skips the edges and divides the interior into an 8 × 6 grid. Each cell contains 7 × 6 sample points. A luminance difference above 22 marks a changed point. Four changed points mark a changed cell. A page turn needs at least four changed cells and 48 changed points overall. A cursor or small button rarely moves that much. Large scrolls, menus and animation can still trigger false positives. Simulated turns may leave input counts unchanged.

### Why did page 62 take 22.55 seconds?

The page contained only three main text boxes. Timestamps showed a gap of 18.919 seconds between starting Vision’s full-window request and reaching the first subregion. The Ollama request came later. An OCR-only run of the old engine took 23.11 seconds. Most of the delay came from optional detection on a sparse page. Logs mentioned E5RT but did not establish the cause inside the framework.

[SupplementalDetection](../Sources/OTransCore/OCR/SupplementalDetection.swift) now runs separately, with a dedicated result channel per search. The main pipeline waits at most 1.25 seconds and uses whatever batches arrive in time. Once the channel closes, late results cannot leak into the next page. If a previous synchronous request is still running, the next pass skips supplemental search to avoid a backlog. This timeout covers only the optional search in Manga OCR. Choosing Apple Vision as the primary recognizer leaves it unrestricted.

After the fix, OCR took 1.63, 0.25 and 0.25 seconds on the same page. In a separate signed-app test, about 4.99 seconds elapsed between turning the page and seeing all three boxes. That includes settling, capture, translation and the observation interval. Separating these measurements helps identify what to optimize next.

### What else needs testing from keypress to display?

| Development observations on a Mac | Kindle app | Kindle in Dia | Jump+ in Dia |
|---|---:|---:|---:|
| Screens with visible translations | 6 / 6 | 5 / 6 | 6 / 6 |
| Median time to overlay over five ordinary automatic turns per reader | 3.00 s | 3.32 s | 5.63 s |
| Final overlay matched the target after a rapid double turn | 6 / 6 | 6 / 6 | 6 / 6 |

The Kindle results use the third run. Jump+ used a separate build. Dia found no text on the first Kindle screen and recovered automatically on the next. Rapid double turns were checked against pixel hashes of the target overlays. Both Kindle readers had five cache hits each and Jump+ had six. This tests stale pages and cache behavior. It cannot predict uncached latency or exclude a very brief flash between samples.

In that Kindle run, 11 overlays matched their window bounds and all 99 redrawn boxes contained visible text. Human review found only 63 acceptable translations, 26 with some deviation and 10 with critical errors. **Check placement, detection coverage, Japanese transcription and Chinese meaning independently.**

### Reproduce the experiments

Start with the [advanced setup guide](setup.en.md) in the source checkout. SwiftPM executables read weights from the project’s `Models/` directory. The public app reads Application Support. Installing the DMG alone leaves the development tools without their local models.

```sh
# From the repository root, download and verify the local MLX weights
./scripts/fetch-models.sh --mlx-only

# Two original vertical bubbles. Each round prints JSON with text, seconds and memory samples
swift run -c release HyBenchmark mlx 3 < docs/sample-page.json

# Only if local Ollama and the corresponding GGUF are also installed
swift run -c release HyBenchmark ollama 3 < docs/sample-page.json
```

The [sample input](sample-page.json) contains only original Japanese text and box positions. When we wrote this article, three MLX runs produced identical translations for both boxes. Including model loading, the first took about 1.83 seconds. The next two took about 0.11 and 0.08 seconds, excluding compilation. This minimal benchmark skips capture and OCR. Versions and hardware can change the results.

Two details matter for comparisons. First, the Ollama command above omits the server PID, so memory covers only the benchmark process. For the earlier sampling method, append the dedicated server URL and then its PID after the round count. Second, today’s benchmark uses the experimental MLX sentence grouping default while Ollama keeps the original numbered batch. To isolate inference, call `HyMLX.shared.translate(page.rows, names: context, groupSentences: false)` in a local test copy or choose input that cannot trigger grouping. The five-screen comparison predates that feature.

```sh
# Test columns, second reads and mapping back without real book pages
swift test -c release --filter 'DenseColumnsTests|PaddleSmallTests|SentenceTranslationTests'

# With MLX weights, test real generation, cancellation and batch fallback
OTRANS_MLX_E2E=1 swift test -c release --filter HyMLXTests

# With Manga OCR and ogkalu, compare both detectors on synthetic bubbles
OTRANS_OGKALU_E2E=1 swift test -c release --filter OgkaluTests

# Check the model and Metal resources in the installed app
/Applications/OTrans.app/Contents/MacOS/OTrans --verify-mlx
```

At the time of writing, all 26 tests across these five suites passed with the MLX and ogkalu integrations enabled. CTD and ogkalu each ran twice on the synthetic image. All four runs produced two detections and two readings. This checks loading and the basic pipeline. Real manga still needs a human reader.

To test a new approach, choose screens and hold out a subset before tuning. Give translators identical OCR or detectors identical images. Capture each screen repeatedly, alternate which version runs first and retain cold starts and unusually slow samples. To estimate how often the system misses bubbles across an entire page, annotate every bubble in a comic you own, including the ones all models missed. If you review only detected crops, report that narrower scope.

[Back to OTrans](../README.en.md) · [Model conversion (中文)](../scripts/coreml/README.md) · [Model sources and terms (中文)](../MODEL-LICENSES.md) · [Test suite](../Tests/OTransCoreTests)
