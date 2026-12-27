import CoreGraphics
import Foundation

/// Finds narrow columns of upright dark glyphs and lays them out as horizontal strips.
/// Rotating the whole column would also turn the Japanese characters sideways.
struct VerticalText {
    struct Column {
        let box: CGRect
        let cells: [CGRect]
        let splitInitial: Bool
    }

    // A kana such as こ can have more white space inside it than between two glyphs.
    // Join only two small parts occupying one normal cell. Do not swallow ellipsis dots.
    static func joinStrokes(_ bands: [Range<Int>], width: Int) -> [Range<Int>] {
        var result: [Range<Int>] = []
        for band in bands {
            if let last = result.last, last.count * 2 < width, band.count * 2 < width,
                last.count >= max(2, width / 7), band.count >= max(2, width / 7),
                band.lowerBound - last.upperBound <= width / 3,
                (band.upperBound - last.lowerBound) * 3 >= width * 2,
                band.upperBound - last.lowerBound <= width
            {
                result[result.count - 1] = last.lowerBound..<band.upperBound
            } else {
                result.append(band)
            }
        }
        return result
    }

    static func columns(in image: CGImage) throws -> [Column] {
        let scale = min(1, 2100 / CGFloat(max(image.width, image.height)))
        let w = Int(CGFloat(image.width) * scale)
        let h = Int(CGFloat(image.height) * scale)
        guard
            let gray = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8,
                bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0),
            let data = gray.data
        else { return [] }
        gray.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        let original = CGAffineTransform(scaleX: 1 / scale, y: 1 / scale)
        var found: [Column] = []
        // Anisotropic blocks bridge the gaps between glyphs while keeping columns separate.
        for (dx, dy) in [(2, 4), (2, 7), (3, 5), (4, 8), (7, 14), (7, 21)] {
            // Large upright glyphs can have gaps wider than the earlier
            // passes bridge. Only extend a column already supported by ink.
            let extending = dy == 21
            let previous = extending ? found.filter { $0.box.width * scale >= 42 } : []
            if extending && previous.isEmpty { break }
            try Task.checkCancellation()
            let stride = (w + dx - 1) / dx + 2
            let rows = (h + dy - 1) / dy + 2
            var ink = [Bool](repeating: false, count: stride * rows)
            for y in 0..<h {
                let base = (1 + y / dy) * stride + 1
                for x in 0..<w where pixels[y * w + x] < 135 { ink[base + x / dx] = true }
            }
            let offsets = [-1, 1, -stride, stride, -stride - 1, -stride + 1, stride - 1, stride + 1]
            for start in ink.indices where ink[start] {
                var stack = [start]
                ink[start] = false
                var left = w
                var right = 0
                var top = h
                var bottom = 0
                while let i = stack.popLast() {
                    let x = (i % stride - 1) * dx
                    let y = (i / stride - 1) * dy
                    left = min(left, x)
                    right = max(right, x + dx)
                    top = min(top, y)
                    bottom = max(bottom, y + dy)
                    for offset in offsets where ink[i + offset] {
                        ink[i + offset] = false
                        stack.append(i + offset)
                    }
                }
                right = min(w, right)
                bottom = min(h, bottom)
                let width = right - left
                let height = bottom - top
                guard width >= 9, width <= 110, height >= width * 2, height <= width * 34 else { continue }
                var occupied = [Bool](repeating: false, count: height)
                var black = 0
                for y in top..<bottom {
                    for x in left..<right where pixels[y * w + x] < 135 {
                        occupied[y - top] = true
                        black += 1
                    }
                }
                let density = Double(black) / Double(width * height)
                guard (0.055...0.5).contains(density) else { continue }
                var ranges: [Range<Int>] = []
                var y = 0
                while y < height {
                    if !occupied[y] {
                        y += 1
                        continue
                    }
                    let first = y
                    while y < height && occupied[y] { y += 1 }
                    if let last = ranges.last, y - last.lowerBound <= width,
                        first - last.upperBound <= max(2, width / 6)
                    {
                        ranges[ranges.count - 1] = last.lowerBound..<y
                    } else {
                        ranges.append(first..<y)
                    }
                }
                ranges = joinStrokes(ranges, width: width)
                let splitInitial =
                    ranges.first.map { band in
                        band.count > width / 2 && band.contains(where: { !occupied[$0] })
                    } ?? false
                let regular = ranges.filter { $0.count * 2 >= width && $0.count * 4 <= width * 5 }
                guard ranges.count >= 2, regular.count * 3 >= ranges.count * 2 else { continue }
                // Joined glyphs with no blank row need a split near the expected character pitch.
                let sizes = regular.map(\.count).sorted()
                let typical = sizes[sizes.count / 2]
                if typical > 0, sizes.count >= 2 {
                    var refined: [Range<Int>] = []
                    for band in ranges {
                        let n = Int((Double(band.count) / Double(max(typical, width - 2))).rounded())
                        guard n >= 2, n <= 4, band.count >= typical * 2 - 1 else {
                            refined.append(band)
                            continue
                        }
                        var start = band.lowerBound
                        for i in 1..<n {
                            let center = band.lowerBound + i * band.count / n
                            let radius = max(1, typical / 6)
                            func ink(_ row: Int) -> Int {
                                (left..<right).reduce(0) { $0 + (pixels[(top + row) * w + $1] < 135 ? 1 : 0) }
                            }
                            let cut = (center - radius...center + radius).min { ink($0) < ink($1) } ?? center
                            if cut > start && ink(cut) <= max(2, width / 5) {
                                refined.append(start..<cut)
                                start = cut
                            }
                        }
                        refined.append(start..<band.upperBound)
                    }
                    ranges = refined
                }
                let box = CGRect(x: left, y: top, width: width, height: height).applying(original)
                if extending {
                    guard regular.count == ranges.count, ranges.count >= 4,
                        previous.contains(where: { old in
                            old.cells.count < ranges.count
                                && abs(old.box.midX - box.midX) <= box.width * 0.15
                                && abs(old.box.width - box.width) <= box.width * 0.20
                                && box.intersection(old.box).height >= old.box.height * 0.9
                        })
                    else { continue }
                }
                let cells = ranges.map {
                    CGRect(x: left, y: top + $0.lowerBound, width: width, height: $0.count).applying(original)
                }
                found.append(.init(box: box, cells: cells, splitInitial: splitInitial))
            }
        }
        var unique: [Column] = []
        // For equal counts, favor complete strokes over a partial glyph at a component edge.
        let ranked = found.sorted { a, b in
            if a.cells.count != b.cells.count { return a.cells.count > b.cells.count }
            if a.splitInitial != b.splitInitial { return a.splitInitial }
            return a.cells.reduce(0) { $0 + $1.height } > b.cells.reduce(0) { $0 + $1.height }
        }
        for candidate in ranked {
            // A one-pixel overlap in padded component bounds is common in tight vertical type.
            if !unique.contains(where: {
                let overlap = $0.box.intersection(candidate.box)
                return overlap.width > min($0.box.width, candidate.box.width) * 0.35
                    && overlap.height > min($0.box.height, candidate.box.height) * 0.25
            }) {
                unique.append(candidate)
            }
            if unique.count == 64 { break }
        }
        return unique
    }

    static func recognize(in image: CGImage) throws -> [TextLine] {
        try recognize(columns: columns(in: image), in: image)
    }

    static func recognize(columns: [Column], in image: CGImage) throws -> [TextLine] {
        guard let length = columns.map({ $0.cells.count }).max() else { return [] }
        let width = max(1024, 40 * length + 32)
        let height = max(768, 64 * columns.count)
        guard
            let canvas = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return [] }
        canvas.setFillColor(gray: 1, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for (row, column) in columns.enumerated() {
            for (i, rect) in column.cells.enumerated() {
                guard let crop = image.cropping(to: rect) else { continue }
                let h = min(40, rect.height / rect.width * 38)
                let center = CGFloat(height - row * 64 - 32)
                canvas.draw(crop, in: CGRect(x: CGFloat(16 + i * 40), y: center - h / 2, width: 38, height: h))
            }
        }
        guard let sheet = canvas.makeImage() else { return [] }
        let rows = Dictionary(grouping: try JapaneseOCR.lines(in: sheet)) { Int($0.box.midY / 64) }
        return columns.enumerated().compactMap { index, column in
            guard let parts = rows[index] else { return nil }
            var text = parts.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined()
            if column.splitInitial, !text.contains("」"), let first = text.first, "「～~•".contains(first),
                let second = text.dropFirst().first, "のんれこそとちら".contains(second)
            {
                // A leading two-stroke kana is sometimes read as a quote or a tilde.
                text = "こ" + text.dropFirst()
            }
            // A single CJK glyph and a digit from an isolated two-part drawing
            // isn't enough evidence to replace a stylized sound effect.
            if column.cells.count == 2, column.box.width >= 25, column.box.height > 2.5 * column.box.width,
                text.range(of: "^[一-龯][0-9]$", options: .regularExpression) != nil
            {
                return nil
            }
            guard text.count >= 2 else { return nil }
            return TextLine(
                text: text, box: column.box, vertical: true,
                glyphsAligned: text.count == column.cells.count && text.count >= 3
                    && text.range(of: "[ぁ-ヺ]", options: .regularExpression) != nil)
        }
    }
}
