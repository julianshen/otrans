import CoreGraphics
import Foundation

extension ReadingArea {
    /// Isolated narrow strokes on the centre line become horizontal vowel
    /// marks when Japanese is reflowed. A hook or a separate dot is not a bar.
    func vowelBars(in box: CGRect) -> [CGRect] {
        guard let gray, let p = gray.data?.assumingMemoryBound(to: UInt8.self) else { return [] }
        let b = box.integral.intersection(CGRect(origin: .zero, size: size))
        guard b.width >= 9, b.height >= b.width * 1.5 else { return [] }
        var bars = [CGRect]()
        var run = CGRect.null
        for y in Int(b.minY)...Int(b.maxY) {
            var row = CGRect.null
            if y < Int(b.maxY) {
                for x in Int(b.minX)..<Int(b.maxX) where p[y * gray.bytesPerRow + x] < 145 {
                    row = row.union(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
            if !row.isNull {
                run = run.union(row)
            } else if !run.isNull {
                // The stem of an exclamation mark has a small detached dot.
                let dotEnd = min(Int(b.maxY), y + max(4, Int(b.width * 0.52)))
                var next = CGRect.null
                for row in y..<dotEnd {
                    if !next.isNull && CGFloat(row) > next.maxY { break }
                    for x in Int(b.minX)..<Int(b.maxX) where p[row * gray.bytesPerRow + x] < 145 {
                        next = next.union(CGRect(x: x, y: row, width: 1, height: 1))
                    }
                }
                let dotted =
                    !next.isNull && next.width <= max(3, b.width * 0.30) && next.height <= b.width * 0.32
                    && abs(next.midX - run.midX) < b.width * 0.22
                if !dotted, run.height >= b.width * 0.58, run.height <= b.width * 3.4,
                    run.width <= max(3, b.width * 0.24), run.height >= 3 * run.width,
                    abs(run.midX - b.midX) <= b.width * 0.20
                {
                    bars.append(run)
                }
                run = .null
            }
        }
        return bars
    }

    // The head of a kana may split off as a bullet. A three-cell
    // reading still needs a narrow, centered stroke in the middle cell.
    func centralStroke(_ r: CGRect) -> Bool {
        guard let gray, let p = gray.data?.assumingMemoryBound(to: UInt8.self),
            r.width >= 12, r.height / r.width >= 2.7, r.height / r.width < 4.1,
            CGRect(origin: .zero, size: size).contains(r)
        else { return false }
        let y0 = Int(r.minY + r.height * 0.38)
        let y1 = Int(r.minY + r.height * 0.62)
        var hits = 0
        for y in y0..<y1 {
            let ink = (Int(r.minX)..<Int(r.maxX)).filter { p[y * gray.bytesPerRow + $0] < 145 }
            guard let first = ink.first, let last = ink.last else { continue }
            if abs(CGFloat(first + last) / 2 - r.midX) < r.width * 0.17
                && CGFloat(last - first + 1) < r.width * 0.33
            {
                hits += 1
            }
        }
        return hits * 5 >= (y1 - y0) * 4
    }

    // A compact cluster to the right of a full-height body may be furigana.
    // Leave an adjacent normal-size column and isolated kanji strokes alone.
    func withoutRuby(_ line: TextLine) -> VerticalText.Column? {
        let r = line.box.integral.intersection(CGRect(origin: .zero, size: size))
        guard let gray, let p = gray.data?.assumingMemoryBound(to: UInt8.self), r.width >= 16,
            r.height >= r.width * 2.2, line.text.count >= 3
        else { return nil }
        let xs = Int(r.minX)..<Int(r.maxX)
        let ys = Int(r.minY)..<Int(r.maxY)
        let counts = xs.map { x in ys.reduce(0) { $0 + (p[$1 * gray.bytesPerRow + x] < 145 ? 1 : 0) } }
        let maxTail = max(2, ys.count / 15)
        guard let last = counts.lastIndex(where: { $0 > maxTail }), last + 1 >= xs.count / 2,
            last + 1 <= xs.count * 3 / 4
        else { return nil }
        let tail = counts.dropFirst(last + 1)
        guard tail.prefix(2).allSatisfy({ $0 <= max(1, maxTail / 3) }),
            tail.filter({ $0 > 0 }).count >= 3, tail.reduce(0, +) >= max(6, xs.count / 3)
        else { return nil }
        let guide = TextLine(
            text: line.text,
            box: CGRect(
                x: r.minX, y: r.minY, width: CGFloat(last + 2 + max(1, xs.count / 12)), height: r.height),
            vertical: true)
        guard let column = alignedColumn(beside: guide, direction: 0),
            column.box.height >= r.height * 0.82
        else { return nil }
        // The padded guide allows a pause before the annotated word. Only
        // feed body pixels to Vision, leaving out the smaller companion type.
        let cells = column.cells.map {
            CGRect(x: $0.minX, y: $0.minY, width: CGFloat(last + 2), height: $0.height)
        }
        return .init(box: column.box, cells: cells, splitInitial: false)
    }
}

extension JapaneseOCR {
    static func refineVertical(_ lines: [TextLine], area: ReadingArea, image: CGImage) throws -> [TextLine] {
        var result = lines.filter {
            !area.isGridFragment($0) && !area.isBoxRow($0) && !area.impossibleDate($0)
        }
        var probes = [VerticalText.Column]()
        var indices = [Int]()
        for i in result.indices where result[i].vertical {
            try Task.checkCancellation()
            let line = area.restoreMarks(result[i])
            result[i] = line
            if probes.count < 48, let column = area.withoutRuby(line) {
                probes.append(column)
                indices.append(i)
                continue
            }
            if line.text.range(of: "^•[ぁ-ヺ]1[ぁ-ヺ]$", options: .regularExpression) != nil,
                area.centralStroke(line.box)
            {
                result[i] = TextLine(
                    text: String(line.text.dropFirst()).replacingOccurrences(of: "1", with: "ー"), box: line.box,
                    vertical: true)
                continue
            }
            var bars = area.vowelBars(in: line.box)
            if bars.isEmpty, line.text.contains("1"), line.box.width <= 30 {
                bars = area.vowelBars(in: line.box.insetBy(dx: -2, dy: 0))
            }
            // Vision can add a space before detached punctuation.
            let letters = Array(
                line.text.replacingOccurrences(
                    of: "(?<=1) +(?=[！？])|(?<=[ァ-ヺ]) +(?=1$)", with: "", options: .regularExpression))
            guard !bars.isEmpty, letters.count >= 2 else { continue }
            var revised = letters
            for bar in bars.reversed() {
                let fraction = (bar.midY - line.box.minY) / line.box.height
                // A sustained note can span two or three character cells.
                let anchor = min(bar.midY, bar.minY + line.box.width / 2)
                let location = (anchor - line.box.minY) / line.box.height
                let index = max(0, min(letters.count - 1, Int(location * CGFloat(letters.count))))
                if "1I｜！!".contains(letters[index]), index > 0,
                    String(letters[index - 1]).range(of: "[ぁ-ヺ]", options: .regularExpression) != nil,
                    !letters.contains(where: { $0.isNumber && $0 != "1" }),
                    letters[index] != "1" || index + 1 == letters.count || "！？…".contains(letters[index + 1])
                        || ("ぁ"..."ヺ").contains(letters[index + 1])
                {
                    revised[index] = "ー"
                } else if letters.count >= 2, !letters.contains("ー"),
                    line.box.height > (CGFloat(letters.count) + 0.45) * line.box.width,
                    line.box.height < (CGFloat(letters.count) + 1) * 1.35 * line.box.width
                {
                    let pos = Int(fraction * CGFloat(letters.count + 1))
                    if revised.count == letters.count, pos > 0, pos < letters.count,
                        ("ァ"..."ヺ").contains(letters[pos - 1]),
                        ("ァ"..."ヺ").contains(letters[pos]) || "ぁぃぅぇぉ".contains(letters[pos])
                            || (pos == letters.count - 1 && letters[pos] == "い")
                    {
                        revised.insert("ー", at: pos)
                    }
                }
            }
            result[i] = TextLine(text: String(revised), box: line.box, vertical: true)
            // A leading bar is also a clue that the preceding kana was lost
            // in the larger gap separating it from the following glyphs.
            if let bar = bars.first, bar.minY - line.box.minY < line.box.width * 0.35,
                "1I｜ー".contains(letters[0]), ("ァ"..."ヺ").contains(letters[1]),
                probes.count < 48,
                let neighbor = lines.first(where: {
                    let offset = (line.box.minY - $0.box.minY) / line.box.width
                    return (0.8...1.45).contains(offset) && Layout.neighbors(line, $0)
                        && abs(line.box.midX - $0.box.midX) > line.box.width && !area.hasDivider(line, $0)
                })
            {
                let pitch = line.box.height / CGFloat(letters.count)
                let head = CGRect(
                    x: line.box.minX, y: neighbor.box.minY, width: line.box.width,
                    height: line.box.minY - neighbor.box.minY)
                guard
                    !lines.contains(where: {
                        $0.box.intersection(head).width > head.width * 0.4
                            && $0.box.intersection(head).height > head.height * 0.3
                    })
                else { continue }
                let body = letters.indices.map {
                    CGRect(
                        x: line.box.minX, y: line.box.minY + CGFloat($0) * pitch, width: line.box.width,
                        height: pitch)
                }
                probes.append(.init(box: line.box.union(head), cells: [head] + body, splitInitial: false))
                indices.append(i)
            }
        }
        for candidate in try VerticalText.recognize(columns: probes, in: image) {
            guard let n = probes.firstIndex(where: { $0.box == candidate.box }) else { continue }
            let old = result[indices[n]]
            if candidate.box.minY < old.box.minY - old.box.width * 0.5 {
                guard let first = candidate.text.first, ("ァ"..."ヺ").contains(first),
                    candidate.text.hasSuffix(old.text.dropFirst()), candidate.text.count == old.text.count + 1
                else { continue }
                result[indices[n]] = TextLine(
                    text: String(first) + "ー" + old.text.dropFirst(), box: candidate.box, vertical: true)
            } else if candidate.text.count == probes[n].cells.count,
                candidate.text.prefix(2) == old.text.prefix(2),
                candidate.text.range(of: "^[ぁ-ヺ一-龯々ー]+$", options: .regularExpression) != nil
            {
                result[indices[n]] = TextLine(text: candidate.text, box: old.box, vertical: true)
            }
        }
        return result
    }
}
