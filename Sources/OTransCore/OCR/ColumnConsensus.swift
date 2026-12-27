import Foundation

/// CTC scores and autoregressive probabilities aren't calibrated against
/// each other. Require agreement across two renderings and local anchors.
enum ColumnConsensus {
    static func needsReview(_ line: MangaReading, cells: Int) -> Bool {
        let n = line.text.count
        guard n >= 5, n == line.confidence.count, abs(n - cells) <= 3 else { return false }
        return line.confidence.contains { $0 < 0.80 } || DenseColumns.suspicious(line.text)
            || n != cells
    }

    private static func body(_ ch: Character) -> Bool {
        guard let value = ch.unicodeScalars.first?.value, ch.unicodeScalars.count == 1 else { return false }
        return (0x3041...0x3096).contains(value) || (0x30a1...0x30fa).contains(value)
            || (0x4e00...0x9fff).contains(value)
    }

    static func revise(_ line: MangaReading, cells: Int, first: MangaReading, second: MangaReading)
        -> MangaReading
    {
        let src = Array(line.text), a = Array(first.text), b = Array(second.text)
        // Both renders may omit the same terminal punctuation cell. Keep
        // the primary ending and never shift indices across a missing glyph.
        guard needsReview(line, cells: cells), a.count == b.count,
            a.count == cells || (a.count == cells-1 && src.count == cells && src.last?.isPunctuation == true),
            first.confidence.count == a.count, second.confidence.count == b.count
        else { return line }
        var letters = src
        var confidence = line.confidence
        var options = line.options
        // A whole-column match apart from one extra token provides a
        // stronger alignment than two independent edit paths.
        if src.count == cells + 1 && a == b {
            for i in 1..<(src.count - 1) {
                guard "<>".contains(src[i]),
                    src[i-1] != src[i], src[i] != src[i+1],
                    first.confidence[i-1] > 0.9, first.confidence[i] > 0.9,
                    second.confidence[i-1] > 0.9, second.confidence[i] > 0.9,
                    src.prefix(i).elementsEqual(a.prefix(i)), src.dropFirst(i+1).elementsEqual(a.dropFirst(i))
                else { continue }
                letters.remove(at: i)
                confidence.remove(at: i)
                options = options.compactMap { option in
                    guard option.index != i else { return nil }
                    return GlyphOption(index: option.index > i ? option.index-1 : option.index,
                        glyph: option.glyph, probability: option.probability, original: option.original,
                        logGap: option.logGap)
                }
                return MangaReading(text: String(letters), confidence: confidence, options: options)
            }
        }
        guard src.count == cells else { return line }
        var changed = Set<Int>()
        for i in a.indices where src[i] != a[i] && a[i] == b[i] {
            let primary = line.confidence[i]
            let low = min(first.confidence[i], second.confidence[i])
            let high = max(first.confidence[i], second.confidence[i])
            guard body(src[i]), body(a[i]), primary < 0.70, low >= 0.65,
                high >= (primary < 0.40 ? 0.80 : 0.90) else { continue }
            let neighbors = max(i-2, 0)...min(i+2, a.count-1)
            let matches = neighbors.filter { src[$0] == a[$0] && src[$0] == b[$0] }
            guard matches.count >= max(2, min(3, neighbors.count-1)),
                i == 0 || matches.contains(i-1), i == cells-1 || matches.contains(i+1)
            else { continue }
            letters[i] = a[i]
            confidence[i] = min(first.confidence[i], second.confidence[i])
            changed.insert(i)
        }
        guard !changed.isEmpty, changed.count <= 2 else { return line }
        return MangaReading(
            text: String(letters), confidence: confidence, options: options.filter { !changed.contains($0.index) })
    }
}
