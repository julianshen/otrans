import Foundation

public struct LocalModel: Equatable {
    public let baseURL: URL
    public let model: String

    public init(address: String, model: String) throws {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: address), parts.scheme == "http",
            let host = parts.host?.lowercased(), ["localhost", "127.0.0.1", "[::1]"].contains(host),
            parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
            parts.path.isEmpty || parts.path == "/", (1...65535).contains(parts.port ?? 80)
        else {
            throw TranslationError.invalidAddress
        }
        if host == "localhost" { parts.host = "127.0.0.1" }
        guard let url = parts.url else { throw TranslationError.invalidAddress }
        let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.range(of: #"^[a-zA-Z0-9][a-zA-Z0-9_./:-]*$"#, options: .regularExpression) != nil,
            !name.lowercased().contains("cloud")
        else { throw TranslationError.invalidModel }
        self.baseURL = url
        self.model = name
    }
}

enum TranslationError: LocalizedError {
    case invalidAddress, invalidModel
    case unavailable(String)
    case badResponse
    case server(Int)
    var errorDescription: String? {
        switch self {
        case .invalidAddress: return "只允許本機 HTTP 位址，例如 http://localhost:11434。"
        case .invalidModel: return "請指定已安裝的本機模型，不支援雲端模型。"
        case .unavailable(let model):
            return "無法連線或找不到模型。請確認設定並在終端機執行：\nollama serve\nollama pull \(model)"
        case .badResponse: return "本機模型未傳回完整譯文，請重試。"
        case .server(let code): return "Ollama 回應 HTTP \(code)。請檢查本機模型與可用記憶體。"
        }
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

public struct Ollama {
    let settings: LocalModel
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForRequest = 180
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()

    public init(settings: LocalModel) { self.settings = settings }

    private func post(_ route: String, _ body: [String: Any]) async throws -> [String: Any] {
        var request = URLRequest(url: settings.baseURL.appendingPathComponent("api/\(route)"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await Self.session.data(for: request)
        } catch {
            try Task.checkCancellation()
            throw TranslationError.unavailable(settings.model)
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode else {
            throw TranslationError.badResponse
        }
        if status == 404 { throw TranslationError.unavailable(settings.model) }
        guard status == 200 else { throw TranslationError.server(status) }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw TranslationError.badResponse
        }
        return json
    }

    public func verify() async throws {
        let info = try await post("show", ["model": settings.model])
        guard info["remote_host"] == nil, info["remote_model"] == nil,
            let metadata = info["model_info"] as? [String: Any], !metadata.isEmpty
        else {
            throw TranslationError.invalidModel
        }
    }

    static func prompt(_ text: String) -> String {
        """
        You are a professional Japanese (ja) to Traditional Chinese (zh-TW) translator. Your goal is to accurately convey the meaning and nuances of the original Japanese text while adhering to Traditional Chinese grammar, vocabulary, and cultural sensitivities. Produce only the Traditional Chinese translation, without any additional explanations or commentary. Please translate the following Japanese text into Traditional Chinese:

        \(text)
        """
    }

    // Tencent's single-user template, including its full-width delimiters.
    // The GGUF's Ollama chat template can discard the user content. Render
    // the template once here and disable server-side templating for this tag.
    static func hyPrompt(_ text: String) -> String {
        """
        <｜hy_begin▁of▁sentence｜><｜hy_User｜>将以下文本翻译为繁体中文，注意只需要输出翻译后的结果，不要额外解释：

        \(text)<｜hy_Assistant｜>
        """
    }

    static func hyPrompt(_ text: String, background: String) -> String {
        """
        <｜hy_begin▁of▁sentence｜><｜hy_User｜>〖背景信息〗
        \(background)
        请结合背景信息将以下文本翻译为繁体中文。
        〖待翻译文本〗
        \(text)<｜hy_Assistant｜>
        """
    }

    private static func hyInput(_ text: String, background: String?) -> (prompt: String, limit: Int?) {
        guard let background else { return (hyPrompt(text), nil) }
        return (hyPrompt(text, background: background), min(1024, max(128, text.count * 3)))
    }

    // Native inference receives the very same serialized input as /api/generate.
    // It never constructs a client, verifies a server or sends a request.
    public static func translateHy(
        _ original: [Dialogue], names: ReadingNames,
        generate: @escaping (String, Int?) async throws -> String
    ) async throws -> [Dialogue] {
        func run(_ text: String, background: String? = nil) async throws -> String {
            try Task.checkCancellation()
            let input = hyInput(text, background: background)
            let response = try await generate(input.prompt, input.limit)
            try Task.checkCancellation()
            guard !response.isEmpty else { throw TranslationError.badResponse }
            return response
        }
        return try await PageTranslation.translateContextual(
            original, names: names, guided: { try await run($0, background: $1) }
        ) { inputs, links, breaks in
            try await translatePage(inputs, links: links, breaks: breaks) { try await run($0) }
        }
    }

    func request(for text: String, background: String? = nil) -> (route: String, body: [String: Any]) {
        var body: [String: Any] = [
            "model": settings.model, "stream": false, "options": ["temperature": 0],
        ]
        if ModelPreset(model: settings.model) == .hyMT {
            let input = Self.hyInput(text, background: background)
            body["prompt"] = input.prompt
            if let limit = input.limit {
                body["options"] = ["temperature": 0, "num_predict": limit]
            }
            body["raw"] = true
            return ("generate", body)
        }
        body["messages"] = [["role": "user", "content": Self.prompt(text)]]
        return ("chat", body)
    }

    private func ask(_ text: String, background: String? = nil) async throws -> String {
        let request = request(for: text, background: background)
        let response = try await post(request.route, request.body)
        let message = response["message"] as? [String: Any]
        let value = request.route == "generate" ? response["response"] : message?["content"]
        guard response["done_reason"] as? String != "length", let content = value as? String
        else { throw TranslationError.badResponse }
        let result = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty else { throw TranslationError.badResponse }
        return result
    }

    public func translate(_ original: [Dialogue], names: ReadingNames = ReadingNames()) async throws
        -> [Dialogue]
    {
        try await verify()
        let guided: ((String, String) async throws -> String)? =
            ModelPreset(model: settings.model) == .hyMT ? { text, info in
                try await ask(text, background: info)
            } : nil
        return try await PageTranslation.translateContextual(original, names: names, guided: guided) { inputs, links, breaks in
            try await Self.translatePage(inputs, links: links, breaks: breaks) { try await ask($0) }
        }
    }

    static func translatePage(
        _ lines: [String], links: Set<Int> = [], breaks: Set<Int> = [],
        using ask: (String) async throws -> String
    )
        async throws
        -> [String]
    {
        if lines.count > 1 {
            // Keep the IDs even within one sentence. Never split a translated
            // sentence by length or guess the assignment of a missing ID.
            let page = lines.indices.map { i in
                let separator = i == 0 ? "" : links.contains(i) && !breaks.contains(i) ? " " : "\n"
                return separator + "[\(i+1)] " + lines[i]
            }.joined()
            do {
                let reply = try await ask(page)
                var normalized = reply
                for i in links where lines.indices.contains(i) && i > 0 {
                    normalized = normalized.replacingOccurrences(
                        of: " [\(i+1)] ", with: "\n[\(i+1)] ")
                }
                if var parts = parse(normalized, count: lines.count) {
                    // Retain the context-aware translations and retry only untranslated Japanese.
                    for i in parts.indices
                    where parts[i].range(of: "[ぁ-ヺ]", options: .regularExpression) != nil {
                        try Task.checkCancellation()
                        let before = i > 0 && !breaks.contains(i)
                        let after = i + 1 < lines.count && !breaks.contains(i + 1)
                        if lines.count >= 3, lines[i].count >= 5, before || after {
                            let start = !before || (after && links.contains(i + 1)) ? i : i - 1
                            let pair = lines[start...(start + 1)].map {
                                $0.trimmingCharacters(in: CharacterSet(charactersIn: "…―—"))
                            }
                            let local = try await ask("[1] " + pair[0] + "\n[2] " + pair[1])
                            if let part = parse(local, count: 2)?[i - start],
                                part.range(of: "[ぁ-ヺ]", options: .regularExpression) == nil {
                                parts[i] = part
                                continue
                            }
                        }
                        let retry = try await ask(lines[i])
                        if retry.range(of: "[ぁ-ヺ]", options: .regularExpression) == nil {
                            parts[i] = retry
                        }
                    }
                    return parts
                }
            } catch TranslationError.badResponse {
                // An empty/truncated batch may still succeed one bubble at a time.
            } catch TranslationError.server(let code) where [400, 413, 422].contains(code) {}
        }
        if !links.isEmpty {
            return try await translatePage(lines, breaks: breaks, using: ask)
        }
        // A malformed large batch should not cost every line its context.
        if lines.count >= 4 {
            let center = lines.count / 2
            let mid = breaks.sorted().filter { $0 > 0 && $0 < lines.count }
                .min { abs($0 - center) < abs($1 - center) } ?? center
            let head = try await translatePage(
                Array(lines[..<mid]), breaks: breaks.filter { $0 < mid }, using: ask)
            try Task.checkCancellation()
            let rest = Set(breaks.filter { $0 > mid }.map { $0 - mid })
            return try await head + translatePage(Array(lines[mid...]), breaks: rest, using: ask)
        }
        var results: [String] = []
        for line in lines {
            try Task.checkCancellation()
            results.append(try await ask(line))
        }
        return results
    }

    static func parse(_ reply: String, count: Int) -> [String]? {
        let lines = reply.split(whereSeparator: \.isNewline)
        guard lines.count == count else { return nil }
        var results: [String] = []
        for (index, line) in lines.enumerated() {
            let tag = "[\(index+1)]"
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix(tag) else { return nil }
            let text = trimmed.dropFirst(tag.count).trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty, text.range(of: #"\[\d+\]"#, options: .regularExpression) == nil else {
                return nil
            }
            results.append(text)
        }
        return results
    }
}
