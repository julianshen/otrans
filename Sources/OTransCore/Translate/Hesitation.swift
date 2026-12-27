import Foundation

enum Hesitation {
    // Require a pause and the same onset before a complete word. Unmarked
    // reduplication is common in Japanese and is normally meaningful.
    static func consume(_ s: inout String) -> Int {
        if let prefix = s.range(
            of: #"^([ぁ-んァ-ヺ])[、，…っッ]+(?:\1[、，…っッ]+){0,2}(?=[一-龯])"#, options: .regularExpression),
            let kana = String(s.prefix(1)).applyingTransform(.hiraganaToKatakana, reverse: false),
            ReadingNames.phonetics(String(s[prefix.upperBound...])).first?.kana.hasPrefix(kana) == true
        {
            let count = s[prefix].filter { $0 == s.first }.count
            s.removeSubrange(prefix)
            return count
        }
        guard
            let range = s.range(
                of: #"^([ぁ-んァ-ヺ])(?:[、，…っッ]+\1){1,3}(?=[ぁ-んァ-ヺ一-龯])"#, options: .regularExpression),
            let onset = s.first, !"あいうえおはふへアハフヘ".contains(onset)
        else { return 0 }
        let count = s[range].filter { $0 == onset }.count - 1
        s.removeSubrange(range.lowerBound..<s.index(before: range.upperBound))
        return count
    }

    static func fragment(_ s: String) -> String? {
        guard
            s.range(
                of: #"^(?:[あえアエ]…)?([か-ぢて-んカ-ヂテ-ン])(?:[、っッつ…]*\1){2,6}[っッ]?…[！？]*$"#,
                options: .regularExpression) != nil,
            s.contains(where: { "っッつ、".contains($0) })
        else { return nil }
        let hasLead = s.dropFirst().first == "…" && s.first.map { "あえアエ".contains($0) } == true
        let rest = s.dropFirst(hasLead ? 2 : 0)
        guard let onset = rest.first, !"はふへハフヘ".contains(onset),
            let sound = String(onset).applyingTransform(.toLatin, reverse: false)
        else { return nil }
        let lead = hasLead ? ("あア".contains(s.prefix(1)) ? "啊…" : "咦…") : ""
        let suffix = rest.reversed().prefix { "！？".contains($0) }.reversed()
        return lead + Array(repeating: sound, count: rest.filter { $0 == onset }.count).joined(separator: "、")
            + "…" + String(suffix)
    }
}
