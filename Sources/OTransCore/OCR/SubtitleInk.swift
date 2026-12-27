import CoreGraphics
import Foundation

/// Bright type outlined in dark ink. Drop bright regions connected to
/// the surround so that the paper itself does not turn into a black slab.
enum SubtitleInk {
    struct Mask {
        let image: MangaImage
        let inset: Int
        let count: Int
    }

    static func isolate(_ page: MangaImage, box: MangaRect, threshold: UInt8) throws -> Mask? {
        let border = 6
        guard box.x >= border, box.y >= border, box.right + border <= page.width,
            box.bottom + border <= page.height,
            box.w * box.h <= 240_000
        else { return nil }
        let r = box.clipped(to: page.width, page.height, margin: border)
        let w = r.w
        let h = r.h
        guard
            let ctx = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0), let buffer = ctx.data
        else { return nil }
        let pixels = buffer.assumingMemoryBound(to: UInt8.self)
        pixels.initialize(repeating: 255, count: w * h)
        var bright = [Bool]()
        bright.reserveCapacity(w * h)
        for y in r.y..<r.bottom {
            bright += page.gray[(y * page.width + r.x)..<(y * page.width + r.right)].map { $0 >= threshold }
        }
        var queue = [Int]()
        var strokes = 0
        var ink = 0
        for start in bright.indices where bright[start] {
            queue.removeAll(keepingCapacity: true)
            queue.append(start)
            bright[start] = false
            var i = 0
            var left = w
            var right = 0
            var top = h
            var bottom = 0
            while i < queue.count {
                let p = queue[i]
                let x = p % w
                let y = p / w
                i += 1
                left = min(left, x)
                right = max(right, x)
                top = min(top, y)
                bottom = max(bottom, y)
                for k in [p - 1, p + 1, p - w, p + w]
                where k >= 0 && k < bright.count && bright[k] && abs(k % w - x) <= 1 {
                    bright[k] = false
                    queue.append(k)
                }
            }
            guard left > 0, right < w - 1, top > 0, bottom < h - 1, i >= 4,
                right - left <= min(box.h, box.w / 2), bottom - top <= box.h
            else { continue }
            strokes += 1
            ink += i
            for k in queue { pixels[k] = 0 }
        }
        guard strokes >= 5, ink * 20 >= box.w * box.h, ink * 2 < box.w * box.h,
            let image = ctx.makeImage()
        else { return nil }
        return try Mask(image: MangaImage(image), inset: border, count: strokes)
    }

    static func bands(width: Int, height: Int, length: Int) -> Int {
        // Japanese square type gives an approximate pitch even if the
        // detector grouped multiple caption rows into one rectangle.
        let rows = sqrt(Double(length * height) / Double(max(1, width)))
        return min(4, max(1, Int(rows.rounded())))
    }

    static func lineWidth(_ page: MangaImage, box: MangaRect, row: Int, height: Int) -> Int {
        var blank = 0
        for x in 0..<box.w {
            var dark = 0
            for y in 0..<height where page.gray[(box.y + row * height + y) * page.width + box.x + x] < 145 {
                dark += 1
            }
            blank = dark * 8 < height ? blank + 1 : 0
            if blank >= max(8, height / 3), x >= height * 2 { return x - blank + 1 + height / 6 }
        }
        return box.w
    }

    static func score(_ read: MangaReading) -> Float {
        guard !read.text.isEmpty, read.confidence.count == read.text.count else { return 0 }
        return read.confidence.reduce(0, +) / Float(read.confidence.count)
    }

    static func select(_ reads: [MangaReading]) -> String? {
        let ranked = reads.filter { r in
            r.text.count >= 2 && score(r) >= 0.75
                && r.text.range(of: #"^[ぁ-ヺ一-龯々0-9０-９・、。?？!！ー]+$"#, options: .regularExpression) != nil
        }.sorted { score($0) > score($1) }
        guard let best = ranked.first else { return nil }
        let letters = Array(best.text)
        let confirmed =
            reads.filter { other in
                guard other.text.count == letters.count, score(other) > 0.50 else { return false }
                return zip(other.text, letters).filter { $0 == $1 }.count * 3 >= letters.count * 2
            }.count >= 2
        guard confirmed || score(best) > 0.93 else { return nil }
        return best.text
    }

    static func recover(_ initial: MangaReading, box: MangaRect, page: MangaImage, decoder: MangaDecoder)
        throws -> String?
    {
        guard initial.text.count >= 5, box.w >= box.h * 3 / 2, box.h >= 20, box.w <= 900,
            initial.confidence.contains(where: { $0 < 0.75 })
        else { return nil }
        let count = bands(width: box.w, height: box.h, length: initial.text.count)
        let height = box.h / count
        guard height >= 14, height <= 120,
            let first = try isolate(page, box: box, threshold: 165),
            first.count >= initial.text.count
        else { return nil }
        let masks =
            [first] + (try [185, 205].compactMap { try isolate(page, box: box, threshold: UInt8($0)) })
        guard masks.count > 1 else { return nil }
        var rows = [String]()
        for row in 0..<count {
            let width = count == 1 ? box.w : lineWidth(page, box: box, row: row, height: height)
            func trials(_ width: Int) throws -> [MangaReading] {
                try masks.map { mask in
                    try decoder.read(
                        mask.image,
                        box: .init(x: mask.inset, y: mask.inset + row * height, w: width, h: height),
                        margin: count == 1 ? mask.inset : 1)
                }
            }
            let readings = try trials(width)
            var candidate = select(readings)
            // A shorter heading may share its bounding box with a
            // photograph. Require the same full reading at two widths.
            if candidate == nil, row == 0, count >= 2, width >= height * 4 {
                var prior = Set<String>()
                for columns in [14, 13, 12, 11] {
                    let end = min(width - 1, height * columns / 4)
                    let words = try trials(end).compactMap { r -> String? in
                        let word = r.text.trimmingCharacters(in: CharacterSet(charactersIn: "・"))
                        guard score(r) > 0.72, word.count >= 3,
                            word.range(of: #"^[一-龯ァ-ヺー]+$"#, options: .regularExpression) != nil
                        else { return nil }
                        return word
                    }
                    let common = prior.intersection(words)
                    if common.count == 1 {
                        candidate = common.first
                        break
                    }
                    prior.formUnion(words)
                }
            }
            guard var word = candidate, word.count <= 2 * width / height + 2 else { return nil }
            if (word.hasPrefix("・") || word.hasSuffix("・")) && !initial.text.contains("・") {
                word = word.trimmingCharacters(in: CharacterSet(charactersIn: "・"))
            }
            // Detached punctuation and dakuten close to a line break
            // are easily lost when splitting an outlined caption.
            if let end = word.last, word.count > 2 {
                let body = String(word.dropLast())
                for alt in readings where alt.text.hasPrefix(body) && alt.text.count == word.count {
                    if let final = alt.text.last, initial.text.contains(String(alt.text.suffix(3))),
                        final.isPunctuation || sameBaseKana(end, final)
                    {
                        word = alt.text
                        break
                    }
                }
            }
            rows.append(word)
        }
        let joined = rows.joined()
        guard joined.count * 2 >= initial.text.count, joined.count * 2 <= initial.text.count * 3 else {
            return nil
        }
        // Require a shared run in the original, so diagrams cannot turn
        // into unrelated high-confidence phrases on inversion.
        let letters = Array(joined)
        guard letters.count >= 4,
            (0...(letters.count - 4)).contains(where: { initial.text.contains(String(letters[$0..<$0 + 4])) })
        else { return nil }
        var result = rows[0]
        for row in rows.dropFirst() {
            if initial.text.contains(result + "、") {
                result += "、"
            } else if result.last?.isPunctuation == false && row.last?.isPunctuation == true {
                result += "。"
            }
            result += row
        }
        return result
    }

    static func sameBaseKana(_ lhs: Character, _ rhs: Character) -> Bool {
        let a = String(lhs).decomposedStringWithCanonicalMapping.unicodeScalars
        let b = String(rhs).decomposedStringWithCanonicalMapping.unicodeScalars
        guard let start = a.first, (0x3041...0x30fa).contains(start.value) else { return false }
        return start == b.first
    }
}
