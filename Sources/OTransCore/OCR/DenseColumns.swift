import CoreGraphics
import Foundation

/// A tightly printed vertical paragraph can exceed both the square encoder's
/// spatial resolution and the decoder's token limit. Locate the body grid
/// independently of the text, including when ruby fills the spaces between runs.
enum DenseColumns {
    struct Period {
        let step, phase, strength: Double
    }

    /// Find the most coherent repeating band in the ink projection. Search
    /// frequency rather than pitch so large type costs no more than small type.
    static func period(_ projection: [Int], range: ClosedRange<Double>) -> Period? {
        let total = Double(projection.reduce(0, +))
        guard total > 0, range.lowerBound > 0 else { return nil }
        var best: Period?
        let n = Double(projection.count)
        for cycles in stride(from: n / range.upperBound, through: n / range.lowerBound, by: 0.05) {
            let angle = 2 * Double.pi * cycles / n
            let c = cos(angle)
            let s = sin(angle)
            var x = 1.0
            var y = 0.0
            var a = 0.0
            var b = 0.0
            for ink in projection {
                a += Double(ink) * x
                b += Double(ink) * y
                (x, y) = (x * c - y * s, x * s + y * c)
            }
            let strength = hypot(a, b) / total
            if strength > (best?.strength ?? 0) {
                let pitch = n / cycles
                let first = atan2(b, a) / angle
                best = Period(step: pitch, phase: first < 0 ? first + pitch : first, strength: strength)
            }
        }
        return best
    }

    struct Grid {
        let centers: [Double]
        let pitch: Double
        let row: Double
        let top: Double
    }

    static func grid(in box: MangaRect, page: MangaImage) -> Grid? {
        guard (108...1600).contains(box.w), (112...1600).contains(box.h),
            box.x >= 0, box.y >= 0, box.right <= page.width, box.bottom <= page.height
        else { return nil }
        var xs = Array(repeating: 0, count: box.w)
        var ys = Array(repeating: 0, count: box.h)
        for y in 0..<box.h {
            let offset = (y + box.y) * page.width + box.x
            for x in 0..<box.w where page.gray[offset + x] < 105 {
                xs[x] += 1
                ys[y] += 1
            }
        }
        let ink = Double(xs.reduce(0, +)) / Double(box.w * box.h)
        // Regular ruling also has strong peaks on both axes. Printed glyphs
        // leave breaks along the strokes; full-width rules do not.
        guard ys.filter({ $0 * 10 >= box.w * 9 }).count < max(4, box.h / 25),
            xs.filter({ $0 * 10 >= box.h * 9 }).count < max(4, box.w / 25)
        else { return nil }
        guard (0.08...0.54).contains(ink),
            let across = period(xs, range: 10...min(64, Double(box.w) / 6)),
            across.strength > 0.24
        else { return nil }
        let p = across.step
        let centers = stride(from: across.phase, to: Double(box.w), by: p).filter {
            $0 > 0.17 * p && $0 < Double(box.w) - 0.17 * p
        }
        guard (7...48).contains(centers.count) else { return nil }
        let supported = centers.filter { cx in
            let middle = Int(cx.rounded())
            let radius = Int(p * 0.25)
            let strip = xs[max(0, middle - radius)...min(box.w - 1, middle + radius)]
            return strip.reduce(0, +) > strip.count * box.h / 7
        }
        guard supported.count * 5 >= centers.count * 4,
            let down = period(ys, range: (p * 0.53)...(p * 0.93)),
            down.strength > 0.055, down.step >= 8, Double(box.h) / down.step <= 46,
            Double(box.h) / down.step >= 9, Double(centers.count * box.h) / down.step > 130
        else { return nil }
        let row = down.step
        var y = down.phase - (row - 1) / 2
        while y < -row * 0.3 { y += row }
        return Grid(centers: centers.reversed().map { $0 + Double(box.x) }, pitch: p, row: row, top: Double(box.y) + y)
    }

