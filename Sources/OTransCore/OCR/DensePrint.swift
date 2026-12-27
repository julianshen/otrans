import CoreGraphics
import Foundation

extension ReadingArea {
    // Project a few character heights across a candidate. Thin bands between
    // similarly sized bodies are usually ruby, not word boundaries.
    func denseBands(around seed: TextLine) -> [CGRect] {
        guard let gray, let p = gray.data?.assumingMemoryBound(to: UInt8.self) else { return [] }
        let r = seed.box.integral
        let unit = Int(seed.vertical ? r.width : r.height)
        guard (11...48).contains(unit), seed.text.count >= 2,
            seed.vertical ? r.height >= r.width * 2.5 : r.width >= r.height * 1.9
        else { return [] }
        let top = max(0, Int(r.minY) - unit / 4)
        let bottom = min(gray.height, top + unit * 5 / 2)
        let start = max(0, Int(r.minX) - unit * 9)
        let end = min(gray.width, Int(r.maxX) + unit * 9)
        guard bottom - top >= unit * 2, start < end else { return [] }
        func ink(_ x: Int, _ y: Int) -> Bool { p[y * gray.bytesPerRow + x] < 140 }
        var bands = [CGRect]()
        var left = start
        for x in start...end {
            if x < end {
                var hits = 0
                for y in top..<bottom where ink(x, y) {
                    hits += 1
                    if hits == 2 { break }
                }
                if hits == 2 { continue }
            }
            let xs = left..<x
            left = x + 1
            guard xs.count * 3 >= unit * 2, xs.count * 2 <= unit * 3 else { continue }
            var first: Int?
            var last = top
            let limit = min(gray.height, top + unit * 15)
            for y in top..<limit {
                if xs.contains(where: { ink($0, y) }) {
                    if first == nil { first = y }
                    last = y
                } else if y - last > (first == nil ? unit : unit * 2 / 3) {
                    break
                }
            }
            guard let y = first, y > top, last + 1 < limit, last - y + 1 >= xs.count * 2,
                abs(y - Int(r.minY)) <= unit * 2 / 3
            else { continue }
            let box = CGRect(x: xs.lowerBound, y: y, width: xs.count, height: last - y + 1)
            bands.append(box)
        }
        // Stop at a gutter, a balloon outline or a different type size.
        var runs = [[CGRect]]()
        for b in bands {
            if let a = runs.last?.last,
                abs(b.minY - a.minY) < CGFloat(unit) * 0.63,
                abs(b.width - a.width) < CGFloat(unit) * 0.39,
                b.minX - a.maxX < CGFloat(unit) * 0.95,
                !hasDivider(
                    TextLine(text: "", box: a, vertical: true), TextLine(text: "", box: b, vertical: true))
            {
                runs[runs.count - 1].append(b)
            } else {
                runs.append([b])
            }
        }
        return runs.first { run in
            run.count >= 3 && run.contains { $0.intersection(r).width > $0.width * 0.4 }
        } ?? []
    }
}

extension JapaneseOCR {
    private struct DenseColumn {
        let box: CGRect
        let cells: Int
        let bar: Bool

        func strip(_ shift: Int) -> VerticalText.Column {
            let r = box.offsetBy(dx: CGFloat(shift), dy: 0)
            let h = r.height / CGFloat(cells)
            let cuts = (0..<cells).map {
                CGRect(x: r.minX, y: r.minY + CGFloat($0) * h, width: r.width, height: h)
            }
            return .init(box: r, cells: cuts, splitInitial: false)
        }
    }

    static func denseReading(_ trials: [String], cells: Int) -> String? {
        let valid = trials.filter {
            $0.count == cells && $0.range(of: "^[ぁ-ヺ一-龯々ー]+[！？]?$", options: .regularExpression) != nil
        }
        return Dictionary(grouping: valid, by: { $0 }).first(where: { $0.value.count >= 2 })?.key
    }

