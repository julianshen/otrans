import Foundation

/// Persist the Ollama tag as before, so existing preferences and custom tags still work.
public enum ModelPreset: String, CaseIterable {
    case translateGemma = "translategemma:4b"
    case hyMT = "hf.co/tencent/Hy-MT3-1.8B-GGUF:Q4_K_M"
    case custom = ""

    public static let defaultModel: ModelPreset = .hyMT

    public init(model: String) {
        let tag = model.trimmingCharacters(in: .whitespacesAndNewlines)
        self = Self.allCases.first { $0.rawValue.caseInsensitiveCompare(tag) == .orderedSame } ?? .custom
    }

    public var title: String {
        switch self {
        case .translateGemma: "TranslateGemma 4B"
        case .hyMT: "Hy-MT3 1.8B"
        case .custom: "自訂模型"
        }
    }
}
