import CoreGraphics
import Foundation

/// Oversized lettering often has a pair of matching smaller glyphs
/// following the initial syllable. Look for the pair in the ink, even
/// when the layout detector did not propose a line.
enum DisplayLettering {
    /// A very heavy first character followed by two separated strokes.
    /// Equalize the sizes of the two cells before passing them to the
    /// decoder. Reject layouts with several plausible lower cells.
    struct Poster {
        let top: CGRect
        let lower: CGRect
        var bounds: CGRect { top.union(lower) }
    }
    static func posters(_ parts: [MangaDetector.Component], unit: Int) -> [Poster] {
        let large = parts.filter { p in
            p.box.h >= unit * 3 && p.box.w >= unit * 2 && p.count * 3 >= p.box.w * p.box.h
        }
        guard large.count < 80 else { return [] }
        func rect(_ part: MangaDetector.Component) -> CGRect {
            let b = part.box
            return CGRect(x: b.x, y: b.y, width: b.w, height: b.h)
        }
        var found = [Poster]()
        for item in large {
            let top = rect(item)
            guard top.height >= CGFloat(5 * unit), top.height <= CGFloat(11 * unit),
                abs(top.width - top.height) < top.height * 0.2,
                CGFloat(item.count) > top.width * top.height * 0.48
            else { continue }
            let below = large.map(rect).filter { r in
                r.minY > top.maxY && r.minY - top.maxY < top.height / 3 && r.midX > top.minX
                    && r.midX < top.maxX && r.width < top.width / 2 && r.height < top.height
            }
            guard below.count == 2, !below[0].intersects(below[1]) else { continue }
            let lower = below[0].union(below[1])
            guard lower.width > top.width * 0.75, lower.height > top.height * 0.55 else { continue }
            found.append(Poster(top: top, lower: lower))
        }
        return found
    }

