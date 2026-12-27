import Foundation

/// Local reading preferences, not inferred identities. Keep each mapping
/// source-gated so similar Chinese words elsewhere stay untouched.
enum CharacterNames {
    private struct Name {
        let forms: String
        let japanese: String
        let chinese: String
        let aliases: String
        var pattern: String { "(?<![ァ-ヺー・])(?:" + forms + ")(?![ァ-ヺ・]|ー[ァ-ヺ])" }
    }

    private static let names = [
        Name(forms: "ミロク|弥勒|彌勒", japanese: "弥勒", chinese: "彌勒", aliases: "弥勒|ミロク|米[羅洛]克|彌[羅洛]克|米勒克"),
        Name(forms: "リサ", japanese: "リサ", chinese: "莉莎", aliases: "リサ|麗莎|莉薩|麗薩"),
        Name(forms: "ヒカル", japanese: "ヒカル", chinese: "光", aliases: "ヒカル|[希席比西]卡[魯爾]|(?<=[，、])日光(?=[…。！？]|$)"),
    ]

    static let preferred = Set(names.map(\.chinese))

    static func prepare(_ source: String) -> String {
        let text = source.replacingOccurrences(
            of: "(?<=[よねぞ])りサ(?=[！？…]|$)", with: "リサ", options: .regularExpression)
        // Split strokes in ミ may introduce a spurious long vowel. Only
        // accept this near match in the final address of an imperative.
        let addressed = text.replacingOccurrences(
            of: #"(みろよ?|来い|行け|聞け|待て|けるな)([、… ]*)ミーロク(?=[…。！？]*$)"#,
            with: "$1$2ミロク", options: .regularExpression)
        var separated = addressed.replacingOccurrences(
            of: "^([…]*ヒカル)(?=でもさ|コーヒーって)", with: "$1、", options: .regularExpression)
        // Restore the topic boundary between adjacent names before a case particle.
        for a in names {
            for b in names where b.japanese != a.japanese {
                separated = separated.replacingOccurrences(
                    of: "(?<![ァ-ヺー])(" + a.forms + ")(" + b.forms + ")(?=[にをがとは])", with: "$1は、$2",
                    options: .regularExpression)
            }
        }
        return names.reduce(separated) { s, name in
            s.replacingOccurrences(of: name.pattern, with: name.japanese, options: .regularExpression)
        }
    }

    /// Supply the preferred written name, rather than asking each page to
    /// transliterate the same katakana independently.
    static func forModel(_ input: String) -> String {
        names.reduce(input) { s, name in
            // 君 attached to a known name is a suffix, not the pronoun
            // "you". Avoid assigning a gender to the neutral さん.
            s.replacingOccurrences(
                of: name.pattern + "(?:君(?!主|臣|子|臨)|さん)?", with: "【" + name.chinese + "】",
                options: .regularExpression)
        }
    }

    static func restore(_ translation: String, for source: String) -> String {
        var result = translation
        let text = prepare(source)
        for name in names where text.range(of: name.pattern, options: .regularExpression) != nil {
            result = result.replacingOccurrences(
                of: name.aliases, with: name.chinese, options: .regularExpression)
            for pair in [("【", "】"), ("[", "]")] {
                result = result.replacingOccurrences(of: pair.0 + name.chinese + pair.1, with: name.chinese)
            }
            if text.hasPrefix("おい" + name.japanese), result.hasPrefix("餵" + name.chinese) {
                result = "喂，" + result.dropFirst()
            }
            if !result.contains(name.chinese),
                text.range(
                    of: #"(?:みろよ?|来い|行け|待て|聞け|帰ろう|だよ|ったよ|けるな)[、！… ]*"# + name.pattern + #"[ー！…。？]*$"#,
                    options: .regularExpression) != nil
            {
                result = name.chinese + "，" + result
            }
        }
        return result
    }
}
