import CoreML
import Foundation

struct MangaReading {
    let text: String
    let confidence: [Float]
    var options: [GlyphOption] = []
    var hasPunctuationHypothesis = false

    private static func glyph(_ c: Character) -> Bool {
        guard c.unicodeScalars.count == 1, let code = c.unicodeScalars.first?.value else { return false }
        return (0x3041...0x3093).contains(code) || (0x30a1...0x30fa).contains(code)
            || (0x4e00...0x9faf).contains(code)
    }

    var weak: Int? {
        let letters = Array(text)
        guard letters.count >= 4, letters.count == confidence.count else { return nil }
        for i in letters.indices where confidence[i] < 0.75 && Self.glyph(letters[i]) {
            if i == 0 {
                if confidence[i] < 0.25 { return i }
            } else if i + 1 < letters.count && letters[i] != letters[i - 1] && letters[i] != letters[i + 1] {
                return i
            }
        }
        return nil
    }

    func corrected(_ trials: [Self]) -> String {
        guard let index = weak, trials.count == 2 else { return text }
        var src = Array(text)
        var replacement: Character?
        for trial in trials {
            let letters = Array(trial.text)
            guard letters.count == trial.confidence.count, index < letters.count,
                trial.confidence[index] >= 0.7,
                Self.glyph(letters[index]), replacement == nil || replacement == letters[index]
            else { return text }
            if index == 0 {
                guard letters.count >= 4, letters[1...3] == src[1...3] else { return text }
            } else {
                guard letters.count == src.count, letters[index - 1] == src[index - 1],
                    letters[index + 1] == src[index + 1]
                else { return text }
            }
            replacement = letters[index]
        }
        if let replacement { src[index] = replacement }
        return String(src)
    }
}

struct MangaDecoder {
    let encoder: MLModel
    let step: MLModel
    let vocab: [String]

    struct Beam {
        var ids = [2]
        var probabilities = [Float]()
        var alternatives: [(index: Int, id: Int, probability: Float)] = []
        var score: Float = 0
        var rank: Float { score / Float(max(1, ids.count - 1) * max(1, ids.count - 1)) }

        // The reference checkpoint prohibits a third token that would
        // reproduce an already generated trigram.
        var banned: [Int] {
            guard ids.count >= 3 else { return [] }
            let n = ids.count
            return (0..<(n - 2)).compactMap { i in
                ids[i] == ids[n - 2] && ids[i + 1] == ids[n - 1] ? ids[i + 2] : nil
            }
        }
    }

    private struct Choice {
        let parent, id: Int
        let score, probability: Float
    }

    private func candidates(_ logits: MLMultiArray, _ beams: [Beam]) throws -> [Choice] {
        let values = logits.dataPointer.assumingMemoryBound(to: Float.self)
        defer { withExtendedLifetime(logits) {} }
        var best = [Choice]()
        for (i, beam) in beams.enumerated() {
            let row = values.advanced(by: i * 6144)
            var high = -Float.infinity
            for j in 0..<6144 { high = max(high, row[j]) }
            var sum: Float = 0
            for j in 0..<6144 { sum += expf(row[j] - high) }
            guard sum.isFinite && sum > 0 else { throw MangaError.badResponse }
            let blocked = beam.banned
            let base = beam.score - high - logf(sum)
            let removed = blocked.reduce(Float.zero) { $0 + expf(row[$1] - high) }
            for j in 0..<6144 {
                let score = base + row[j]
                if best.count == 8 && score <= best[7].score { continue }
                if blocked.contains(j) { continue }
                let c = Choice(
                    parent: i, id: j, score: score, probability: expf(row[j] - high) / max(1e-20, sum - removed)
                )
                best.insert(c, at: best.firstIndex(where: { $0.score < score }) ?? best.count)
                if best.count > 8 { best.removeLast() }
            }
        }
        return best
    }

    // Reorder the two K/V pairs by the chosen parent of each continuation.
    // Only the valid prefix is copied. Later positions remain masked.
    private func advance(
        _ source: MLMultiArray, _ dest: MLMultiArray, _ fresh: MLMultiArray, _ parents: [Int], _ index: Int
    ) {
        let src = source.dataPointer.assumingMemoryBound(to: Float.self)
        let dst = dest.dataPointer.assumingMemoryBound(to: Float.self)
        let update = fresh.dataPointer.assumingMemoryBound(to: Float.self)
        defer { withExtendedLifetime((source, dest, fresh)) {} }
        for k in 0..<4 {
            for (i, parent) in parents.enumerated() {
                let old = k * 4 + parent
                let target = dst.advanced(by: (k * 4 + i) * 127 * 768)
                target.update(from: src.advanced(by: old * 127 * 768), count: index * 768)
                target.advanced(by: index * 768).update(from: update.advanced(by: old * 768), count: 768)
            }
        }
    }

