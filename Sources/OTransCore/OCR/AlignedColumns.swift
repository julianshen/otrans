import CoreGraphics
import Foundation

extension ReadingArea {
    /// Ruby type and panel lines can connect otherwise separate components.
    /// Look for rows of square glyphs within one column of a known text run.
    func alignedColumn(beside line: TextLine, direction: Int) -> VerticalText.Column? {
        guard let gray, let data = gray.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let r = line.box
        let unit = Int(r.width.rounded())
        let top = max(0, Int(r.minY) - unit / 3)
        let bottom = min(gray.height, Int(r.minY) + 3 * unit)
        guard (10...64).contains(unit), bottom - top >= 2 * unit else { return nil }
        func dark(_ x: Int, _ y: Int) -> Bool { data[y * gray.bytesPerRow + x] < 140 }
        var left = Int(r.minX.rounded())
        if direction != 0 {
            let edge = direction > 0 ? Int(r.maxX) : left - 1
            guard
                let first = (0...unit).first(where: { gap in
                    let x = edge + gap * direction
                    return x >= 0 && x < gray.width && (top..<bottom).filter { dark(x, $0) }.count >= 3
                }), first >= max(1, unit / 10)
            else { return nil }
            left = direction > 0 ? edge + first : edge - first - unit + 1
        }
        guard left >= 0, left + unit <= gray.width else { return nil }
        // Ignore the outermost pixel when finding gaps. A sloping outline
        // sometimes runs along the edge of the final glyph.
        let pad = max(1, unit / 9)
        let xs = (left + pad)..<(left + unit - pad)
        let end = min(gray.height, Int(r.maxY) + unit * 2)
        var bands = [Range<Int>]()
        var start: Int?
        for y in top..<end {
            if xs.contains(where: { dark($0, y) }) {
                if start == nil { start = y }
            } else if let s = start {
                if let last = bands.last, y - last.lowerBound <= unit, s - last.upperBound <= unit / 3 {
                    bands[bands.count - 1] = last.lowerBound..<y
                } else {
                    bands.append(s..<y)
                }
                start = nil
            } else if y - (bands.last?.upperBound ?? Int(r.minY)) > unit * 2 / 3 {
                break
            }
        }
        // If two glyphs touch, split only near the middle at a low-ink row.
        bands = bands.flatMap { band -> [Range<Int>] in
            guard band.count * 3 >= unit * 5, band.count * 3 <= unit * 7 else { return [band] }
            let mid = band.lowerBound + band.count / 2
            let radius = max(1, unit / 7)
            let rows = (mid - radius...mid + radius).sorted { abs($0 - mid) < abs($1 - mid) }
            guard
                let cut = rows.first(where: { y in xs.filter { dark($0, y) }.count <= max(1, unit / 9) })
            else { return [band] }
            return [band.lowerBound..<cut, cut..<band.upperBound]
        }
        var cells = [CGRect]()
        for band in bands {
            guard band.count * 2 >= unit, band.count * 3 <= unit * 4 else { break }
            let cell = CGRect(x: left, y: band.lowerBound, width: unit, height: band.count)
            if let prior = cells.last {
                let pitch = (cell.midY - prior.midY) / r.width
                guard (0.72...1.4).contains(pitch) else { break }
            } else if abs(cell.minY - r.minY) > r.width * 0.42 {
                return nil
            }
            let ink = band.reduce(0) { n, y in n + xs.filter { dark($0, y) }.count }
            let density = Double(ink) / Double(xs.count * band.count)
            guard (0.09...0.65).contains(density) else { break }
            cells.append(cell)
        }
        guard (3...34).contains(cells.count), let first = cells.first, let last = cells.last else {
            return nil
        }
        return .init(box: first.union(last), cells: cells, splitInitial: false)
    }
}

