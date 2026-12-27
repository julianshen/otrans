import OTransCore
import SwiftUI
import Translation

/// On macOS 15 sessions must stay inside the SwiftUI task that created them.
/// The menu bar label lives even when the settings and menu are closed.
@MainActor
final class AppleSessionBroker: ObservableObject {
    struct Job: Identifiable {
        let id: UUID
        let groups: [Dialogue]
        let names: ReadingNames
        let result: CheckedContinuation<[Dialogue], Error>
    }
    @Published private(set) var job: Job?

    @available(macOS 15, *)
    func translate(_ groups: [Dialogue], names: ReadingNames) async throws -> [Dialogue] {
        #if compiler(>=6.2)
            if #available(macOS 26, *) {
                let session = try await AppleTranslation.installedSession()
                return try await AppleTranslation.translate(groups, names: names, session: session)
            }
        #endif
        _ = try await AppleTranslation.installedConfiguration()
        let id = UUID()
        let timeout = Task {
            try await Task.sleep(for: .seconds(60))
            finish(id, .failure(Message("Apple 翻譯逾時，請檢查語言包後重試。")))
        }
        defer { timeout.cancel() }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                if let old = job { finish(old.id, .failure(CancellationError())) }
                job = Job(id: id, groups: groups, names: names, result: continuation)
            }
        } onCancel: {
            Task { @MainActor in self.finish(id, .failure(CancellationError())) }
        }
    }

    func finish(_ id: UUID, _ result: Result<[Dialogue], Error>) {
        guard let current = job, current.id == id else { return }
        job = nil
        current.result.resume(with: result)
    }
}

struct AppleSessionHost: View {
    @ObservedObject var broker: AppleSessionBroker
    var body: some View {
        if #available(macOS 15, *), let job = broker.job {
            Color.clear
                .translationTask(source: AppleTranslation.source, target: AppleTranslation.target) { session in
                    do {
                        let result = try await AppleTranslation.translate(
                            job.groups, names: job.names, session: session)
                        broker.finish(job.id, .success(result))
                    } catch { broker.finish(job.id, .failure(error)) }
                }
                .id(job.id)
        }
    }
}

@available(macOS 15, *)
struct AppleLanguageSetup: View {
    @Binding var ready: Bool
    @State private var configuration: TranslationSession.Configuration?
    @State private var installed: TranslationSession.Configuration?
    @State private var message = "正在檢查離線語言…"
    @State private var needsDownload = false

    var body: some View {
        HStack {
            Text("日文 → 繁體中文（台灣）")
            Spacer()
            Button(needsDownload ? "準備語言" : "測試翻譯") {
                configuration =
                    installed ?? .init(source: AppleTranslation.source, target: AppleTranslation.target)
            }
            .disabled(configuration != nil || (!needsDownload && !ready))
        }
        .task {
            do {
                installed = try await AppleTranslation.installedConfiguration()
                ready = true
                message = "離線語言已安裝，可直接使用，不需啟動 Ollama。"
            } catch {
                guard !Task.isCancelled else { return }
                ready = false
                needsDownload = (error as? AppleTranslation.SetupError) == .missing
                message = needsDownload ? "首次使用需連網下載語言包，完成後即可離線翻譯。" : error.localizedDescription
            }
        }
        .translationTask(configuration) { session in
            defer { configuration = nil }
            do {
                if needsDownload {
                    message = "正在準備離線語言…"
                    try await session.prepareTranslation()
                    installed = try await AppleTranslation.installedConfiguration()
                }
                try Task.checkCancellation()
                let result = try await session.translate("明日、駅で会いましょう。")
                message = "測試成功　" + result.targetText
                needsDownload = false
                ready = true
            } catch {
                guard !Task.isCancelled else { return }
                message = error.localizedDescription
            }
        }
        Text(message).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
    }
}
