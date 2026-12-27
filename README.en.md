# OTrans

[繁體中文](README.md) · **English**

**Press ⇧⌘T to read Japanese manga in Traditional Chinese on your Mac.** Translations appear over the original speech bubbles. Vertical text reads top to bottom, with columns running right to left. Click through the overlay to turn the page. Capture, text recognition and translation run locally.

[**Download OTrans for Mac**](https://github.com/julianshen/otrans/releases/download/v1.0.0/OTrans-1.0.0-macos-arm64.dmg) · [ZIP and checksums](https://github.com/julianshen/otrans/releases/latest) · [10-second demo in 1080p](https://github.com/julianshen/otrans/releases/download/v1.0.0/OTrans-Muse-10s.mp4)

[![A shortcut replaces vertical Japanese dialogue with Traditional Chinese in the same bubbles.](docs/images/otrans-muse.gif)](https://github.com/julianshen/otrans/releases/download/v1.0.0/OTrans-Muse-10s.mp4)

*The demo uses original artwork made with Muse and actual OTrans translations. The clip is edited for timing.*

**Language support.** OTrans 1.0 translates Japanese into Traditional Chinese. The interface is in Traditional Chinese. This guide pairs the labels you’ll see with their English meanings.

## First-time setup

You need **a Mac with Apple silicon (M series) running macOS 14 or later**. Connect to the internet for installation. You can read offline afterward. The default setup uses Apple Vision for recognition and MLX for translation. It requires no API key, Ollama, Python or Xcode.

1. **Install the app.** Open the [OTrans 1.0.0 disk image](https://github.com/julianshen/otrans/releases/download/v1.0.0/OTrans-1.0.0-macos-arm64.dmg). Drag **OTrans.app** to **Applications**. Leave the disk image open.
2. **Install the translation model.** Double-click **Install-MLX.command** in the disk image. Terminal downloads and verifies about 1 GB of files for Hy-MT3 1.8B 4-bit. When you see `Hy-MT3 安裝完成` (installation complete), eject the disk image. If you plan to use Apple Translation or a local Ollama model, skip this step and [select your engine](docs/setup.en.md#choose-a-translation-engine) after launching.
3. **Allow screen recording.** Open OTrans from Applications. Click **前往授權** (Open Permissions). In System Settings → Privacy & Security → Screen Recording or Screen & System Audio Recording, allow OTrans. Quit and reopen the app.
4. **Translate a page.** Bring your manga reader or browser window to the front. Once the page stops moving, press **Shift + Command + T**. The menu bar shows **翻譯中…** (Translating). The first page takes longer while the model loads.

> The public build has an ad hoc signature and has not been notarized by Apple. If macOS blocks the app or a script, [check the download and the exact warning](docs/setup.en.md#installation-warnings) before proceeding. You can also [build from source](docs/setup.en.md#build-from-source).

## While reading

OTrans lives in the **menu bar**. Click the speech bubble at the top of the screen to open **設定** (Settings) or see an error message.

| To… | Do this |
|---|---|
| Read the translation or check the original | Press **⇧⌘T** to show the translation. Press it again to hide it or cancel work in progress. |
| Translate one page at a time | Turn the page as usual. OTrans hides the old text. Press **⇧⌘T** when the new page settles. |
| Translate automatically | In **設定 → 換頁偵測** (Page changes), select **自動翻譯新頁** (Translate new pages) and click **儲存** (Save). Return to your reader and press **⇧⌘T** once to start. Press it again to stop. |
| Change the shortcut | In **設定 → 全域快捷鍵** (Global shortcut), choose a key combination and save. Try **⌥⌘J** if your browser already uses ⇧⌘T. |
| Clear names carried over from another book | Choose **清除快取與人名** (Clear cache and names) in the menu bar. |

## Troubleshooting

**How can I test the model?** In **設定 → 本機翻譯** (Local translation), choose MLX and click **測試本機翻譯** (Test local translation). If the model is missing, reopen the disk image and run `Install-MLX.command`. It verifies files you already have.

**Small or dense text is missing.** Zoom in first. You can also [install Manga OCR](docs/setup.en.md#install-manga-ocr) alongside Apple Vision. If separate speakers’ lines get translated as one sentence, try turning off **跨氣泡合句翻譯（實驗）** (Translate across bubbles) in the MLX settings.

**Can I switch engines?** On macOS 15 or later, select **Apple 翻譯** and click **準備語言** (Prepare languages). If you already use Ollama, select an installed local model. See [engine options](docs/setup.en.md#choose-a-translation-engine).

**Why did OTrans flag a black screen?** Dark scenes and capture-protected windows can both trigger the warning. Check the screen recording permission, then try a page with clearly visible text. OTrans respects capture restrictions.

**Where are my pages stored?** OTrans keeps screenshots off disk. It holds translations and coordinates for up to 24 pages in memory, along with names learned in the current window. Quitting clears them. Separately installed models live in `~/Library/Application Support/OTrans/Models/`.

---

[How OTrans works, with benchmarks](docs/how-otrans-works.en.md) · [Advanced setup and tests](docs/setup.en.md) · [Model sources and terms (中文)](MODEL-LICENSES.md)