    static func cells(_ page: MangaImage, box: MangaRect, grid: Grid, index: Int, alternate: Bool = false)
        -> PaddleSmall.Cells?
    {
        let side = Int(grid.row.rounded())
        let cx = grid.centers[index]
        let x = Int((cx - Double(side - 1) / 2).rounded())
        let top = Int(grid.top.rounded())
        guard x >= 1, x + side < page.width, top >= 1 else { return nil }
        // The scan can have mild skew. Track the nearest local trough
        // without allowing drift by an entire glyph.
        var a = 0.0
        var b = 0.0
        let angle = 2 * Double.pi / grid.row
        for yy in top..<min(box.bottom, page.height) {
            let i = yy * page.width + x
            let ink = Double(page.gray[i..<(i + side)].filter { $0 < 105 }.count)
            let t = angle * (Double(yy) - grid.top - (grid.row - 1) / 2)
            a += cos(t) * ink
            b += sin(t) * ink
        }
        let shift = atan2(b, a) / angle
        let origin = grid.top + (!alternate && abs(shift) < grid.row * 0.18 ? shift * 0.8 : 0)
        var starts = [Int]()
        var last = 0
        for k in 0..<48 {
            let y = Int((origin + Double(k) * grid.row).rounded())
            if y < 0 || y >= box.bottom + side || y + side >= page.height
                || (y >= box.bottom
                    && (y..<(y + side)).contains(where: { row in
                        let i = row * page.width + box.x
                        return page.gray[i..<(i + box.w)].filter { $0 < 100 }.count > box.w * 4 / 5
                    }))
            {
                break
            }
            var ink = 0
            for line in y..<(y + side) {
                let i = line * page.width + x
                ink += page.gray[i..<(i + side)].filter { $0 < 110 }.count
            }
            if ink >= side / 2 { last = k + 1 }
            if k >= last + 1 { break }
            starts.append(y)
        }
        guard last > 0 else { return nil }
        return PaddleSmall.Cells(x: x, side: side, starts: Array(starts.prefix(last)))
    }

    /// Reflow only the decoder input. Keep the coordinates of the original
    /// column and the right-to-left reading order for the overlay.
    static func folded(_ page: MangaImage, box: MangaRect, grid: Grid, index: Int, alternate: Bool = false) throws -> (
        MangaImage, Int
    )? {
        guard let strip = cells(page, box: box, grid: grid, index: index, alternate: alternate) else { return nil }
        let x = strip.x, starts = strip.starts, side = strip.side, last = starts.count
        let columns = alternate ? min(3, last) : min(4, max(1, (last + 6) / 8))
        let rows = (last + columns - 1) / columns
        let stride = side + (alternate ? 6 : max(4, side * 2 / 5))
        let width = stride * columns + 4
        let height = rows * side + 6
        guard
            let ctx = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
            let ptr = ctx.data?.assumingMemoryBound(to: UInt8.self)
        else { throw MangaError.badResponse }
        ptr.initialize(repeating: 255, count: width * height)
        for k in 0..<last {
            let dx = 2 + (columns - 1 - k / rows) * stride + (stride - side) / 2
            for yy in 0..<side {
                for xx in 0..<side {
                    let i = (starts[k] + yy) * page.width + x + xx
                    let z = Int(sqrt(Double(page.gray[i])) * 22)
                    ptr[(3 + (k % rows) * side + yy) * width + dx + xx] = UInt8(clamping: z)
                }
            }
        }
        guard let result = ctx.makeImage() else { throw MangaError.badResponse }
        return (try MangaImage(result), last)
    }