extension JapaneseOCR {
    // A cropped pass may pick up a stray dakuten. Keep the original prefix
    // and accept just the extra cells if all base characters agree.
    static func extendedReading(_ original: String, _ longer: String) -> String? {
        guard longer.count > original.count else { return nil }
        func base(_ s: String) -> String {
            s.decomposedStringWithCanonicalMapping.unicodeScalars
                .filter { $0.value != 0x3099 && $0.value != 0x309A }.map(String.init).joined()
        }
        let prefix = String(longer.prefix(original.count))
        guard prefix == original || (original.count >= 4 && base(prefix) == base(original)) else {
            return nil
        }
        return original + longer.dropFirst(original.count)
    }

    static func recoverAlignedColumns(_ lines: [TextLine], in image: CGImage, area: ReadingArea)
        throws -> [TextLine]
    {
        var columns = [VerticalText.Column]()
        for line in lines
        where line.vertical && line.text.count >= 2 && line.box.height >= 2 * line.box.width {
            if columns.count == 64 { break }
            try Task.checkCancellation()
            // Try a missing head when a neighboring column begins one or two
            // character slots earlier and the rest of this column is intact.
            let r = line.box
            let pitch = r.height / CGFloat(line.text.count)
            if (0.8...1.35).contains(pitch / r.width), line.text.count <= 18,
                let neighbor = lines.first(where: {
                    let gap = (r.minY - $0.box.minY) / pitch
                    return (0.7...2.6).contains(gap) && abs(r.midX - $0.box.midX) > r.width
                        && Layout.neighbors(line, $0) && !area.hasDivider(line, $0)
                })
            {
                let missing = Int(((r.minY - neighbor.box.minY) / pitch).rounded())
                let heads = area.regularCells(
                    x: r.midX, y: neighbor.box.minY, pitch: (r.minY - neighbor.box.minY) / CGFloat(missing),
                    count: missing)
                if heads.count == missing, let head = heads.first {
                    let body = (0..<line.text.count).map { i in
                        CGRect(x: r.minX, y: r.minY + CGFloat(i) * pitch, width: r.width, height: pitch)
                    }
                    let box = r.union(head)
                    if !lines.contains(where: {
                        $0.box.intersection(box).width > r.width * 0.5 && $0.box.minY < r.minY - pitch * 0.5
                    }) {
                        columns.append(.init(box: box, cells: heads + body, splitInitial: false))
                    }
                }
            }
            if columns.count >= 64 { break }
            for direction in [1, -1, 0] {
                guard let column = area.alignedColumn(beside: line, direction: direction) else { continue }
                let box = column.box
                if direction == 0 {
                    guard box.maxY > line.box.maxY + line.box.width * 0.45,
                        column.cells.count > line.text.count
                    else { continue }
                } else {
                    let probe = TextLine(text: "", box: box, vertical: true)
                    guard Layout.neighbors(line, probe), !area.hasDivider(line, probe),
                        !lines.contains(where: { $0.box.intersection(box).width > box.width * 0.3 })
                    else { continue }
                }
                columns.append(column)
                if columns.count == 64 { break }
            }
        }
        var result = lines
        for candidate in try VerticalText.recognize(columns: columns, in: image) {
            guard area.includes(candidate),
                let column = columns.first(where: { $0.box == candidate.box }),
                candidate.text.count == column.cells.count,
                candidate.text.range(of: "^[ぁ-ヺ一-龯々ー]+[！？]?$", options: .regularExpression) != nil
            else { continue }
            let box = candidate.box
            if let i = result.firstIndex(where: { $0.box.intersection(box).width > box.width * 0.3 }) {
                let old = result[i]
                if old.vertical, candidate.text.count > old.text.count, candidate.text.hasSuffix(old.text),
                    box.minY < old.box.minY - box.width * 0.5, abs(box.maxY - old.box.maxY) < 1
                {
                    result[i] = candidate
                } else if old.vertical, abs(old.box.minY - box.minY) < box.width * 0.42,
                    box.maxY > old.box.maxY + box.width * 0.45,
                    let extended = extendedReading(old.text, candidate.text)
                {
                    result[i] = TextLine(text: extended, box: old.box.union(box), vertical: true)
                }
            } else {
                result.append(candidate)
            }
        }
        return result
    }
}
