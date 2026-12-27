# OTrans

**繁體中文** · [English](README.en.md)

**在 Mac 上看日文漫畫，按 ⇧⌘T 就能原位讀繁中。** 直書從右往左讀，滑鼠可以直接穿過譯文翻頁。截圖、辨識和翻譯都在本機完成。

[**下載 Mac 版 DMG**](https://github.com/julianshen/otrans/releases/download/v1.0.0/OTrans-1.0.0-macos-arm64.dmg) · [其他格式與校驗檔](https://github.com/julianshen/otrans/releases/latest) · [觀看 10 秒示範影片（1080p）](https://github.com/julianshen/otrans/releases/download/v1.0.0/OTrans-Muse-10s.mp4)

[![Muse 漫畫示範。按下 Shift、Command 和 T，日文對話框原位顯示繁體中文直書。](docs/images/otrans-muse.gif)](https://github.com/julianshen/otrans/releases/download/v1.0.0/OTrans-Muse-10s.mp4)

*使用 Muse 製作的示範漫畫與 OTrans 實際譯文。影片已剪輯，播放時間不代表翻譯速度。*

## 第一次安裝

需要 **Apple Silicon Mac（M 系列）和 macOS 14 以上**。初次安裝需要網路，完成後可離線閱讀。以下用預設的 MLX 翻譯和 Apple Vision 辨識，無需 API 金鑰、Ollama、Python 或 Xcode。

1. **安裝 App。** 打開 [OTrans 1.0.0 磁碟映像](https://github.com/julianshen/otrans/releases/download/v1.0.0/OTrans-1.0.0-macos-arm64.dmg)，把 **OTrans.app** 拖到旁邊的 **Applications（應用程式）**。先別退出磁碟映像。
2. **安裝翻譯模型。** 在同一個磁碟映像雙擊 **Install-MLX.command**。終端機會下載並核對約 1 GB 的 Hy-MT3 1.8B 4-bit。看到「Hy-MT3 安裝完成」後，就能退出磁碟映像。
3. **允許螢幕錄製。** 從「應用程式」開啟 OTrans。按「前往授權」，到「系統設定 → 隱私權與安全性 → 螢幕錄製」或「螢幕與系統音訊錄製」允許 OTrans，再結束並重新開啟。
4. **試讀一頁。** 讓漫畫視窗位於最前方，等畫面停穩，按 **Shift + Command + T**。螢幕上方選單列會顯示「翻譯中…」。第一次載入模型會久一些。

> 公開版採 ad hoc 簽章，尚未經 Apple 公證。若 macOS 阻擋開啟，請先[檢查警告訊息與下載來源](docs/setup.md#安裝時遇到權限提示)。也可[自行編譯](docs/setup.md#從原始碼建置)。已使用 Apple 翻譯或本機 Ollama 的讀者可略過第 2 步，在設定切換引擎。

## 閱讀時怎麼操作

OTrans 是**選單列 App**。按螢幕上方的對話框圖示，就能開啟設定或查看錯誤訊息。

| 想做的事 | 操作 |
|---|---|
| 看譯文、回看原文 | 按 **⇧⌘T**，再按一次隱藏。翻譯中按下可取消。 |
| 手動翻下一頁 | 預設會撤下舊譯文。等新頁停穩再按 **⇧⌘T**。 |
| 連續自動翻譯 | 「設定 → 換頁偵測 → 自動翻譯新頁」並儲存。切回漫畫按一次 **⇧⌘T** 開始，想停止時再按一次。 |
| 改快捷鍵 | 「設定 → 全域快捷鍵」選擇組合後儲存。若瀏覽器也使用 ⇧⌘T，可試 **⌥⌘J**。 |
| 換書後人名沿用上一部 | 從選單列按「清除快取與人名」。 |

## 常見問題

**設定好了，怎麼確認可以翻譯？** 在「設定 → 本機翻譯」選 MLX，按「測試本機翻譯」。若提示缺少模型，重新打開 DMG 執行 `Install-MLX.command`。已下載的檔案會重新校驗。

**小字或密集直書漏讀怎麼辦？** 先放大頁面。公開版內建的選項是 Apple Vision，可另裝 [Manga OCR](docs/setup.md#安裝漫畫專用-ocr)。兩個氣泡被接成一句時，可在 MLX 設定關閉「跨氣泡合句翻譯（實驗）」。

**能用其他翻譯引擎嗎？** 可以。macOS 15 以上可選 Apple 翻譯並按「準備語言」。已有 Ollama 的讀者可選本機模型。[查看引擎設定](docs/setup.md#選擇翻譯引擎)

**為什麼出現黑畫面提示？** 純黑場景或受保護的閱讀視窗都可能觸發。先確認螢幕錄製權限，再換一頁有明顯文字的畫面重試。OTrans 不繞過擷取限制。

**書頁會存到哪裡？** 截圖不寫入磁碟。最近 24 頁的譯文與位置、人名記憶只保留在記憶體中，結束 App 即清除。另行安裝的模型存在 `~/Library/Application Support/OTrans/Models/`。

---

[圖解 OTrans 的實作與實測](docs/how-otrans-works.md) · [進階安裝、建置與測試](docs/setup.md) · [模型來源與使用條件](MODEL-LICENSES.md)
