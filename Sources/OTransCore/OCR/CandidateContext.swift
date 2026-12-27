import Foundation

/// A competing token from the same beam prefix. Keep the
/// original token coordinates here, before width and punctuation folding.
struct GlyphOption {
    let index: Int
    let glyph: Character
    let probability: Float
    let original: Float
    let logGap: Float?
}

enum CandidateContext {
    /// Use the unmodified page as evidence. A correction must not teach
    /// another uncertain box a new spelling during this pass.
    static func resolve(_ regions: [MangaOCR.Region], knownNames: Set<String>) -> [MangaOCR.Region] {
        regions.enumerated().map { i, region in
            guard !region.effect, !region.options.isEmpty else { return region }
            let local = regions.indices.compactMap { j -> String? in
                guard j != i, abs(i - j) <= 12, !regions[j].effect, regions[j].box != region.box else { return nil }
                return regions[j].text
            }
            let text = select(region.text, options: region.options, nearby: local, knownNames: knownNames)
            return MangaOCR.Region(text: text, box: region.box, vertical: region.vertical, clause: region.clause)
        }
    }

    static func select(_ text: String, options: [GlyphOption], nearby: [String], knownNames: Set<String>) -> String {
        let source = Array(text)
        guard source.count >= 3 else { return text }
        var supported = Set<String>()
        for option in options {
            let i = option.index
            guard source.indices.contains(i), option.glyph != source[i], option.glyph.isLetter,
                option.original < 0.90, option.probability >= 0.012, (option.logGap ?? 0) < 5,
                source[i].isLetter || source[i].isNumber
            else { continue }
            let prefix = String(source[..<i])
            let suffix = String(source[(i + 1)...])
            let context = nearby + [prefix, suffix]
            func evidence(_ glyph: Character) -> Int {
                var value = 0
                var chars = source
                chars[i] = glyph
                // Match a repeated lexical fragment, not just a particle
                // or an arbitrary sequence of punctuation.
                for length in 3...min(7, chars.count) {
                    for start in max(0, i - length + 1)...min(i, chars.count - length) {
                        let word = String(chars[start..<(start + length)])
                        guard word.allSatisfy(\.isLetter) else { continue }
                        if knownNames.contains(word) { value = max(value, 9) }
                        if context.contains(where: { $0.contains(word) }),
                            length >= 4 || word.range(of: "[一-龯ァ-ヺ]", options: .regularExpression) != nil
                        {
                            value = max(value, length)
                        }
                    }
                }
                return value
            }
            // A single number embedded in hiragana is suspicious only when
            // an actual alternate reading has independent textual support.
            if source[i].isNumber {
                guard prefix.last?.isHiraganaLetter == true, suffix.first?.isHiraganaLetter == true,
                    option.glyph.isHiraganaLetter
                else { continue }
            }
            let strength = evidence(option.glyph)
            if option.logGap == nil || option.probability < 0.06 {
                guard strength >= 4, option.original < 0.78 else { continue }
            }
            guard strength >= 3, evidence(source[i]) < 3 else { continue }
            supported.insert(prefix + String(option.glyph) + suffix)
        }
        return supported.count == 1 ? supported.first! : text
    }
}

extension Character {
    fileprivate var isHiraganaLetter: Bool {
        unicodeScalars.count == 1 && (0x3041...0x3096).contains(unicodeScalars.first!.value)
    }
}

extension CandidateContext {
    /// A decoder may append a whole word to a column containing only dots.
    /// Only suppress it if the punctuation-only hypothesis and pixels agree.
    static func onlyDots(_ box: MangaRect, page: MangaImage) -> Bool {
        guard box.w >= 6, box.w <= 64, box.h >= 2 * box.w else { return false }
        var rows = [Int]()
        var last = -2
        let inset = box.w / 8
        for y in box.y..<box.bottom {
            var ink = 0
            for x in (box.x + inset)..<(box.right - inset) where page.gray[y * page.width + x] < 160 {
                guard abs(x - box.x - box.w / 2) <= max(2, box.w / 4) else { return false }
                ink += 1
            }
            if ink == 0 { continue }
            if last != y - 1 { rows.append(y) }
            guard ink <= max(3, box.w / 3), y - rows.last! < max(3, box.w / 3) else { return false }
            last = y
        }
        guard rows.count >= 4 else { return false }
        let gaps = zip(rows.dropFirst(), rows).map { $0 - $1 }
        return gaps.min()! >= 2 && gaps.max()! <= 2 * gaps.min()!
    }
}
extension CandidateContext {
    // A large space between vertical runs may separate two utterances in a
    // single balloon. Never insert a boundary from language alone.
    static func leftRun(_ box: MangaRect, page: MangaImage) -> MangaRect? {
        guard box.w >= 42, box.h >= 46, box.w < box.h * 2 else { return nil }
        var gaps = [Range<Int>]()
        var start = box.x
        for x in box.x..<box.right {
            let hasInk = (box.y..<box.bottom).contains { page.gray[$0 * page.width + x] < 155 }
            guard hasInk else { continue }
            if start > box.x, x > start { gaps.append(start..<x) }
            start = x + 1
        }
        guard let gap = gaps.max(by: { $0.count < $1.count }),
            gap.count >= max(9, box.w / 7), gap.lowerBound - box.x >= 12, box.right - gap.upperBound >= 12,
            gaps.filter({ $0.count * 3 >= gap.count * 2 }).count == 1
        else { return nil }
        return MangaRect(x: box.x, y: box.y, w: gap.lowerBound - box.x, h: box.h)
    }
}
