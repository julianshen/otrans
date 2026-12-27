import Foundation

public enum TranslationEngine: String, Codable {
    case ollama, mlx, apple
    public static let defaultEngine: Self = .mlx
}

/// All engines share one mapping from OCR rectangles through language corrections
/// and back. The backend only translates ordered strings and never owns geometry.
enum PageTranslation {
    static func translate(
        _ original: [Dialogue], names: ReadingNames,
        batch: ([String]) async throws -> [String]
    ) async throws -> [Dialogue] {
        try await translateContextual(original, names: names) { lines, _, _ in try await batch(lines) }
    }

    static func translateContextual(
        _ original: [Dialogue], names: ReadingNames,
        guided: ((String, String) async throws -> String)? = nil,
        batch: ([String], Set<Int>, Set<Int>) async throws -> [String]
    ) async throws -> [Dialogue] {
        guard !original.isEmpty else { return [] }
        let groups = original.map { $0.isSoundEffect ? $0 : $0.translated(names.normalized($0.text)) }
        func isolated(_ i: Int) -> Bool {
            if groups[i].speakerCue.breaksContext { return true }
            if i > 0, let p = groups[i - 1].panelID, let q = groups[i].panelID { return p != q }
            return false
        }
        let plans = groups.indices.map { i in
            SpokenJapanese.Plan(
                groups[i].text, previous: i > 0 && !isolated(i) ? groups[i - 1].text : nil,
                afterEffect: i > 0 && groups[i - 1].isSoundEffect)
        }
        // Keep fixed phrases in the batch as context, with one slot per dialogue.
        let inputs = groups.indices.map { i in
            var line = plans[i].input.isEmpty ? groups[i].text : plans[i].input
            if i > 0, line.hasSuffix("…！"),
                let predicate = SentenceContext.completion(groups[i - 1], groups[i])
            {
                line = String(line.dropLast(2)) + predicate + "…！"
            }
            if let suffix = groups[i].clause, let r = line.range(of: suffix, options: .backwards),
                r.lowerBound != line.startIndex, line[r.upperBound...].allSatisfy(\.isPunctuation)
            {
                line.insert("。", at: r.lowerBound)
            }
            return names.forModel(CharacterNames.forModel(line))
        }

        try Task.checkCancellation()
        let sounds = groups.map { $0.isSoundEffect ? SoundEffect.gloss($0.text) : nil }
        let pending = groups.indices.filter { sounds[$0] == nil }
        let links = SentenceContext.links(groups, pending: pending)
        let breaks = Set(
            pending.indices.dropFirst().filter { i in
                isolated(pending[i]) || pending[i] != pending[i - 1] + 1
            })
        let lines = pending.map { inputs[$0] }
        var strings = pending.isEmpty ? [] : try await batch(lines, links, breaks)
        try Task.checkCancellation()
        guard strings.count == pending.count else { throw TranslationError.badResponse }
        func render(_ i: Int, _ string: String) throws -> String {
            try names.call(groups[i].text) ?? names.restore(plans[i].render(Self.traditional(string)))
        }
        var guidedSlots = Set<Int>()
        var reviews = [Int: HyRevision]()
        var protectedNames = Set<String>()
        if let guided {
            let known = CharacterNames.preferred.union(names.aliases.values)
            protectedNames.formUnion(names.aliases.values)
            for line in lines {
                for match in line.matches(of: #/【([^【】]+)】/#) {
                    protectedNames.insert(String(match.1))
                }
            }
            for slot in pending.indices {
                let i = pending[slot]
                guard !groups[i].isSoundEffect, !plans[i].input.isEmpty else { continue }
                let required = Set(lines[slot].matches(of: #/【([一-龯]{1,6})】/#).map { String($0.1) }).intersection(known)
                let review = HyRevision(source: groups[i].text, baseline: try render(i, strings[slot]), required: required)
                if review.needsReview { reviews[slot] = review }
            }
            if !reviews.isEmpty,
                let plan = HyContext.plan(groups, pending: pending, links: links, targets: Set(reviews.keys),
                                          hints: reviews.compactMapValues(\.hint)),
                let contextual = try await HyContext.translate(
                    lines: plan.slots.map { lines[$0] },
                    background: plan.background, ask: guided)
            {
                for (slot, replacement) in zip(plan.slots, contextual) {
                    guard let review = reviews[slot],
                        review.accepts(try render(pending[slot], replacement), protectedNames: protectedNames)
                    else { continue }
                    strings[slot] = replacement
                    guidedSlots.insert(slot)
                }
            }
        }
        // Correct only the slots with an inferred role. A whole-page retry
        // can silently reword unrelated parts of the conversation.
        var contextual = inputs
        SpeechExchange.prepare(groups, inputs: &contextual)
        let changed = pending.indices.filter {
            inputs[pending[$0]] != contextual[pending[$0]]
                && (guided == nil || (reviews[$0] != nil && !guidedSlots.contains($0)))
        }
        var last = -1
        for start in changed where start > last {
            // Include the trailing source. Extend through a confirmed
            // response only when it supplies a second corrected slot.
            let end = changed.last { $0 > start && $0 <= start + 3 } ?? min(start + 1, pending.count - 1)
            let range = start...end
            let local = range.map { contextual[pending[$0]] }
            let stops = Set(breaks.filter(range.contains).map { $0 - start })
            try Task.checkCancellation()
            let retried: [String]
            do {
                retried = try await batch(local, [], stops)
                guard retried.count == local.count else { throw TranslationError.badResponse }
            } catch is TranslationError where guided != nil {
                try Task.checkCancellation()
                last = end
                continue
            }
            for i in changed where range.contains(i) {
                let replacement = retried[i - start]
                if replacement.range(of: "[ぁ-ヺ]", options: .regularExpression) == nil {
                    if let review = reviews[i] {
                        guard review.accepts(try render(pending[i], replacement), protectedNames: protectedNames)
                        else { continue }
                        guidedSlots.insert(i)
                    }
                    strings[i] = replacement
                }
            }
            last = end
        }
        try Task.checkCancellation()
        var output = zip(groups, sounds).map { group, sound in group.translated(sound ?? group.text) }
        var pageNames = names
        for (i, string) in zip(pending, strings) {
            let source = groups[i].text
            let text = pageNames.consistent(try render(i, string), for: source)
            pageNames.observeTranslation(source, text)
            output[i] = groups[i].translated(text)
            output[i].usedSpeakerContext = guidedSlots.contains(i)
        }
        return output
    }

    static func traditional(_ text: String) throws -> String {
        guard let result = text.applyingTransform(StringTransform("Hans-Hant"), reverse: false) else {
            throw TranslationError.badResponse
        }
        // ICU maps the interjection 喂 to the feeding verb 餵 even in direct address.
        return result.replacingOccurrences(
            of: "^餵餵(?=[！？，。…]|$)", with: "喂喂", options: .regularExpression
        )
        .replacingOccurrences(of: "徬彿", with: "彷彿")
    }

}
