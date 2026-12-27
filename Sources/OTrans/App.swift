import OTransCore
import OTransMLX
import SwiftUI

@main
struct OTransApp: App {
    @NSApplicationDelegateAdaptor(Controller.self) var app

    var body: some Scene {
        MenuBarExtra {
            ReaderMenu(app: app)
        } label: {
            ReaderMenuLabel(app: app)
                .background(AppleSessionHost(broker: app.apple))
        }
    }
}

private struct ReaderMenu: View {
    @ObservedObject var app: Controller

    var body: some View {
        Text(app.status)
        Text(app.preferences.ocr.title)
        let active = ModelPreset(model: app.preferences.model)
        switch app.preferences.engine {
        case .apple: Text("Apple 翻譯")
        case .mlx: Text("MLX · Hy-MT3 1.8B 4-bit")
        case .ollama: Text("Ollama · " + (active == .custom ? app.preferences.model : active.title))
        }
        Divider()
        Button(app.busy ? "取消翻譯" : app.waiting ? "停止自動翻譯" : "翻譯／隱藏  \(app.preferences.key.label)") {
            app.toggle()
        }
        if app.showing {
            Button("隱藏譯文") { app.clear() }
        }
        Button("清除快取與人名") { app.purge() }
        Divider()
        Button("設定…") { app.openSettings() }.keyboardShortcut(",")
        Button("結束 OTrans") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}

private struct ReaderMenuLabel: View {
    @ObservedObject var app: Controller

    var body: some View {
        if app.busy {
            Text("翻譯中…")
        } else {
            Label(
                "OTrans",
                systemImage: app.hasError
                    ? "exclamationmark.bubble" : app.showing ? "captions.bubble.fill" : "captions.bubble")
        }
    }
}

struct Preferences: Codable {
    var key = Shortcut()
    var address = "http://localhost:11434"
    var model = ModelPreset.defaultModel.rawValue

    // Keeping the stored value optional also decodes settings from older builds.
    private var ocrEngine: OCREngine?
    var ocr: OCREngine {
        get { ocrEngine ?? .defaultEngine }
        set { ocrEngine = newValue }
    }

    private var translationEngine: TranslationEngine?
    var engine: TranslationEngine {
        get { translationEngine ?? .defaultEngine }
        set { translationEngine = newValue }
    }

    private var sentenceGrouping: Bool?
    var groupSentences: Bool {
        get { sentenceGrouping ?? true }
        set { sentenceGrouping = newValue }
    }

    private var turnAction: PageTurnAction?
    var pageAction: PageTurnAction {
        get { turnAction ?? .dismiss }
        set { turnAction = newValue }
    }

    func ollamaSettings() throws -> LocalModel { try LocalModel(address: address, model: model) }
    static func load() -> Self {
        guard let data = UserDefaults.standard.data(forKey: "preferences"),
            let saved = try? JSONDecoder().decode(Self.self, from: data)
        else { return Self() }
        var current = saved
        current.ocr = saved.ocr.resolved
        return current
    }
}

@MainActor
final class Controller: NSObject, NSApplicationDelegate, ObservableObject {
    @Published private(set) var preferences = Preferences.load()
    @Published private(set) var status = "準備就緒"
    @Published private(set) var hasError = false
    @Published private(set) var showing = false
    @Published private(set) var busy = false