    // Vision can include the ruby and gutter on both sides, producing
    // overlapping vertical boxes. A mixed Latin/numeric reading alongside
    // a readable stem is a reason to inspect the narrower body columns.
    private static func retryWidePairs(_ lines: [TextLine], image: CGImage, area: ReadingArea) throws
        -> [TextLine]
    {
        var result = lines
        var budget = 3
        for (i, a) in lines.enumerated() where a.vertical && budget > 0 {
            let r = a.box
            guard (4...12).contains(a.text.count), (24...60).contains(r.width),
                a.text.range(of: "^[ぁ-ヺ一-龯]+$", options: .regularExpression) != nil
            else { continue }
            let pitch = r.height / CGFloat(a.text.count)
            guard (0.45...0.66).contains(pitch / r.width) else { continue }
            for (j, b) in lines.enumerated() where b.vertical && budget > 0 {
                let q = b.box
                guard abs(q.minY - r.minY) < pitch * 0.3, abs(q.width - r.width) < pitch * 0.3,
                    (1.2...1.7).contains((r.midX - q.midX) / pitch), q.height < r.height,
                    b.text.contains(where: { $0.isNumber }),
                    b.text.range(of: "[A-Za-z]", options: .regularExpression) != nil,
                    !area.hasDivider(a, b)
                else { continue }
                budget -= 1
                try Task.checkCancellation()
                let n = Int(q.height / pitch)
                guard (3...10).contains(n) else { continue }
                let columns = [(r, a.text.count), (q, n)].map { box, count in
                    DenseColumn(
                        box: CGRect(
                            x: round(box.midX - pitch / 2), y: round(r.minY), width: round(pitch),
                            height: round(CGFloat(count) * pitch)), cells: count, bar: false)
                }
                let strips = columns.flatMap { c in [-1, 0, 1].map(c.strip) }
                let read = try VerticalText.recognize(columns: strips, in: image)
                func vote(_ index: Int) -> String? {
                    let trials = strips[(index * 3)...(index * 3 + 2)].compactMap { s in
                        read.first(where: { $0.box == s.box })?.text
                    }
                    if index == 1 {
                        // A paired exclamation/question can occupy one cell.
                        let compact = trials.map {
                            $0.replacingOccurrences(of: "！+？$", with: "？", options: .regularExpression)
                        }
                        if let word = denseReading(compact, cells: n), word.hasSuffix("？"),
                            trials.filter({ $0.hasSuffix("！？") }).count >= 2
                        {
                            return String(word.dropLast()) + "！？"
                        }
                    }
                    return denseReading(trials, cells: columns[index].cells)
                }
                guard let first = vote(0), first.hasSuffix(a.text.dropFirst()), let second = vote(1),
                    second.contains(where: { ("ぁ"..."ん").contains($0) && b.text.contains($0) })
                else { continue }
                let pair = zip([first, second], columns).map {
                    TextLine(text: $0, box: $1.box, vertical: true, glyphsAligned: true)
                }
                guard pair.allSatisfy(area.includes) else { continue }
                result[i] = pair[0]
                result[j] = pair[1]
                break
            }
        }
        return result
    }

