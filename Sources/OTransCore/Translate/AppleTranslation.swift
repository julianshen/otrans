import Foundation
import Translation

@available(macOS 15, *)
public enum AppleTranslation {
    public static let source = Locale.Language(identifier: "ja")
    public static let target = Locale.Language(identifier: "zh-TW")

    public enum SetupError: LocalizedError {
        case missing, unsupported
        public var errorDescription: String? {
            switch self {
            case .missing: return "請在 OTrans 設定選擇 Apple 翻譯，按「準備語言」下載日文與繁體中文。"
            case .unsupported: return "這台 Mac 目前不支援 Apple 日文轉繁體中文翻譯。請改選 Ollama。"
            }
        }
    }

    // The framework's default can differ between a CLI and a menu bar app.
    // Keep the probe, settings preview and reader on the same installed model.
    public static func installedConfiguration() async throws -> TranslationSession.Configuration {
        #if compiler(>=6.3)
            if #available(macOS 26.4, *) {
                var supported = false
                for strategy in [TranslationSession.Strategy.highFidelity, .lowLatency] {
                    let availability = LanguageAvailability(preferredStrategy: strategy)
                    let status = await availability.status(from: source, to: target)
                    try Task.checkCancellation()
                    if status == .installed {
                        return .init(source: source, target: target, preferredStrategy: strategy)
                    }
                    if status == .supported { supported = true }
                }
                throw supported ? SetupError.missing : SetupError.unsupported
            }
        #endif
        let status = await LanguageAvailability().status(from: source, to: target)
        try Task.checkCancellation()
        switch status {
        case .installed: return .init(source: source, target: target)
        case .supported: throw SetupError.missing
        default: throw SetupError.unsupported
        }
    }

    #if compiler(>=6.2)
        @available(macOS 26, *)
        public static func installedSession() async throws -> TranslationSession {
            let configuration = try await installedConfiguration()
            #if compiler(>=6.3)
                if #available(macOS 26.4, *) {
                    return TranslationSession(
                        installedSource: source, target: target,
                        preferredStrategy: configuration.preferredStrategy)
                }
            #endif
            return TranslationSession(installedSource: source, target: target)
        }
    #endif

    public static func translate(
        _ groups: [Dialogue], names: ReadingNames = ReadingNames(),
        session: TranslationSession
    ) async throws -> [Dialogue] {
        try await PageTranslation.translate(groups, names: names) { lines in
            let requests = lines.enumerated().map {
                TranslationSession.Request(sourceText: $0.element, clientIdentifier: String($0.offset))
            }
            do {
                let responses = try await session.translations(from: requests)
                if let output = ordered(responses, count: requests.count) { return output }
            } catch Translation.TranslationError.nothingToTranslate {
                // A punctuation-only bubble should not discard the rest of the page.
            }
            var result = [String]()
            for line in lines {
                try Task.checkCancellation()
                do {
                    let text = try await session.translate(line).targetText.trimmingCharacters(
                        in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { throw TranslationError.badResponse }
                    result.append(text)
                } catch Translation.TranslationError.nothingToTranslate {
                    result.append(line)
                }
            }
            return result
        }
    }

    static func ordered(_ responses: [TranslationSession.Response], count: Int) -> [String]? {
        guard responses.count == count else { return nil }
        var result = [String](repeating: "", count: count)
        for item in responses {
            guard let key = item.clientIdentifier, let index = Int(key), result.indices.contains(index),
                result[index].isEmpty
            else { return nil }
            let text = item.targetText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            result[index] = text
        }
        return result
    }
}