    static func poster(_ pair: Poster, page: MangaImage, decoder: MangaDecoder) throws -> String? {
        var trial = [MangaReading]()
        for padding in [8, 12, 5] {
            guard
                let ctx = CGContext(
                    data: nil, width: 80, height: 160, bitsPerComponent: 8, bytesPerRow: 80,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0), let buffer = ctx.data
            else { return nil }
            let bytes = buffer.assumingMemoryBound(to: UInt8.self)
            bytes.initialize(repeating: 255, count: 80 * 160)
            let span = 80 - 2 * padding
            for (j, r) in [pair.top, pair.lower].enumerated() {
                for y in 0..<span {
                    let row = (Int(r.minY) + y * Int(r.height) / span) * page.width
                    for x in 0..<span where page.gray[row + Int(r.minX) + x * Int(r.width) / span] < 90 {
                        bytes[(80 * j + padding + y) * 80 + padding + x] = 0
                    }
                }
            }
            guard let normalized = ctx.makeImage() else { return nil }
            let result = try decoder.read(
                MangaImage(normalized), box: .init(x: 0, y: 0, w: 80, h: 160), margin: 0)
            guard result.text.range(of: #"^[一-龯ァ-ヺ][ぁ-ヺー]$"#, options: .regularExpression) != nil,
                result.confidence.count == 2, result.confidence.allSatisfy({ $0 >= 0.25 })
            else { continue }
            if trial.contains(where: {
                $0.text == result.text
                    && zip($0.confidence, result.confidence).allSatisfy { max($0, $1) > 0.55 }
            }) {
                return result.text
            }
            trial.append(result)
        }
        return nil
    }
    /// A row of large, similarly sized ink components can survive both
    /// the line detector clipping the final character and Vision timing out.
    static func rows(_ parts: [MangaDetector.Component], unit: Int) -> [TextLine] {
        let cells = parts.compactMap { part -> CGRect? in
            let b = part.box
            guard b.h >= unit, b.h <= 6 * unit, b.w * 4 >= b.h * 3, b.w * 3 <= b.h * 4,
                part.count * 4 >= b.w * b.h
            else { return nil }
            return CGRect(x: b.x, y: b.y, width: b.w, height: b.h)
        }.sorted { $0.minX < $1.minX }
        guard cells.count <= 150 else { return [] }
        var used = Set<Int>()
        var lines = [TextLine]()
        for (i, a) in cells.enumerated() where !used.contains(i) {
            var rect = a
            var items = [i]
            for j in cells.indices.dropFirst(i + 1) {
                let b = cells[j]
                if b.minX - rect.maxX > a.width / 2 { break }
                guard b.minX >= rect.maxX - a.width / 6, abs(a.midY - b.midY) < a.height / 4,
                    abs(a.height - b.height) < a.height / 4
                else { continue }
                rect = rect.union(b)
                items.append(j)
            }
            guard items.count >= 3 else { continue }
            used.formUnion(items)
            let margin = max(2, rect.height / 12)
            lines.append(TextLine(text: "", box: rect.insetBy(dx: -margin, dy: -margin), vertical: false))
        }
        return lines.sorted { $0.box.width > $1.box.width }
    }
    struct Echo {
        let box: MangaRect
        let tail: MangaRect
        let pitch: Int
        let terminal: Bool
    }

    static func candidates(_ parts: [MangaDetector.Component], page: MangaImage, unit: Int) -> [Echo] {
        let solid = parts.compactMap { component -> MangaRect? in
            let r = component.box
            guard r.y > page.height / 10, r.bottom < page.height * 9 / 10, r.x > page.width / 20,
                r.right < page.width * 19 / 20, component.count * 5 >= r.w * r.h,
                component.count * 4 < 3 * r.w * r.h
            else { return nil }
            return r
        }
        let cells = solid.filter {
            $0.w >= unit * 3 / 2 && $0.w <= unit * 6 && $0.h * 4 >= $0.w * 3 && $0.h * 3 <= $0.w * 4
        }
        guard cells.count <= 100, solid.count <= 1600 else { return [] }
        var result = [Echo]()
        for a in cells {
            for b in cells where b.x > a.x {
                let step = b.x - a.x
                guard step * 4 >= a.w * 3, step * 10 <= a.w * 17,
                    abs(a.y - b.y) * 2 <= a.h, abs(a.w - b.w) * 4 <= a.w,
                    abs(a.h - b.h) * 4 <= a.h, similar(a, b, in: page)
                else { continue }
                let prior = cells.filter {
                    $0.right <= a.x + a.w / 4 && $0.right >= a.x - a.w && $0.h * 10 >= a.h * 11
                        && $0.h <= 2 * a.h && abs($0.y - a.y) <= a.h
                }
                guard prior.count == 1, let head = prior.first else { continue }
                // A final detached dot and low sweeping stroke (ン/ッ).
                let ending = solid.first { r in
                    r.x >= b.right - b.w / 3 && r.x <= b.right + b.w / 3 && r.y >= b.bottom - b.h / 4
                        && r.y < b.bottom + b.h / 2 && r.w >= b.w * 3 / 4 && r.w * 2 < b.w * 3
                        && r.h * 2 <= b.h && r.h * 5 >= b.h
                }
                let end = ending.flatMap { bar in
                    solid.contains {
                        $0.x >= bar.x && $0.right <= bar.right && $0.bottom <= bar.y
                            && $0.bottom >= bar.y - b.h / 3 && $0.w * 3 >= b.w && $0.h * 4 >= b.h
                    } ? bar : nil
                }
                let x = head.x - (step > a.w ? head.w / 4 : 0)
                let y = min(head.y, a.y, b.y)
                let right = end?.right ?? b.right
                let bottom = max(head.bottom, a.bottom, b.bottom, end?.bottom ?? 0)
                guard x >= 0, right - x >= 2 * (bottom - y) else { continue }
                result.append(
                    Echo(
                        box: .init(x: x, y: y, w: right - x, h: bottom - y),
                        tail: .init(x: a.x, y: a.y, w: right - a.x, h: bottom - a.y),
                        pitch: a.h, terminal: end != nil))
                if result.count == 2 { return result }
            }
        }
        return result
    }

    static func similar(_ a: MangaRect, _ b: MangaRect, in page: MangaImage) -> Bool {
        func ink(_ r: MangaRect, _ x: Int, _ y: Int) -> Bool {
            page.gray[(r.y + (2 * y + 1) * r.h / 32) * page.width + r.x + (2 * x + 1) * r.w / 32] < 110
        }
        var common = 0
        var union = 0
        for y in 0..<16 {
            for x in 0..<16 {
                let lhs = ink(a, x, y)
                let rhs = ink(b, x, y)
                if lhs || rhs { union += 1 }
                if lhs && rhs { common += 1 }
            }
        }
        return common >= 45 && common * 3 >= union * 2
    }

    static func reconcile(_ whole: [MangaReading], tail: [MangaReading]) -> String? {
        // Do not force the repeated vowel or the final kana. Both must
        // appear in decoder hypotheses for independent parts of the word.
        let vowels = "アイウエオァィゥェォ"
        func expanded(_ text: String) -> String {
            String(
                text.map { c in
                    guard let i = Array("ァィゥェォ").firstIndex(of: c) else { return c }
                    return Array("アイウエオ")[i]
                })
        }
        var answers = Set<String>()
        for read in whole {
            let word = Array(read.text)
            guard word.count == 4, vowels.contains(word[1]),
                expanded(String(word[1])) == expanded(String(word[2])),
                read.confidence.count == 4, read.confidence[0] > 0.32
            else { continue }
            for piece in tail {
                guard piece.text.count == 3, let last = piece.text.last, "ンッ".contains(last),
                    expanded(String(piece.text.prefix(2))) == expanded(String(word[1...2])),
                    whole.contains(where: {
                        $0.text.first == word.first && $0.text.last == last
                            && ($0.confidence.first ?? 0) > 0.25
                    })
                else { continue }
                let result = String(word.prefix(3)) + String(last)
                if SoundEffect.gloss(result) != nil { answers.insert(result) }
            }
        }
        return answers.count == 1 ? answers.first : nil
    }

    static func read(_ candidate: Echo, page: MangaImage, decoder: MangaDecoder) throws -> String? {
        let pitch = candidate.pitch
        if candidate.terminal {
            // Include both the antialiased boundary and the tight ink span.
            let box = candidate.box
            let tight = MangaRect(x: box.x, y: box.y, w: box.w - 1, h: box.h)
            var reads = [MangaReading]()
            for rect in [box, tight] {
                for margin in [pitch / 5 - 1, pitch / 4] {
                    reads.append(try decoder.read(page, box: rect, margin: margin))
                }
            }
            guard
                reads.contains(where: {
                    $0.text.range(of: #"([ァィゥェォアイウエオ])\1"#, options: .regularExpression) != nil
                })
            else { return nil }
            let tail = try [pitch * 7 / 10, pitch * 3 / 4].map {
                try decoder.read(page, box: candidate.tail, margin: $0)
            }
            return reconcile(reads, tail: tail)
        }
        let reads = try [pitch / 4, pitch / 3, pitch / 2].map {
            try decoder.read(page, box: candidate.box, margin: $0)
        }
        let stable = reads.filter { r in
            r.text.range(of: #"^[ァ-ヺ]{1,2}[アイウエオ][ァィゥェォアイウエオ]+$"#, options: .regularExpression) != nil
                && (r.confidence.first ?? 0) > 0.5 && SoundEffect.gloss(r.text) != nil
        }
        guard let word = stable.first?.text, stable.filter({ $0.text == word }).count >= 2 else { return nil }
        return word
    }
}