    static func recoverDense(_ lines: [TextLine], in image: CGImage, area: ReadingArea) throws -> [TextLine] {
        var output = lines
        var tried = [CGRect]()
        for seed in lines.prefix(48) {
            try Task.checkCancellation()
            guard tried.count < 8,
                !tried.contains(where: { $0.contains(CGPoint(x: seed.box.midX, y: seed.box.midY)) })
            else { continue }
            let bands = area.denseBands(around: seed)
            guard bands.count >= 3, bands.count <= 10 else { continue }
            let block = bands.reduce(CGRect.null) { $0.union($1) }
            let overlapping = output.filter {
                block.intersection($0.box).width > $0.box.width * 0.6
                    && block.intersection($0.box).height > $0.box.height * 0.65
            }
            let upright = overlapping.filter(\.vertical)
            guard
                !upright.isEmpty
                    || overlapping.contains(where: {
                        $0.text.range(of: "[※*�]|[A-Za-z0-9]", options: .regularExpression) != nil
                    })
            else { continue }
            // Do not replace a complete balloon merely for a different spelling.
            guard
                overlapping.contains(where: { !$0.vertical }) || upright.count < bands.count
                    || upright.contains(where: { $0.box.width > bands[0].width * 1.6 })
            else { continue }
            tried.append(block)
            let widths = bands.map(\.width).sorted()
            let width = widths[widths.count * 5 / 6]
            let top = bands.map(\.minY).min()!
            // In tiny print side bearings take up a large fraction of a
            // cell. Estimate the local pitch from a surviving full column.
            var pitch = width * 1.08
            if width <= 15 {
                let estimates = bands.compactMap { b -> CGFloat? in
                    guard
                        let anchor = upright.first(where: {
                            abs($0.box.midX - b.midX) < width * 0.42 && abs($0.box.minY - b.minY) < width * 0.6
                                && abs($0.box.maxY - b.maxY) < width * 0.6 && $0.text.count >= 4
                        })
                    else { return nil }
                    return (b.maxY - top) / CGFloat(anchor.text.count)
                }.filter { (1.08...1.55).contains($0 / width) }.sorted()
                guard !estimates.isEmpty else { continue }
                pitch = estimates[estimates.count / 2]
            }
            let columns = bands.compactMap { b -> DenseColumn? in
                let bar = area.vowelBars(in: b).last.flatMap {
                    $0.height > width * 1.4 && b.maxY - $0.maxY < 3 ? $0 : nil
                }
                let height = (bar?.minY ?? b.maxY) - top
                let n = Int((height / pitch).rounded())
                guard (3...14).contains(n), abs(height / CGFloat(n) - pitch) < pitch * 0.16 else { return nil }
                let r = CGRect(
                    x: b.midX - max(width, b.width) / 2, y: top, width: max(width, b.width), height: height
                ).integral
                return DenseColumn(box: r, cells: n, bar: bar != nil)
            }
            guard columns.count == bands.count else { continue }
            let strips = columns.flatMap { c in [-1, 0, 1].map(c.strip) }
            let read = try VerticalText.recognize(columns: strips, in: image)
            var replacements = [TextLine]()
            for (i, c) in columns.enumerated() {
                let trials = strips[(3 * i)...(3 * i + 2)].compactMap { s in
                    read.first(where: { $0.box == s.box })?.text
                }
                let old = upright.first {
                    abs($0.box.midX - c.box.midX) < width * 0.4 && $0.box.width < width * 1.45
                        && abs($0.box.minY - c.box.minY) < width * 0.6
                        && abs($0.box.maxY - c.box.maxY) < width * 0.6
                }
                if let old, old.text.count >= c.cells - 1, !c.bar {
                    if let word = denseReading(trials, cells: c.cells),
                        old.text == word + "・" || old.text == word + "："
                    {
                        replacements.append(
                            TextLine(text: word, box: c.box, vertical: true, glyphsAligned: true))
                        continue
                    }
                    replacements.append(old)
                    continue
                }
                guard let word = denseReading(trials, cells: c.cells) else { continue }
                replacements.append(
                    TextLine(
                        text: word + (c.bar ? "ー" : ""), box: bands[i].union(c.box), vertical: true,
                        glyphsAligned: true))
            }
            guard replacements.count == bands.count,
                replacements.filter({ $0.text.range(of: "[ぁ-ヺ]", options: .regularExpression) != nil }).count
                    >= 2,
                replacements.allSatisfy(area.includes)
            else { continue }
            output.removeAll { l in overlapping.contains { $0.box == l.box } }
            output += replacements
        }
        return try retryWidePairs(output, image: image, area: area)
    }
}
