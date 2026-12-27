import CoreGraphics
import Foundation

extension JapaneseOCR {
    /// Only revisit dense horizontal paragraphs. Character strokes a few
    /// pixels wide are sensitive to the downsampling of a full-page request.
    static func refineSmallPrint(_ groups: [Dialogue], in image: CGImage, area: ReadingArea) throws
        -> [Dialogue]
    {
        var result = groups
        let headings = groups.filter {
            !$0.vertical && $0.text.range(of: "^[一-龯]{3,5}$", options: .regularExpression) != nil
        }.map(\.text)
        var budget = 12
        for i in groups.indices where !groups[i].vertical && budget > 0 {
            let group = groups[i]
            let r = group.box.applying(.init(scaleX: area.size.width, y: area.size.height)).integral
            guard group.text.count >= 22, r.height >= 22, r.width >= 90, r.width <= 480, r.height <= 150,
                r.width * r.height / CGFloat(group.text.count) < 295,
                group.text.range(of: "[ぁ-ん]", options: .regularExpression) != nil,
                let crop = image.cropping(to: r.insetBy(dx: -2, dy: -2))
            else { continue }
            budget -= 1
            var trials = [String]()
            for f in [2, 3, 4] {
                try Task.checkCancellation()
                let w = crop.width * f
                let h = crop.height * f
                guard
                    let c = CGContext(
                        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
                else { continue }
                c.interpolationQuality = .high
                c.draw(crop, in: CGRect(x: 0, y: 0, width: w, height: h))
                guard let tile = c.makeImage() else { continue }
                let rows = try lines(in: tile).filter { !$0.vertical }
                let text = rows.sorted { $0.box.midY < $1.box.midY }.map(\.text).joined()
                if text.count >= group.text.count * 3 / 4 { trials.append(text) }
            }
            let revised = restoreLabel(consensus(group.text, readings: trials), headings: headings)
            if revised != group.text { result[i] = group.translated(revised) }
        }
        return result
    }

    // A digit at the end of a full name can be a broken kanji. Only
    // restore it if a unique heading on this page provides the spelling.
    static func restoreLabel(_ text: String, headings: [String]) -> String {
        var result = text
        for heading in Set(headings) where heading.count >= 3 {
            let stem = heading.dropLast()
            guard !headings.contains(where: { $0 != heading && $0.hasPrefix(stem) }) else { continue }
            result = result.replacingOccurrences(
                of: NSRegularExpression.escapedPattern(for: String(stem)) + "[0-9](?=[とがにはをの])",
                with: heading, options: .regularExpression)
        }
        return result
    }

    // Align all readings against the first pass. Require matching anchors
    // around an insertion, and never delete a word based on a cropped pass.
    static func consensus(_ original: String, readings: [String]) -> String {
        guard readings.count >= 2, original.count <= 320 else { return original }
        let base = Array(original)
        var votes = [Range<Int>: [String: Int]]()
        for s in readings where s.count <= base.count * 2 {
            let b = Array(s)
            let diff = b.difference(from: base)
            let removed = Set(
                diff.removals.map { change -> Int in
                    if case .remove(let i, _, _) = change { return i }
                    return -1
                })
            let inserted = Set(
                diff.insertions.map { change -> Int in
                    if case .insert(let i, _, _) = change { return i }
                    return -1
                })
            var i = 0
            var j = 0
            while i < base.count && j < b.count {
                let a = i
                let c = j
                while removed.contains(i) { i += 1 }
                while inserted.contains(j) { j += 1 }
                if j > c, a >= 2, i + 2 <= base.count, c >= 2, j + 2 <= b.count,
                    base[a - 2..<a] == b[c - 2..<c], base[i..<i + 2] == b[j..<j + 2],
                    a == i || (i - a == 1 && j - c == 1), j - c <= 24
                {
                    let replacement = String(b[c..<j])
                    if replacement.contains(where: { $0.isLetter }) {
                        votes[a..<i, default: [:]][replacement, default: 0] += 1
                    }
                }
                i += 1
                j += 1
            }
        }
        var output = base
        for (range, options) in votes.sorted(by: { $0.key.lowerBound > $1.key.lowerBound }) {
            // Repeated pairs may be a name. One changed character must
            // not introduce two spellings of a previously consistent name.
            if range.count == 1 {
                // Keep the original when another pass also reads it, or
                // when a substitution would affect the start of a crop.
                guard range.lowerBound >= 5, let best = options.values.max(), best >= 2,
                    best * 2 > readings.count
                else { continue }
                let anchor = String(base[range.lowerBound - 2...range.upperBound + 1])
                guard !readings.contains(where: { $0.contains(anchor) }) else { continue }
                let i = range.lowerBound
                let pair = String(base[i - 1...i])
                let nextPair = String(base[i...i + 1])
                if [pair, nextPair].contains(where: { original.components(separatedBy: $0).count > 2 }) {
                    continue
                }
            }
            // If every pass fills the same gap, allow one missing glyph
            // in the secondary readings only when they are subsequences.
            if range.isEmpty, options.values.reduce(0, +) >= 3,
                let longest = options.keys.max(by: { $0.count < $1.count }),
                longest.count >= 9,
                options.keys.allSatisfy({ s in
                    s.difference(from: longest).insertions.isEmpty && longest.count - s.count <= 1
                })
            {
                output.insert(contentsOf: longest, at: range.lowerBound)
            } else if let (replacement, n) = options.max(by: { $0.value < $1.value }), n >= 2 {
                output.replaceSubrange(range, with: replacement)
            }
        }
        return String(output)
    }
}
