import OTransCore
import OTransMLX
import SwiftUI

struct SettingsView: View {
    let app: Controller
    @State private var draft: Preferences
    @State private var preset: ModelPreset
    @State private var customTag: String

    init(app: Controller, draft: Preferences) {
        self.app = app
        let current = ModelPreset(model: draft.model)
        _draft = State(initialValue: draft)
        _preset = State(initialValue: current)
        _customTag = State(initialValue: current == .custom ? draft.model : "")
    }

    private var selection: Preferences {
        var result = draft
        result.model =
            preset == .custom ? customTag.trimmingCharacters(in: .whitespacesAndNewlines) : preset.rawValue
        // Keep working Ollama settings if the user abandons an invalid edit.
        if draft.engine != .ollama, (try? result.ollamaSettings()) == nil {
            result.model = app.preferences.model
            result.address = app.preferences.address
        }
        return result
    }

    @State private var ocrFeedback = ""
    @State private var appleReady = false
    @State private var granted = CGPreflightScreenCaptureAccess()
    @State private var feedback = ""
    @State private var checking = false

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    HStack {
                        Label(
                            granted ? "已允許螢幕錄製" : "允許擷取閱讀視窗",
                            systemImage: granted ? "checkmark.circle.fill" : "macwindow")
                        Spacer()
                        if !granted {
                            Button("前往授權") {
                                if !CGRequestScreenCaptureAccess(),
                                    let url = URL(
                                        string:
                                            "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
                                    )
                                {
                                    NSWorkspace.shared.open(url)
                                }
                                granted = CGPreflightScreenCaptureAccess()
                            }
                        }
                    }
                    Text("只擷取所選的前景視窗，截圖不存檔。授權後請重新啟動 OTrans。")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Section("全域快捷鍵") {
                    HStack {
                        Toggle("⌃", isOn: $draft.key.control).accessibilityLabel("Control")
                        Toggle("⌥", isOn: $draft.key.option).accessibilityLabel("Option")
                        Toggle("⇧", isOn: $draft.key.shift).accessibilityLabel("Shift")
                        Toggle("⌘", isOn: $draft.key.command).accessibilityLabel("Command")
                        Picker("按鍵", selection: $draft.key.key) {
                            ForEach(Shortcut.codes.keys.sorted(), id: \.self) { Text($0) }
                        }.labelsHidden().frame(width: 72)
                        Spacer()
                        Text(draft.key.label).font(.headline)
                    }.toggleStyle(.checkbox)
                    Text("同頁再按可隱藏，翻頁後按一次即可更新。翻譯中再按可取消。")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Section("換頁偵測") {
                    Picker("換頁後", selection: $draft.pageAction) {
                        Text("隱藏舊譯文").tag(PageTurnAction.dismiss)
                        Text("自動翻譯新頁").tag(PageTurnAction.translate)
                    }.pickerStyle(.segmented)
                    Text("按快捷鍵啟動後，定期比對此視窗的縮圖。手動隱藏或切換視窗會停止偵測。")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Section("日文辨識") {
                    Picker("OCR 引擎", selection: $draft.ocr) {
                        ForEach(OCREngine.allCases.filter(\.available), id: \.self) { item in
                            Text(item.title + (item == .defaultEngine ? "（預設）" : "")).tag(item)
                        }
                    }.pickerStyle(.menu)
                    if !MangaOCR.installed {
                        Text("可依 README 安裝 Manga OCR，安裝後請重新啟動。")
                            .font(.callout).foregroundStyle(.secondary)
                    } else if draft.ocr != .vision {
                        HStack {
                            Text(draft.ocr == .mangaHybrid ? "CTD 低信心或疑似合框時，才用 ogkalu 複核。" :
                                 draft.ocr == .mangaScene ? "實驗版，加入氣泡分割與說話者判斷。" : "Swift ＋ Core ML，首次載入需要幾秒。")
                                .font(.callout).foregroundStyle(.secondary)
                            Spacer()
                            Button(checking ? "檢查中…" : "測試 OCR") {
                                ocrFeedback = ""
                                checking = true
                                Task {
                                    defer { checking = false }
                                    do {
                                        try await MangaOCR.shared.verify(scene: draft.ocr == .mangaScene, hybrid: draft.ocr == .mangaHybrid)
                                        ocrFeedback = "Core ML 偵測器與 Manga OCR 已載入。"
                                    } catch { ocrFeedback = error.localizedDescription }
                                }
                            }
                        }
                        if !ocrFeedback.isEmpty {
                            Text(ocrFeedback).font(.callout).textSelection(.enabled)
                        } else if !MangaOCR.installed {
                            Text(MangaError.missing.localizedDescription).font(.callout).textSelection(.enabled)
                        }
                    }
                }
                .disabled(checking)
                .onChange(of: draft.ocr) {
                    ocrFeedback = ""
                    feedback = ""
                }
                Section("本機翻譯") {
                    Picker("翻譯引擎", selection: $draft.engine) {
                        Text("Ollama").tag(TranslationEngine.ollama)
                        Text("MLX（預設）").tag(TranslationEngine.mlx)
                        if #available(macOS 15, *) {
                            Text("Apple 翻譯").tag(TranslationEngine.apple)
                        }
                    }.pickerStyle(.segmented)
                    if draft.engine == .mlx {
                        LabeledContent("翻譯模型", value: "Hy-MT3 1.8B · 4-bit")
                        Text("直接在這台 Mac 上翻譯，不需啟動 Ollama。首次載入約 1 GB 的模型。")
                            .font(.caption).foregroundStyle(.secondary)
                        Toggle("跨氣泡合句翻譯（實驗）", isOn: $draft.groupSentences)
                        Text("將同一句話一起翻譯，譯文仍各自顯示在原來的氣泡裡。")
                            .font(.caption).foregroundStyle(.secondary)
                        Button(checking ? "測試中…" : "測試本機翻譯") {
                            checking = true
                            feedback = ""
                            Task {
                                defer { checking = false }
                                do {
                                    try await HyMLX.shared.verify()
                                    feedback = "MLX 已通過日文轉繁體中文測試。"
                                } catch { feedback = error.localizedDescription }
                                if app.preferences.engine != .mlx { await HyMLX.shared.unload() }
                            }
                        }
                    } else if draft.engine == .apple {
                        if #available(macOS 15, *) {
                            AppleLanguageSetup(ready: $appleReady)
                        } else {
                            Text("Apple 翻譯需要 macOS 15 以上。")
                        }
                    } else {
                        TextField("伺服器", text: $draft.address)
                        Picker("翻譯模型", selection: $preset) {
                            ForEach(ModelPreset.allCases, id: \.self) { item in
                                Text(item.title + (item == .defaultModel ? "（預設）" : "")).tag(item)
                            }
                        }
                        if preset == .custom {
                            TextField("模型名稱", text: $customTag, prompt: Text("Ollama 的本機模型標籤"))
                        } else {
                            Text(preset.rawValue).font(.caption.monospaced()).foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        HStack {
                            Text("日文 → 繁體中文").foregroundStyle(.secondary)
                            Spacer()
                            Button(checking ? "檢查中…" : "測試連線") {
                                checking = true
                                feedback = ""
                                Task {
                                    defer { checking = false }
                                    do {
                                        try await Ollama(settings: selection.ollamaSettings()).verify()
                                        feedback = "已連線，找到所選的本機模型。"
                                    } catch { feedback = error.localizedDescription }
                                }
                            }.disabled(checking)
                        }
                    }
                }
                .onChange(of: draft.engine) {
                    feedback = ""
                    appleReady = false
                }
                .disabled(checking)
                .onChange(of: selection.model) { feedback = "" }
                .onChange(of: draft.address) { feedback = "" }
                if !feedback.isEmpty {
                    Text(feedback).textSelection(.enabled).font(.callout)
                }
            }.formStyle(.grouped)
            Divider()
            HStack {
                Button("回復預設值") {
                    draft = Preferences()
                    preset = .defaultModel
                    customTag = ""
                    feedback = ""
                }
                Spacer()
                Button("儲存") {
                    do { try app.save(selection) } catch { feedback = error.localizedDescription }
                }.keyboardShortcut(.defaultAction)
                    .disabled(draft.engine == .apple && !appleReady)
            }.padding().disabled(checking)
        }
        .frame(width: 530, height: min(810, (NSScreen.main?.visibleFrame.height ?? 900) - 64))
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            granted = CGPreflightScreenCaptureAccess()
        }
        .onAppear { if app.hasError { feedback = app.status } }
    }
}