    @Published private(set) var waiting = false
    private var detector: PageChangeDetector?
    private var contextWindow: WindowTarget?
    private var names = ReadingNames()
    private lazy var hotKey = GlobalKey()
    private lazy var overlay = Overlay()
    private var settingsWindow: NSWindow?
    private var cache = PageCache()
    private var work: Task<Void, Never>?
    private var tracking: Task<Void, Never>?
    private var changes: Task<Void, Never>?
    private var inputWatch: Task<Void, Never>?
    private var activity = TurnActivity()
    let apple = AppleSessionBroker()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // Check the installed bundle without taking over the reader shortcut.
        if CommandLine.arguments.dropFirst().first == "--verify-mlx" {
            Task {
                do {
                    try await HyMLX.shared.verify()
                    print("MLX Hy-MT3 1.8B 4-bit OK")
                    if MangaOCR.installed {
                        let hybrid = OCREngine.mangaHybrid.available
                        try await MangaOCR.shared.verify(scene: MangaOCR.sceneInstalled, hybrid: hybrid)
                        if hybrid { print("CTD + ogkalu OK") }
                    }
                    print("OCR default: " + OCREngine.defaultEngine.title)
                    exit(EXIT_SUCCESS)
                } catch {
                    print(error.localizedDescription)
                    exit(EXIT_FAILURE)
                }
            }
            return
        }
        hotKey.action = { [weak self] in self?.toggle() }
        if !hotKey.bind(preferences.key) {
            hasError = true
            status = "無法註冊快捷鍵，請更換組合。"
        }
        if !CGPreflightScreenCaptureAccess() || hasError { openSettings() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func openSettings() {
        if let window = settingsWindow, window.isVisible {
            window.makeKeyAndOrderFront(nil)
        } else {
            let window = NSWindow(
                contentViewController: NSHostingController(
                    rootView: SettingsView(app: self, draft: preferences)))
            window.title = "OTrans 設定"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
            window.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func save(_ new: Preferences) throws {
        if !new.ocr.available { throw MangaError.missing }
        switch new.engine {
        case .ollama: _ = try new.ollamaSettings()
        case .mlx: try HyMLX.checkInstallation()
        case .apple:
            guard #available(macOS 15, *) else { throw Message("Apple 翻譯需要 macOS 15 以上。") }
        }
        let data = try JSONEncoder().encode(new)
        guard hotKey.bind(new.key) else {
            throw Message("快捷鍵無法註冊。請選擇另一組，並包含 ⌘、⌥ 或 ⌃。")
        }
        if new.ocr == .vision { Task { await MangaOCR.shared.stop() } }
        preferences = new
        UserDefaults.standard.set(data, forKey: "preferences")
        purge()
        if new.engine != .mlx { Task { await HyMLX.shared.unload() } }
        settingsWindow?.close()
    }

    func purge() {
        clear()
        cache = PageCache()
        contextWindow = nil
        names = ReadingNames()
    }

    func clear() {
        work?.cancel()
        work = nil
        busy = false
        inputWatch?.cancel()
        inputWatch = nil
        changes?.cancel()
        changes = nil
        tracking?.cancel()
        tracking = nil
        detector = nil
        waiting = false
        overlay.hide()
        showing = false
        hasError = false
        status = "準備就緒"
    }

    func toggle() {
        if busy || waiting {
            clear()
            return
        }
        let displayed = showing ? detector : nil
        clear()
        guard CGPreflightScreenCaptureAccess() else {
            status = CaptureError.permission.localizedDescription
            hasError = true
            openSettings()
            return
        }
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
            pid != ProcessInfo.processInfo.processIdentifier,
            let target = WindowTarget.first(for: pid)
        else {
            status = CaptureError.missingWindow.localizedDescription
            hasError = true
            return
        }
        let sameWindow = contextWindow?.sameWindow(as: target) == true
        if !sameWindow {
            names = ReadingNames()
            cache = PageCache()
        }
        let sameSize = contextWindow?.frame.size == target.frame.size
        contextWindow = target
        begin(target, displayed: sameWindow && sameSize ? displayed : nil)
    }

    private func begin(_ target: WindowTarget, displayed: PageChangeDetector? = nil, automatic: Bool = false) {
        busy = true
        waiting = false
        hasError = false
        status = "擷取視窗中…"
        work = Task {
            defer {
                if !Task.isCancelled {
                    busy = false
                    work = nil
                }
            }
            do {
                let page = try await Reader.capture(target)
                try Task.checkCancellation()
                guard target.current() != nil else { throw CaptureError.changed }
                let sample = try PageSample(page.image)
                if automatic {
                    guard accept(sample, target: target) else { return }
                }
                try page.checkVisibility()
                // Reader controls can fade while the translation is visible.
                // Only use this tolerant comparison to hide, never to reuse text.
                if displayed?.matchesCurrentPage(sample) == true {
                    status = "已隱藏譯文"
                    return
                }
                if !automatic {
                    detector = PageChangeDetector(sample)
                    track(target)
                }
                let groups: [Dialogue]
                let cached = cache.lookup(page.hash)
                if let cached {
                    guard try await stillCurrent(target) else { return }
                    groups = cached
                } else {
                    status = "\(preferences.ocr.title) 辨識日文中…"
                    let text = try await preferences.ocr.recognize(
                        page.image, scale: CGFloat(page.image.width) / target.frame.width,
                        knownNames: names.titled)
                    try Task.checkCancellation()
                    guard !text.isEmpty else {
                        if preferences.pageAction == .translate {
                            waiting = true
                            status = "本頁找不到日文，等候換頁中…"
                            return
                        }
                        throw Message("找不到日文。請放大書頁，或確認畫面是否受到保護。")
                    }
                    guard target.current() != nil else { throw CaptureError.changed }
                    status = "翻譯中，共 \(text.count) 個對話框…"
                    var learned = names
                    learned.observe(text.map(\.text))
                    switch preferences.engine {
                    case .ollama:
                        let client = try Ollama(settings: preferences.ollamaSettings())
                        groups = try await client.translate(text, names: learned)
                    case .mlx:
                        groups = try await HyMLX.shared.translate(
                            text, names: learned, groupSentences: preferences.groupSentences)
                    case .apple:
                        guard #available(macOS 15, *) else { throw Message("Apple 翻譯需要 macOS 15 以上。") }
                        groups = try await apple.translate(text, names: learned)
                    }
                    try Task.checkCancellation()
                    for (original, translated) in zip(text, groups) {
                        learned.observeTranslation(original.text, translated.text)
                    }
                    let invalidate = names.aliases != learned.aliases || names.titled != learned.titled
                    guard try await stillCurrent(target) else { return }
                    if invalidate {
                        cache = PageCache()
                    }
                    names = learned
                    cache.save(groups, for: page.hash)
                }
                guard let current = target.current() else { throw CaptureError.changed }
                overlay.display(groups, at: current.frame)
                showing = true
                status = "已顯示 \(groups.count) 個譯文框" + (cached == nil ? "" : "（快取）")
            } catch {
                guard !Task.isCancelled else { return }
                clear()
                hasError = true
                status = error.localizedDescription
                if !automatic && !(error is CaptureError && target.current() == nil) {
                    let alert = NSAlert()
                    alert.messageText = "無法翻譯這一頁"
                    alert.informativeText = status
                    alert.addButton(withTitle: "好")
                    alert.addButton(withTitle: "設定…")
                    NSApp.activate(ignoringOtherApps: true)
                    if alert.runModal() == .alertSecondButtonReturn { openSettings() }
                }
            }
        }
    }

    private func stillCurrent(_ target: WindowTarget) async throws -> Bool {
        while true {
            try Task.checkCancellation()
            guard target.current() != nil else { throw CaptureError.changed }
            if !activity.isQuiet() {
                try await Task.sleep(for: .milliseconds(40))
                continue
            }
            let sample = try await Reader.preview(target)
            try Task.checkCancellation()
            guard target.current() != nil else { throw CaptureError.changed }
            guard activity.isQuiet() else { continue }
            return accept(sample, target: target)
        }
    }

    // Cancel before a subsequent task can publish a translation for an old page.
    @discardableResult private func accept(
        _ sample: PageSample, target: WindowTarget, confirmation: Bool = true
    ) -> Bool {
        guard let event = detector?.observe(sample, confirmation: confirmation) else { return false }
        switch event {
        case .unchanged: return true
        case .hide:
            if preferences.pageAction == .dismiss {
                clear()
                status = "已換頁，舊譯文已隱藏"
            } else {
                work?.cancel()
                work = nil
                busy = false
                waiting = true
                overlay.hide()
                showing = false
                status = "等候畫面穩定…"
            }
        case .waiting: break
        case .ready: begin(target, automatic: true)
        }
        return false
    }

    private func track(_ target: WindowTarget) {
        activity = TurnActivity()
        inputWatch = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(22)) } catch { return }
                guard let self else { return }
                guard self.showing else { continue }
                if !self.activity.isQuiet() && self.overlay.isVisible { self.overlay.suspend() }
            }
        }
        changes = Task(priority: .userInitiated) { [weak self] in
            // Single-window snapshots remain active if streaming is unavailable.
            try? await target.monitorChanges { [weak self] sample in
                guard let self, !Task.isCancelled else { return }
                self.accept(sample, target: target, confirmation: false)
            }
        }
        tracking = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
                guard let self else { return }
                guard let current = target.current() else {
                    self.clear()
                    return
                }
                if self.showing { self.overlay.move(to: current.frame) }
                tick += 1
                guard tick % 2 == 0 else { continue }
                do {
                    let mayResume = self.showing && !self.overlay.isVisible && self.activity.isQuiet()
                    let sample = try await Reader.preview(target)
                    guard !Task.isCancelled else { return }
                    guard target.current() != nil else {
                        self.clear()
                        return
                    }
                    let same = self.accept(sample, target: target)
                    if same, mayResume, self.showing, self.activity.isQuiet(), let latest = target.current() {
                        self.overlay.resume(at: latest.frame)
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    self.clear()
                    self.hasError = true
                    self.status = error.localizedDescription
                    return
                }
            }
        }
    }
}

// Nonisolated async boundaries keep hashing and Vision off AppKit's main actor.
private enum Reader {
    static func preview(_ target: WindowTarget) async throws -> PageSample {
        try PageSample(await target.capture(maxDimension: PageSample.previewDimension))
    }

    static func capture(_ target: WindowTarget) async throws -> Page {
        try Page(await target.capture())
    }

}

struct Message: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}