    /// A Latin symbol or digit between Japanese glyphs can be a stray
    /// interpretation of a stroke. Never remove it on that basis alone.
    static func suspicious(_ line: String) -> Bool {
        line.range(of: #"[<>]|[ぁ-ヺ一-龯][A-Za-z0-9][ぁ-ヺ一-龯]"#, options: .regularExpression) != nil
    }

    static func preferAlternate(_ candidate: MangaReading, over initial: MangaReading, cells: Int) -> Bool {
        let text = candidate.text
        guard !suspicious(text), text.count >= 5, !candidate.confidence.isEmpty,
            candidate.confidence.reduce(0, +) >= Float(candidate.confidence.count) * 0.88,
            abs(text.count - cells) < abs(initial.text.count - cells),
            text.prefix(2) == initial.text.prefix(2), text.suffix(2) == initial.text.suffix(2)
        else { return false }
        return true
    }

    // Prefer a sentence boundary at a physical column break. Keep the
    // input short enough for page translation without giving each column
    // an unrelated translation. Never rearrange the detected rectangles.
    static func chunks(_ lines: [String]) -> [Range<Int>] {
        var result = [Range<Int>]()
        var start = 0
        while start < lines.count {
            var end = start
            var boundary: Int?
            var length = 0
            while end < lines.count {
                length += lines[end].count
                end += 1
                if let last = lines[end - 1].last, "。！？!?".contains(last) {
                    boundary = end
                    if length >= 68 { break }
                }
                if length >= 120 {
                    if let boundary, boundary > start + 1 { end = boundary }
                    break
                }
            }
            if lines.count - end == 1 { end = lines.count }
            result.append(start..<end)
            start = end
        }
        return result
    }

    static func recover(
        _ box: MangaRect, page: MangaImage, grid: Grid,
        review: ((MangaReading, PaddleSmall.Cells) throws -> MangaReading)? = nil,
        read: (MangaImage) throws -> MangaReading
    ) throws -> [MangaOCR.Region]? {
        var lines = [MangaReading]()
        var reliable = 0
        var retries = 0
        for i in grid.centers.indices {
            try Task.checkCancellation()
            guard let (image, count) = try folded(page, box: box, grid: grid, index: i) else { return nil }
            var line = try autoreleasepool { try read(image) }
            if retries < 4, line.text.count > count, suspicious(line.text),
                let (alternate, _) = try folded(page, box: box, grid: grid, index: i, alternate: true)
            {
                retries += 1
                let retry = try autoreleasepool { try read(alternate) }
                if preferAlternate(retry, over: line, cells: count) { line = retry }
            }
            if let review, ColumnConsensus.needsReview(line, cells: count),
                let strip = cells(page, box: box, grid: grid, index: i)
            {
                line = try review(line, strip)
            }
            let letters = line.text.filter(\.isLetter).count
            let confidence = line.confidence.reduce(0, +) / Float(max(1, line.confidence.count))
            guard !line.text.isEmpty, letters <= count + max(4, count / 3) else { return nil }
            if confidence >= 0.77 && letters * 2 >= count { reliable += 1 }
            if i == 3 && reliable < 2 { return nil }
            lines.append(line)
        }
        guard reliable * 4 >= lines.count * 3 else { return nil }
        func edge(_ i: Int) -> Int {
            if i == 0 { return box.right }
            if i == grid.centers.count { return box.x }
            return Int(((grid.centers[i - 1] + grid.centers[i]) / 2).rounded())
        }
        var regions = [MangaOCR.Region]()
        for chunk in chunks(lines.map(\.text)) {
            let left = edge(chunk.upperBound)
            let right = edge(chunk.lowerBound)
            var text = ""
            var options = [GlyphOption]()
            for line in lines[chunk] {
                let offset = text.count
                options += line.options.map {
                    GlyphOption(
                        index: $0.index + offset, glyph: $0.glyph, probability: $0.probability, original: $0.original,
                        logGap: $0.logGap)
                }
                text += line.text
            }
            let rect = [left, box.y, right - left, box.h]
            regions.append(MangaOCR.Region(text: text, box: rect, vertical: true, options: options))
        }
        return regions
    }
}
