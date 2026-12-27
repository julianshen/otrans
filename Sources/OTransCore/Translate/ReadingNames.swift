import CoreFoundation
import Foundation

/// In-memory, scoped to one reading window. Only learn from address forms,
/// not from every kanji word in the OCR result.
public struct ReadingNames: Equatable {
    private var readings: [String: Set<String>] = [:]
    private var calls: Set<String> = []
    public private(set) var titled: Set<String> = []
    private var preferred: [String: String] = [:]
    public init() {}

    private static let title = try! NSRegularExpression(
        pattern: #"(?<![ァ-ヺー・])([ァ-ヺー]{3,10})(様|先生|博士|教授|少尉|中尉|大尉|少佐|中佐|大佐|少将|中将|大将|さん|ちゃん|くん|君(?!主|臣|子|臨))"#)

    private static func titles(_ source: String) -> [(name: String, title: String)] {
        title.matches(in: source, range: NSRange(source.startIndex..., in: source)).compactMap { hit in
            guard let name = Range(hit.range(at: 1), in: source), let role = Range(hit.range(at: 2), in: source)
            else { return nil }
            return (String(source[name]), String(source[role]))
        }
    }

    // Only align a single, explicitly titled name on BOTH sides. Never
    // harvest the subject of a translated sentence or pair names by order.
    private func alignment(_ source: String, _ output: String) -> (String, Range<String.Index>)? {
        let matches = Self.titles(source)
        guard matches.count == 1, let m = matches.first, titled.contains(m.name) else { return nil }
        let suffix: String
        switch m.title {
        case "様": suffix = "大人"
        case "先生": suffix = "老師|先生"
        case "さん": suffix = "先生|小姐|女士"
        case "ちゃん", "くん", "君": suffix = "同學|君"
        case "少佐": suffix = "少校"
        case "中佐": suffix = "中校"
        case "大佐": suffix = "上校"
        case "大尉": suffix = "上尉"
        case "少将": suffix = "少將"
        case "中将": suffix = "中將"
        case "大将": suffix = "上將|大將"
        default: suffix = m.title
        }
        guard output.matches(of: #/大人|老師|先生|博士|教授|小姐|女士|同學|君|[少中上][尉校將]|大將/#).count == 1,
            let pattern = try? NSRegularExpression(pattern:
                #"(?:^|[，。！？、：「【…])(?:面對|眼前的|就算|即使|即便|連)?([一-龯]{2,6})(?="# + suffix + ")"),
            let hit = pattern.firstMatch(in: output, range: NSRange(output.startIndex..., in: output)),
            let r = Range(hit.range(at: 1), in: output),
            output[r].range(of: "[的了是和與我你他她這那們請找讓給叫問把向說要來去有在也都對跟被]", options: .regularExpression) == nil
        else { return nil }
        return (m.name, r)
    }

    public mutating func observeTranslation(_ source: String, _ output: String) {
        guard let (key, r) = alignment(source, output), preferred[key] == nil else { return }
        preferred[key] = String(output[r])
    }

    func consistent(_ output: String, for source: String) -> String {
        guard let (key, r) = alignment(source, output), let name = preferred[key] else { return output }
        return output.replacingCharacters(in: r, with: name)
    }

    func forModel(_ input: String) -> String {
        guard !preferred.isEmpty else { return input }
        var result = input
        for m in input.matches(of: #/[ァ-ヺー・]+/#).reversed() {
            guard let name = preferred[String(m.output)] else { continue }
            result.replaceSubrange(m.range, with: "【" + name + "】")
        }
        return result
    }

    func restore(_ output: String) -> String {
        preferred.values.reduce(output) { $0.replacingOccurrences(of: "【" + $1 + "】", with: $1) }
    }

    private static let address = try! NSRegularExpression(
        pattern: #"^(?:[あお]…|おい、?|ねえ、?|…)?([一-龯]{2,5}|[ァ-ヺー]{2,12})(?:(?:さん|ちゃん|くん|君|様|先生)|[ぁぃぅぇぉっー]*[！？…]+$)"#)
    private static let excluded: Set<String> = [
        "先生", "先輩", "後輩", "部長", "社長", "本当", "大丈夫", "大変", "何者", "無理", "兄貴", "馬鹿", "今日", "明日", "昨日", "名前", "一緒",
        "父親", "母親", "兄弟", "姉妹", "警察", "時間", "電話", "友達", "家族",
    ]

    public mutating func observe(_ strings: [String]) {
        for s in strings {
            for match in Self.titles(s) where titled.count < 64 {
                titled.insert(match.name)
            }
            guard let m = Self.address.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
                let r = Range(m.range(at: 1), in: s)
            else { continue }
            let name = String(s[r])
            if name.first?.isKatakana == true {
                if calls.count < 96, name.count >= 2 { calls.insert(name) }
                continue
            }
            guard !Self.excluded.contains(name), readings.count < 128 else { continue }
            let tokens = Self.phonetics(name)
            guard !tokens.isEmpty, tokens.map(\.word).joined() == name else { continue }
            let key = tokens.map(\.kana).joined()
            readings[key, default: []].insert(name)
            if tokens.count == 2, let last = tokens.last, last.word.count >= 2 {
                readings[last.kana, default: []].insert(last.word)
            }
        }
    }

    static func phonetics(_ name: String) -> [(word: String, kana: String)] {
        guard
            let t = CFStringTokenizerCreate(
                nil, name as CFString, CFRange(location: 0, length: name.utf16.count),
                kCFStringTokenizerUnitWord, Locale(identifier: "ja_JP") as CFLocale)
        else { return [] }
        var result = [(String, String)]()
        while !CFStringTokenizerAdvanceToNextToken(t).isEmpty {
            let span = CFStringTokenizerGetCurrentTokenRange(t)
            guard
                let latin = CFStringTokenizerCopyCurrentTokenAttribute(
                    t, kCFStringTokenizerAttributeLatinTranscription) as? String,
                let kana = latin.applyingTransform(.latinToKatakana, reverse: false),
                kana.allSatisfy(\.isKatakana), !kana.isEmpty
            else { return [] }
            result.append(
                (
                    (name as NSString).substring(with: NSRange(location: span.location, length: span.length)),
                    kana
                ))
        }
        return result
    }

    // A contracted vowel is ambiguous by itself. Require an observed long
    // form, including a matching family name, before resolving a short call.
    private func resolve(_ kana: String) -> String? {
        guard kana.count >= 2 else { return nil }
        if let exact = readings[kana] { return exact.count == 1 ? exact.first : nil }
        var candidates = Set<String>()
        for (key, words) in readings where words.count == 1 && key.count >= 3 {
            let short = key.replacingOccurrences(
                of: "(?<=[エケセテネヘメレゲゼデベペ])イ", with: "", options: .regularExpression)
            guard short == kana, let word = words.first else { continue }
            let confirmed = readings.contains { full, values in
                guard full.count >= 5, values.count == 1, full.hasSuffix(key),
                    let fullName = values.first, fullName.count >= 4, fullName.hasSuffix(word)
                else { return false }
                return calls.contains(String(full.dropLast(key.count)) + short)
            }
            if confirmed { candidates.insert(word) }
        }
        return candidates.count == 1 ? candidates.first : nil
    }

    public var aliases: [String: String] {
        var result = preferred
        // The same speaker may later use just the given name.
        for kana in calls {
            guard let name = resolve(kana) else { continue }
            result[kana] = name
            for k in 2..<kana.count {
                let suffix = String(kana.suffix(k))
                if let part = resolve(suffix), name.hasSuffix(part) { result[suffix] = part }
            }
        }
        return result
    }

    public func normalized(_ s: String) -> String {
        guard let m = Self.address.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
            let r = Range(m.range(at: 1), in: s), let name = resolve(String(s[r]))
        else { return s }
        return s.replacingCharacters(in: r, with: name)
    }

    /// For a whole call keep its written name instead of generating another
    /// phonetic spelling. Longer clauses are left to the translation model.
    func call(_ s: String) -> String? {
        let stripped = s.trimmingCharacters(in: CharacterSet(charactersIn: "…！？っぁぃぅぇぉー"))
        guard stripped.count >= 2, aliases.values.contains(stripped),
            let r = s.range(of: stripped)
        else { return nil }
        let chinese = stripped.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? stripped
        return String(s[..<r.lowerBound]) + chinese + s[r.upperBound...].filter { "…！？".contains($0) }
    }
}

extension Character {
    fileprivate var isKatakana: Bool { ("ァ"..."ヺ").contains(self) || self == "ー" }
}
