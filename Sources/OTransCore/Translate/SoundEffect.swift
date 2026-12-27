import Foundation

enum SoundEffect {
    // Only for independently verified artwork. A katakana word in
    // dialogue may instead be a name, even on the same page.
    private static let sounds = [
        "メキ": "喀嚓", "ミシ": "嘎吱", "バキ": "啪嚓", "ガタ": "喀噠", "ドン": "砰",
        "バン": "砰", "パチ": "啪", "ガチャン": "哐啷", "ザ": "沙", "ゴ": "轟", "シ": "嘶",
        "パン": "啪", "ダン": "咚", "トン": "咚", "ガン": "鏘",
        "ゴン": "咚", "ドキ": "怦", "ズキ": "抽痛", "ガチャ": "喀嚓", "カチ": "喀",
        "コト": "喀", "ガラン": "哐啷", "チュン": "啾",
        "ハ": "哈", "フ": "呼", "ゼ": "呼", "ヒュ": "咻", "シュ": "咻", "がば": "唰", "ガバ": "唰", "ド": "咚", "ガ": "嘎",
    ]

    static func gloss(_ text: String) -> String? {
        if text.last == "。", let sound = sounds[String(text.dropLast())] { return sound }
        let extended =
            text
            .replacingOccurrences(of: "ゥ", with: "ウ").replacingOccurrences(of: "ォ", with: "オ")
            .replacingOccurrences(of: "ァ", with: "ア").replacingOccurrences(of: "ィ", with: "イ")
            .replacingOccurrences(of: "ェ", with: "エ")
        if let vowel = extended.range(of: #"([アイウエオ])\1+[ンッ]?$"#, options: .regularExpression) {
            let head = String(extended[..<vowel.lowerBound])
            let ending = extended.hasSuffix("ン") ? "ン" : ""
            if let sound = sounds[head + ending] { return sound + "——" }
        }
        if text.count >= 4 && text.count.isMultiple(of: 2) {
            let half = String(text.prefix(text.count / 2))
            if half + half == text, let sound = sounds[half] { return sound + sound }
        }
        if text.count >= 3 && text.count <= 8 {
            for length in 1...min(3, text.count / 2) {
                let word = String(text.prefix(length))
                guard let gloss = sounds[word], text.dropFirst(length).hasPrefix("ー" + word),
                    text.dropFirst(2 * length + 1).allSatisfy({ "ッー".contains($0) })
                else { continue }
                return gloss + "——" + gloss + (text.hasSuffix("ー") ? "——" : "")
            }
        }
        let normalized = text.replacingOccurrences(
            of: #"([アイウエオァィゥェォ])\1{2,}$"#, with: "ー", options: .regularExpression)
        let stem = String(normalized.prefix { !"ーッっ".contains($0) })
        guard let gloss = sounds[stem], normalized.dropFirst(stem.count).allSatisfy({ "ーッっ".contains($0) })
        else { return nil }
        return gloss + (normalized.contains("ー") ? "——" : "")
    }
}
