import Foundation
import NaturalLanguage

/// A temporary language unit. The original rows always own their geometry.
public enum SentenceTranslation {
    static func joins(_ a: Dialogue, _ b: Dialogue) -> Bool {
        guard SentenceContext.nearby(a, b), a.clause == nil, b.clause == nil,
              a.characterID == nil || b.characterID == nil || a.characterID == b.characterID,
              !a.text.hasSuffix("…"), !a.text.hasSuffix("ー"),
              b.text.range(of: #"^[…ー―]*(?:でも|いや|はい|うん|いいえ|えっ|あっ|だが|しかし|それで[？！])"#,
                           options: .regularExpression) == nil else { return false }
        let p = a.box, q = b.box
        let dx = max(0, max(p.minX, q.minX) - min(p.maxX, q.maxX))
        let dy = max(0, max(p.minY, q.minY) - min(p.maxY, q.maxY))
        let sameVoice = b.speakerCue == .sharedBalloon || b.speakerCue == .sameVoice ||
            b.speakerCue == .continuation || (a.characterID != nil && a.characterID == b.characterID)
        // In a wide panel the subject and predicate can sit on opposite sides.
        // Require aligned vertical columns and a short, unfinished subject.
        if a.vertical, p.midX > q.midX, dx <= 0.16, dy == 0,
           abs(p.minY - q.minY) < 0.024, a.text.count <= 10,
           a.text.range(of: #"[一-龯ァ-ヺー](?:が|を|には)$"#, options: .regularExpression) != nil,
           b.text.count >= 5, SentenceContext.continues(a,b) { return true }
        guard dx <= (sameVoice ? 0.095 : 0.047), dy <= (sameVoice ? 0.075 : 0.036),
              a.vertical ? (p.midX > q.midX && q.midY >= p.midY - max(p.height,q.height) * 0.7 ||
                            q.minY >= p.maxY && dx == 0) : q.midY > p.midY || q.minX >= p.maxX
        else { return false }
        // Require an unfinished grammatical construction even for touching lobes.
        if SentenceContext.continues(a,b) { return true }
        let first = a.text
        guard first.range(of: #"(?:[ぁ-ん一-龯ァ-ヺ](?:は|を|へ|には|とは|からの|までの|よりも)|して|って|っても|っては|くて|なくて|ても|けど|のに|ので|ならば|という|について|として|だから|二度と|、)$"#,
                          options: .regularExpression) != nil else { return false }
        return sameVoice || (dx <= 0.025 && dy <= 0.018)
    }

    static func split(_ text: String, sources: [Dialogue], anchors: [String] = []) -> [String]? {
        guard sources.count > 1, text.count <= 240,
              text.range(of: #"[ぁ-ヺ\[\]【】\r\n]"#, options: .regularExpression) == nil else { return nil }
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.setLanguage(.traditionalChinese)
        tokenizer.string = text
        let tokens = tokenizer.tokens(for: text.startIndex..<text.endIndex).filter { r in
            text[r].contains { $0.isLetter || $0.isNumber }
        }
        guard tokens.count >= sources.count else { return nil }
        let weights = sources.map { Double(max(1, $0.text.filter { $0.isLetter || $0.isNumber }.count)) }
        let sum = weights.reduce(0,+)
        let count = Double(text.count)
        var result = [String]()
        var start = text.startIndex
        var previous = 0
        for i in 1..<sources.count {
            let fraction = weights.prefix(i).reduce(0,+) / sum
            var best: (Double, Int)?
            for t in (previous + 1)...(tokens.count - (sources.count - i)) {
                let k = tokens[t].lowerBound
                let left = text[text.index(before:k)]
                let right = text[k]
                guard !"「『（【〈《“‘".contains(left),
                      !(left.isNumber && right.isNumber),
                      !("第".contains(left) && right.isNumber),
                      !("不沒無未別".contains(left) && right.isLetter) else { continue }
                let distance = abs(Double(text.distance(from: text.startIndex, to: k)) / count - fraction)
                guard distance < 0.30 else { continue }
                var cost = distance - ("，。！？、…：；".contains(left) ? 0.18 : 0)
                // Prefer intact matching words over a length-only split. The
                // standalone translation is a hint, never copied into the result.
                if anchors.count == sources.count {
                    let before = anchors[i-1].filter { $0.isLetter || $0.isNumber }
                    let after = anchors[i].filter { $0.isLetter || $0.isNumber }
                    if before.count >= 2, text[..<k].hasSuffix(before) { cost -= 0.23 }
                    if after.count >= 2, text[k...].hasPrefix(after) { cost -= 0.23 }
                }
                if sources[i-1].text.hasSuffix("は"), left == "是" { cost -= 0.12 }
                if "的把將被".contains(left) { cost += 0.15 }
                if best == nil || cost < best!.0 { best = (cost,t) }
            }
            guard let (_, t) = best else { return nil }
            let k = tokens[t].lowerBound
            result.append(String(text[start..<k]))
            start = k
            previous = t
        }
        result.append(String(text[start...]))
        guard result.joined() == text, result.allSatisfy({ $0.contains { $0.isLetter || $0.isNumber } })
        else { return nil }
        return result
    }

    public static func translate(
        _ rows: [Dialogue], using run: ([Dialogue]) async throws -> [Dialogue]
    ) async throws -> [Dialogue] {
        var units = [Range<Int>]()
        var start = 0
        while start < rows.count {
            var end = start + 1
            while end < rows.count, end - start < 3, joins(rows[end-1], rows[end]),
                  rows[start...end].reduce(0, { $0 + $1.text.count }) <= 80,
                  Set(rows[start...end].compactMap(\.characterID)).count <= 1,
                  Set(rows[start...end].compactMap(\.panelID)).count <= 1 { end += 1 }
            units.append(start..<end)
            start = end
        }
        let joined = units.filter { $0.count > 1 }
        guard !joined.isEmpty else { return try await run(rows) }

        // Changing page numbering can shift translations in unrelated balloons.
        // Preserve the original batch and only replace confirmed spans. When
        // the whole page is one sentence, no baseline is needed for isolation.
        let whole = units.count == 1
        var result = whole ? rows : try await run(rows)
        guard result.count == rows.count else { throw TranslationError.badResponse }
        try Task.checkCancellation()
        let input = joined.map { span in
            rows[span.lowerBound].translated(rows[span].map(\.text).joined())
        }
        let output: [Dialogue]
        do {
            output = try await run(input)
        } catch TranslationError.badResponse {
            try Task.checkCancellation()
            return whole ? try await run(rows) : result
        }
        try Task.checkCancellation()
        guard output.count == joined.count else { throw TranslationError.badResponse }
        for (span, line) in zip(joined, output) {
            let anchors = whole ? [] : result[span].map(\.text)
            guard let parts = split(line.text, sources: Array(rows[span]), anchors: anchors) else {
                if whole { return try await run(rows) }
                continue
            }
            for (index, part) in zip(span, parts) {
                result[index] = rows[index].translated(part)
                result[index].translationGroup = span.lowerBound
                result[index].usedSpeakerContext = line.usedSpeakerContext
            }
        }
        return result
    }
}