    func read(_ page: MangaImage, box: MangaRect, margin: Int) throws -> MangaReading {
        try Task.checkCancellation()
        let pixels = try page.tensor(
            box.clipped(to: page.width, page.height, margin: margin), w: 224, h: 224, detector: false)
        let image = try encoder.prediction(from: MLDictionaryFeatureProvider(dictionary: ["pixels": pixels]))
        let memory = try image.tensor("memory", [4, 197, 768])
        let tokens = try MLMultiArray(shape: [4, 1], dataType: .int32)
        let position = try MLMultiArray(shape: [1, 1], dataType: .int32)
        let mask = try MLMultiArray(shape: [1, 1, 1, 128], dataType: .float32)
        mask.dataPointer.assumingMemoryBound(to: Float.self).initialize(repeating: -10000, count: 128)
        let caches = try (0..<2).map { _ -> MLMultiArray in
            let cache = try MLMultiArray(shape: [4, 4, 127, 768], dataType: .float32)
            memset(cache.dataPointer, 0, cache.count * 4)
            return cache
        }
        let providers = try caches.map { history in
            try MLDictionaryFeatureProvider(dictionary: [
                "tokens": tokens, "position": position, "mask": mask, "history": history, "memory": memory,
            ])
        }
        var beams = [Beam()]
        var finished = [Beam]()
        for i in 0..<127 {
            try Task.checkCancellation()
            let t = tokens.dataPointer.assumingMemoryBound(to: Int32.self)
            for j in 0..<4 { t[j] = Int32(beams[j % beams.count].ids[i]) }
            position[0] = NSNumber(value: i)
            mask[i] = 0
            let output = try autoreleasepool { try step.prediction(from: providers[i % 2]) }
            let choices = try candidates(output.tensor("logits", [4, 6144]), beams)
            var next = [Beam]()
            var parents = [Int]()
            for (rank, choice) in choices.enumerated() {
                var item = beams[choice.parent]
                item.score = choice.score
                item.ids.append(choice.id)
                item.probabilities.append(choice.probability)
                if choice.id == 3 {
                    if rank < 4 { finished.append(item) }
                } else {
                    if choice.probability < 0.9 {
                        for alt in choices
                        where alt.parent == choice.parent && alt.id != choice.id
                            && alt.id >= 5 && alt.probability >= 0.012
                        {
                            item.alternatives.append((i + 1, alt.id, alt.probability))
                        }
                    }
                    next.append(item)
                    parents.append(choice.parent)
                    if next.count == 4 { break }
                }
            }
            if finished.count >= 4 { break }
            guard next.count == 4 else { throw MangaError.badResponse }
            advance(caches[i % 2], caches[1 - i % 2], try output.tensor("fresh", [4, 4, 768]), parents, i)
            beams = next
        }
        if finished.count < 4 { finished += beams }
        guard let best = finished.max(by: { $0.rank < $1.rank }) else { throw MangaError.badResponse }
        var text = ""
        var confidence = [Float]()
        for (id, p) in zip(best.ids.dropFirst(), best.probabilities) where id >= 5 {
            text += vocab[id]
            confidence.append(p)
        }
        text = text.filter { !$0.isWhitespace }.replacingOccurrences(of: "…", with: "...")
        for r in text.ranges(of: #/[・.]{2,}/#).reversed() {
            text.replaceSubrange(r, with: String(repeating: ".", count: text[r].count))
        }
        // Map token offsets through whitespace removal and expanded ellipses.
        // A local runner-up that did not reach EOS needs stronger corroboration.
        var options = [GlyphOption]()
        for (j, id, p) in best.alternatives {
            guard best.ids[j] >= 5, vocab[best.ids[j]].count == 1, vocab[id].count == 1,
                let glyph = vocab[id].first, glyph.isLetter
            else { continue }
            let prefix = best.ids[..<j].filter { $0 >= 5 }.map { vocab[$0] }.joined()
                .filter { !$0.isWhitespace }.replacingOccurrences(of: "…", with: "...")
            guard text.dropFirst(prefix.count).first == vocab[best.ids[j]].first else { continue }
            var ids = best.ids
            ids[j] = id
            let alternate = finished.first { $0.ids == ids && $0.ids.last == 3 }
            options.append(
                GlyphOption(
                    index: prefix.count, glyph: glyph, probability: p,
                    original: best.probabilities[j - 1], logGap: alternate.map { best.score - $0.score }))
        }
        let punctuation = finished.contains { beam in
            let symbols = beam.ids.filter { $0 >= 5 }.map { vocab[$0] }.joined()
            return !symbols.isEmpty && symbols.allSatisfy { "…・.。".contains($0) }
        }
        return MangaReading(
            text: text, confidence: confidence, options: options,
            hasPunctuationHypothesis: punctuation)
    }
}
