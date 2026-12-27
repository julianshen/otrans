import Foundation
import MLX
import MLXLLM
import MLXLMCommon
import OTransCore
import Tokenizers

enum HyError: LocalizedError {
    case missing, incompatible
    var errorDescription: String? {
        switch self {
        case .missing: return "缺少 MLX 模型或 Metal 資源。請執行 Install-MLX.command 安裝 Hy-MT3，或改選其他翻譯引擎。"
        case .incompatible: return "MLX 模型或詞表與 Hy-MT3 1.8B 4-bit 不相容。"
        }
    }
}

private struct LocalTokenizer: MLXLMCommon.Tokenizer {
    let base: any Tokenizers.Tokenizer
    var bosToken: String? { base.bosToken }
    var eosToken: String? { base.eosToken }
    var unknownToken: String? { base.unknownToken }
    func encode(text: String, addSpecialTokens: Bool) -> [Int] {
        base.encode(text: text, addSpecialTokens: addSpecialTokens)
    }
    func decode(tokenIds: [Int], skipSpecialTokens: Bool) -> String {
        base.decode(tokens: tokenIds, skipSpecialTokens: skipSpecialTokens)
    }
    func convertTokenToId(_ token: String) -> Int? { base.convertTokenToId(token) }
    func convertIdToToken(_ id: Int) -> String? { base.convertIdToToken(id) }

    // Hy-MT3 uses a preformatted single-user prompt, including BOS.
    func applyChatTemplate(messages: [[String: any Sendable]], tools: [[String: any Sendable]]?,
                           additionalContext: [String: any Sendable]?) throws -> [Int] {
        throw MLXLMCommon.TokenizerError.missingChatTemplate
    }
}

private struct LocalLoader: TokenizerLoader {
    func load(from directory: URL) async throws -> any MLXLMCommon.Tokenizer {
        let t = LocalTokenizer(base: try await AutoTokenizer.from(modelFolder: directory))
        guard t.encode(text: "<｜hy_begin▁of▁sentence｜><｜hy_User｜>日本語<｜hy_Assistant｜>",
                       addSpecialTokens: false).starts(with: [120000, 120006]),
              t.convertTokenToId("<｜hy_Assistant｜>") == 120007, t.eosTokenId == 120020
        else { throw HyError.incompatible }
        return t
    }
}

public actor HyMLX {
    public static let shared = HyMLX()
    private static let folder = "Hy-MT3-1.8B-4bit"
    private static var directory: URL { LocalModels.directory(folder) }

    static func validate(_ root: URL) throws {
        let files = ["config.json", "tokenizer.json", "tokenizer_config.json", "model.safetensors"]
        for file in files {
            let url = root.appendingPathComponent(file)
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  size > 0, file != "model.safetensors" || size == 1_007_776_147
            else { throw HyError.missing }
        }
        let data = try Data(contentsOf: root.appendingPathComponent("config.json"))
        guard let config = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              config["model_type"] as? String == "hunyuan_v1_dense",
              config["num_hidden_layers"] as? Int == 32,
              config["eos_token_id"] as? Int == 120020,
              let q = config["quantization"] as? [String: Any],
              q["bits"] as? Int == 4, q["group_size"] as? Int == 64 else { throw HyError.incompatible }
    }

    public static func checkInstallation() throws {
        try validate(directory)
        if Bundle.main.bundleURL.pathExtension == "app" {
            let lib = "Contents/Resources/mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib"
            guard FileManager.default.isReadableFile(atPath: Bundle.main.bundleURL.appendingPathComponent(lib).path)
            else { throw HyError.missing }
        }
    }

    private var loadTask: Task<ModelContainer, Error>?
    private var version = 0

    private func loaded() async throws -> ModelContainer {
        try Task.checkCancellation()
        if let loadTask { return try await loadTask.value }
        try Self.checkInstallation()
        let ticket = version
        let load = Task {
            Memory.cacheLimit = 128 * 1024 * 1024
            let result = try await LLMModelFactory.shared.loadContainer(from: Self.directory, using: LocalLoader())
            try Task.checkCancellation()
            return result
        }
        loadTask = load
        do { return try await load.value }
        catch {
            if version == ticket { loadTask = nil }
            throw error
        }
    }

    public func unload() {
        guard loadTask != nil else { return }
        version &+= 1
        loadTask?.cancel()
        loadTask = nil
        Memory.clearCache()
    }

    public func verify() async throws {
        let result = try await translate([Dialogue(text: "ありがとう", box: .zero)])
        guard result.first?.text.contains("謝") == true else { throw HyError.incompatible }
    }

    public func translate(_ original: [Dialogue], names: ReadingNames = ReadingNames(),
                          groupSentences: Bool = true) async throws -> [Dialogue] {
        if groupSentences {
            return try await SentenceTranslation.translate(original) { rows in
                try await self.translatePage(rows, names: names)
            }
        }
        return try await translatePage(original, names: names)
    }

    private func translatePage(_ original: [Dialogue], names: ReadingNames) async throws -> [Dialogue] {
        let model = try await loaded()
        try Task.checkCancellation()
        return try await Ollama.translateHy(original, names: names) { prompt, limit in
            try await model.perform { context in
                try Task.checkCancellation()
                let ids = context.tokenizer.encode(text: prompt, addSpecialTokens: false)
                guard ids.starts(with: [120000, 120006]), ids.last == 120007 else { throw HyError.incompatible }
                let maxTokens = min(limit ?? 4096, 4096 - ids.count)
                // Empty responses trigger the shared smaller-batch fallback.
                guard maxTokens > 0 else { return "" }
                let parameters = GenerateParameters(maxTokens: maxTokens, temperature: 0)
                var iterator = try TokenIterator(input: LMInput(tokens: MLXArray(ids)),
                                                 model: context.model, parameters: parameters)
                var output = [Int]()
                while let token = iterator.next() {
                    try Task.checkCancellation()
                    if token == 120020 || token == 120001 {
                        let result = context.tokenizer.decode(tokenIds: output, skipSpecialTokens: true)
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        return result
                    }
                    output.append(token)
                }
                return ""
            }
        }
    }
}
