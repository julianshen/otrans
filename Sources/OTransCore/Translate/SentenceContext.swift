import Foundation

/// Work on translation input only. No speaker or subject survives a page turn.
enum SentenceContext {
    private static func nearby(_ first: Dialogue, _ second: Dialogue) -> Bool {
        if let p = first.panelID, let q = second.panelID, p != q { return false }
        guard !second.speakerCue.breaksContext, first.vertical == second.vertical,
            !first.isSoundEffect, !second.isSoundEffect,
            !first.box.isEmpty, !second.box.isEmpty,
            first.text.count >= 2, second.text.count >= 2,
            first.text.count + second.text.count <= 80,
            !first.text.contains(where: { "「」『』！？。".contains($0) }),
            !second.text.contains(where: { "「」『』".contains($0) })
        else { return false }

        let a = first.box, b = second.box
        let xGap = max(0, max(a.minX, b.minX) - min(a.maxX, b.maxX))
        let yGap = max(0, max(a.minY, b.minY) - min(a.maxY, b.maxY))
        let overlap = a.intersection(b)
        guard xGap < 0.22, yGap < 0.15, xGap + yGap < 0.24,
            !(a.maxX < 0.49 && b.minX > 0.51 || b.maxX < 0.49 && a.minX > 0.51),
            overlap.isNull || overlap.width * overlap.height < min(a.width * a.height, b.width * b.height) * 0.2
        else { return false }
        return true
    }

    // A longer restatement ending at the same noun + case particle can
    // omit the preceding predicate. Require an emphatic, unfinished echo.
    static func completion(_ first: Dialogue, _ second: Dialogue) -> String? {
        guard nearby(first, second), second.text.hasSuffix("…！"),
            !first.text.contains("…！"), !first.text.contains("、"),
            !second.text.contains("？") else { return nil }
        let fragment = second.text.dropLast(2)
        guard fragment.count >= 8, let particle = fragment.last, "にをが".contains(particle) else { return nil }
        for length in (5...min(16, fragment.count - 3)).reversed() {
            let anchor = String(fragment.suffix(length))
            guard let range = first.text.range(of: anchor, options: .backwards),
                !first.text[..<range.lowerBound].contains(anchor),
                anchor.range(of: #"[一-龯ァ-ヺー]{2,}[にをが]$"#, options: .regularExpression) != nil
            else { continue }
            let predicate = first.text[range.upperBound...]
            guard (2...12).contains(predicate.count),
                predicate.range(of: #"^[一-龯ぁ-ん]+[うくすつぬぶむるいだた]$"#, options: .regularExpression) != nil,
                !fragment.contains(predicate),
                !fragment.dropLast(length).contains(where: { "僕私俺君彼".contains($0) })
            else { return nil }
            return String(predicate)
        }
        return nil
    }

    static func continues(_ first: Dialogue, _ second: Dialogue) -> Bool {
        guard nearby(first, second) else { return false }
        let next = second.text
        // Do not join a complete request and a trailing condition. Even
        // with separate IDs the model can move the object across the break.
        guard next.range(of: #"^[…ー―]*((?:僕|私|俺|君|あなた|お前|あんた|彼女?|[一-龯ァ-ヺー]{2,8})(?:は|が|も)|でも|いや|はい|うん|いいえ|えっ|あっ)"#,
                         options: .regularExpression) == nil else { return false }
        return first.text.range(
            of: #"(?:[一-龯ァ-ヺー](?:は|が|を|に|へ|の|で)|なら|ので|けれども?|ながら|ために|という|たら|っていう|、)$"#,
            options: .regularExpression) != nil
    }

    static func links(_ groups: [Dialogue], pending: [Int]) -> Set<Int> {
        var links = Set<Int>()
        for i in pending.indices.dropFirst() {
            let a = pending[i - 1], b = pending[i]
            if b == a + 1, !links.contains(i - 1), continues(groups[a], groups[b]) {
                links.insert(i)
            }
        }
        return links
    }
}
