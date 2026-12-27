import CoreGraphics
import Foundation

extension JapaneseOCR {
    /// A narrow body column may have ruby fused to its right edge. Try
    /// shifting the cut, never the output box, and vote once per cut.
    private struct GridProbe {
        let indices: [Int]
        let rect: CGRect
        let count: Int
        let width: CGFloat
    }

    static func gridReading(_ old: String, trials raw: [String], cells: Int, known: Set<String> = []) -> String?
    {
        let trials = raw.map {
            $0.trimmingCharacters(in: CharacterSet(charactersIn: "™")).replacingOccurrences(
                of: "(?<=[ァ-ヺ])｜(?=[ァ-ヺ])", with: "ー", options: .regularExpression)
        }
        // A previous honorific can disambiguate a truncated head only if a
        // fresh visual reading supports the complete name and the suffix.
        if let end = old.firstIndex(of: "様"), old.distance(from: old.startIndex, to: end) >= 2 {
            let matches = known.filter { $0.hasSuffix(old[..<end]) }
            if matches.count == 1, let name = matches.first {
                let full = name + old[end...]
                if full.count == cells, trials.contains(String(full)), !trials.contains(old) {
                    return String(full)
                }
            }
        }
        let votes = Dictionary(
            grouping: trials.filter {
                $0.count == cells && $0.range(of: "^[ぁ-ヺ一-龯々ー]+[！？]?$", options: .regularExpression) != nil
            }, by: { $0 })
        guard let (new, group) = votes.first(where: { $0.value.count >= 2 }),
            group.count * 2 > trials.count, new != old, !trials.contains(old)
        else { return nil }
        if old.isEmpty && cells == 2 {
            return new.range(of: "^[一-龯]{2}$", options: .regularExpression) != nil ? new : nil
        }
        if old.isEmpty { return new.contains(where: { ("ぁ"..."ヺ").contains($0) }) ? new : nil }
        let plain = old.filter { $0.isLetter || "！？".contains($0) }
        guard plain.count >= 3, !old.contains("…"), !old.contains("、") || (new == plain && old.contains("、・")),
            !old.contains(where: { $0.isNumber })
        else { return nil }
        if new.count > plain.count, new.count <= plain.count + 3,
            new.hasSuffix(plain) || new.hasPrefix(plain)
                || (new.hasPrefix(plain.prefix(2)) && new.hasSuffix(plain.suffix(2))
                    && plain.difference(from: new).insertions.isEmpty)
        {
            return new
        }
        if group.count == 3 {
            if new.count == plain.count, new.count >= 5, new.dropLast(2) == plain.dropLast(2),
                plain.range(of: "[ぁ-ん]{2}$", options: .regularExpression) != nil,
                new.range(of: "[一-龯][はがをにの]$", options: .regularExpression) != nil
            {
                return new
            }
            if new.count == plain.count + 1, plain.hasPrefix("や"), new.hasPrefix("じゃ"),
                new.dropFirst(2).dropLast() == plain.dropFirst().dropLast(), plain.count >= 5
            {
                return new
            }
            if new.count == plain.count, new.count >= 5, new.prefix(3) == plain.prefix(3),
                new.last == plain.last,
                let a = new.dropLast().last, let b = plain.dropLast().last, ("一"..."龯").contains(a),
                ("ぁ"..."ん").contains(b)
            {
                return new
            }
        }
        if new == plain { return new }
        if plain.replacingOccurrences(of: "つ", with: "っ") == new { return new }
        if new.count == plain.count, new.count >= 6, new.dropFirst(2) == plain.dropFirst(2),
            new.range(of: "^[ァ-ヺ]{2}[はがのを]", options: .regularExpression) != nil,
            plain.range(of: "^[ぁ-んァ-ヺ]{2}", options: .regularExpression) != nil
        {
            return new
        }
        // A split two-stroke vowel is sometimes read as two kana.
        // Require all three shifted grids to agree on the missing boundary.
        if group.count == 3, plain.count == new.count + 1, plain.contains("いつ"),
            plain.replacingOccurrences(of: "いつ", with: "う") == new,
            plain.first == new.first, plain.last == new.last
        {
            return new
        }
        if plain.count == new.count + 1, new.count >= 5,
            new.prefix(2) == plain.prefix(2), new.suffix(2) == plain.suffix(2),
            plain.difference(from: new).removals.isEmpty
        {
            return new
        }
        return nil
    }

    static func isRuby(_ line: TextLine, among lines: [TextLine]) -> Bool {
        let r = line.box
        if line.vertical, r.width <= 18, line.text.range(of: "^•[一-龯]$", options: .regularExpression) != nil {
            return lines.contains { body in
                body.vertical && abs(r.minX - body.box.maxX) < r.width * 0.3
                    && r.height < body.box.height * 0.26 && r.minY > body.box.minY && r.maxY < body.box.maxY
                    && body.text.range(of: "[一-龯]", options: .regularExpression) != nil
            }
        }
        guard line.vertical, r.width > 0,
            line.text.range(of: "^[ぁ-んァ-ヺー]{2,}$", options: .regularExpression) != nil
        else { return false }
        let pitch = r.height / CGFloat(line.text.count)
        return lines.contains { body in
            let q = body.box
            guard body.vertical, q.width >= r.width * 1.65,
                body.text.range(of: "[一-龯A-Za-zＡ-Ｚａ-ｚ]", options: .regularExpression) != nil
            else { return false }
            // Long readings can run the full height of a kanji compound.
            // Compare glyph pitches, allowing for overlap from loose OCR boxes.
            let main = q.height / CGFloat(body.text.count)
            let gap = r.minX - q.maxX
            return (0.7...1.75).contains(pitch / r.width) && pitch <= main * 0.65
                && (-0.55 * r.width...0.42 * min(q.width, main)).contains(gap)
                && r.minY >= q.minY - pitch * 0.6 && r.maxY <= q.maxY + pitch * 0.6
        }
    }

    static func checkPrint(_ input: [TextLine], in image: CGImage, area: ReadingArea, known: Set<String>) throws
        -> [TextLine]
    {
        let lines = input.filter { !isRuby($0, among: input) }
        let ids = lines.indices.filter {
            lines[$0].vertical && lines[$0].box.width >= 12 && lines[$0].text.count >= 2
        }
        var probes = [GridProbe]()
        func probe(_ indices: [Int], _ r: CGRect, _ count: Int, _ width: CGFloat) {
            guard (3...18).contains(count) || (count == 2 && indices.isEmpty), width >= 12,
                r.height / CGFloat(count) > width * 0.78,
                r.height / CGFloat(count) < width * 1.45, probes.count < 48,
                CGRect(origin: .zero, size: area.size).contains(r.insetBy(dx: -2, dy: 0))
            else { return }
            guard !probes.contains(where: { $0.rect == r && $0.count == count && $0.width == width }) else {
                return
            }
            probes.append(.init(indices: indices, rect: r, count: count, width: width))
        }
        for i in ids.prefix(80) {
            let a = lines[i]
            let r = a.box
            let pitch = r.height / CGFloat(a.text.count)
            for j in ids where i != j {
                let b = lines[j]
                let q = b.box
                let gap = (q.minY - r.maxY) / r.width
                if abs(r.midX - q.midX) < r.width * 0.31, (-0.35...1.4).contains(gap),
                    gap > 0.63 || !area.hasDivider(a, b)
                {
                    let n = a.text.filter(\.isLetter).count + b.text.filter(\.isLetter).count
                    let box = r.union(q)
                    probe([i, j], box, n + (gap > 0.63 ? 1 : 0), min(r.width, q.width))
                    if n >= 5, abs(gap) < 0.4,
                        b.text.range(of: "[ァ-ヺー]{3}$", options: .regularExpression) != nil
                    {
                        let extended = CGRect(
                            x: box.minX, y: box.minY, width: box.width,
                            height: box.height * (1 + 1 / CGFloat(n)) + 4)
                        probe([i, j], extended, n + 1, box.width)
                    }
                }
                let neighborPitch = q.height / CGFloat(b.text.count)
                if b.text.count >= 5, abs(r.midX - q.midX) < 1.9 * r.width,
                    abs(r.midX - q.midX) > 0.85 * r.width,
                    (0.65...3.6).contains((r.minY - q.minY) / neighborPitch), !area.hasDivider(a, b)
                {
                    let box = CGRect(x: r.minX, y: q.minY, width: r.width, height: r.maxY - q.minY)
                    probe([i], box, Int((box.height / neighborPitch).rounded()), min(r.width, q.width))
                }
                guard q.minX > r.maxX, abs(q.minY - r.minY) < r.width * 0.45,
                    (1.25...1.85).contains((q.midX - r.midX) / r.width), !area.hasDivider(a, b)
                else { continue }
                // Use the narrower neighbor's pitch to separate the ruby.
                if q.width > r.width * 1.18, q.width < r.width * 1.8 {
                    probe([j], q, Int((q.height / pitch).rounded()), r.width)
                    probe([j], q, b.text.count, r.width)
                }
            }
            if a.text.count >= 4, (0.70...0.92).contains(pitch / r.width) {
                probe([i], r, a.text.count, round(pitch * 0.94))
            }
            if a.text.count >= 5, pitch / r.width < 0.7 || a.text.contains("・") {
                let n = a.text.filter(\.isLetter).count
                if n >= 5 {
                    let width = round(r.height / CGFloat(n) * 0.98)
                    probe([i], r, n, width)
                    if a.text.contains("・") {
                        let ext = CGRect(
                            x: r.minX, y: r.minY, width: r.width, height: r.height * (1 + 1 / CGFloat(n)))
                        probe([i], ext, n + 1, width)
                    }
                    if a.text.contains("っ") { probe([i], r, n - 1, round(r.height / CGFloat(n - 1) * 0.98)) }
                }
            }
            if a.text.contains("いつ"), a.text.count >= 4, pitch / r.width < 0.9 {
                probe([i], r, a.text.count - 1, r.width)
            }
            if r.width >= 14, a.text.count >= 3 {
                for j in ids where lines[j].box.midX > r.midX {
                    let b = lines[j]
                    let q = b.box
                    let distance = (q.midX - r.midX) / r.width
                    guard (2.5...3.45).contains(distance), abs(q.minY - r.minY) < pitch * 0.35,
                        abs(r.width - q.width) < r.width * 0.19, abs(q.height - r.height) < pitch * 2
                    else { continue }
                    let mid = r.offsetBy(dx: (q.midX - r.midX) * 0.5, dy: 0)
                    guard !lines.contains(where: { $0.box.intersection(mid).width > r.width * 0.25 }) else {
                        continue
                    }
                    let candidate = TextLine(text: "", box: mid, vertical: true)
                    if Layout.neighbors(a, candidate), Layout.neighbors(b, candidate),
                        !area.hasDivider(a, candidate), !area.hasDivider(b, candidate)
                    {
                        if a.text.count >= 4 { probe([], mid, a.text.count, r.width) }
                        if r.width <= 20 && b.text.count >= 3 {
                            let short = CGRect(x: mid.minX, y: mid.minY, width: r.width, height: 2 * pitch)
                            probe([], short, 2, r.width)
                        }
                    }
                }
            }
            // A large stagger at the top may hide several glyphs before
            // a surviving suffix. Check alignment against the next column.
            if let other = ids.map({ lines[$0] }).filter({
                let dx = abs($0.box.midX - r.midX)
                return dx > r.width * 0.82 && dx < r.width * 1.9 && abs($0.box.width - r.width) < r.width * 0.4
                    && (0.68...3.7).contains((r.minY - $0.box.minY) / pitch) && !area.hasDivider(a, $0)
            }).min(by: { $0.box.minY < $1.box.minY }) {
                let height = r.maxY - other.box.minY
                let count = Int((height / pitch).rounded())
                let rect = CGRect(x: r.minX, y: other.box.minY, width: r.width, height: height)
                if !lines.indices.contains(where: {
                    $0 != i && lines[$0].box.intersection(rect).width > r.width * 0.5
                }) {
                    probe([i], rect, count, min(r.width, round(height / CGFloat(count) * 0.94)))
                }
            }
        }
        var proposals = [(GridProbe, String)]()
        var result = lines
        var consumed = Set<Int>()
        for start in stride(from: 0, to: probes.count, by: 12) {
            try Task.checkCancellation()
            let batch = Array(probes[start...].prefix(12))
            var tiles = [VerticalText.Column]()
            for p in batch {
                for dx in [-2, 0, 2] {
                    let h = p.rect.height / CGFloat(p.count)
                    let cells = (0..<p.count).map {
                        CGRect(
                            x: p.rect.minX + CGFloat(dx), y: p.rect.minY + CGFloat($0) * h, width: p.width,
                            height: h)
                    }
                    tiles.append(.init(box: cells.first!.union(cells.last!), cells: cells, splitInitial: false))
                }
            }
            let recognized = try VerticalText.recognize(columns: tiles, in: image)
            for (k, p) in batch.enumerated() {
                let boxes = tiles[(3 * k)...(3 * k + 2)].map(\.box)
                let trials = boxes.compactMap { box in recognized.first(where: { $0.box == box })?.text }
                let old = p.indices.map { lines[$0].text }.joined()
                guard let text = gridReading(old, trials: trials, cells: p.count, known: known) else {
                    continue
                }
                proposals.append((p, text))
            }
        }
        // Changing which glyphs Vision sees on each sheet can alter its
        // recognition. Rank validated readings only after all sheets finish.
        for (p, text) in proposals.sorted(by: { $0.0.count > $1.0.count })
        where consumed.isDisjoint(with: p.indices) {
            let candidate = TextLine(text: text, box: p.rect, vertical: true, glyphsAligned: true)
            guard area.includes(candidate),
                !result.enumerated().contains(where: { i, l in
                    !p.indices.contains(i) && l.box.intersection(p.rect).width > p.width * 0.55
                        && l.box.intersection(p.rect).height > p.width * 0.6
                })
            else { continue }
            consumed.formUnion(p.indices)
            result.append(candidate)
        }
        var cropped = result.enumerated().compactMap { consumed.contains($0.offset) ? nil : $0.element }
        var budget = 5
        for i in cropped.indices where cropped[i].vertical && budget > 0 {
            let line = cropped[i]
            guard line.box.width <= 28, line.box.height <= 240, line.text.count >= 4,
                line.text.range(of: "[ぁ-ん][ー｜][ァ-ヺ]", options: .regularExpression) != nil,
                let tile = image.cropping(to: line.box.integral.insetBy(dx: -18, dy: -15))
            else { continue }
            budget -= 1
            var readings = [String]()
            for f in [0.5, 0.72, 1.33] {
                try Task.checkCancellation()
                let w = Int(CGFloat(tile.width) * f)
                let h = Int(CGFloat(tile.height) * f)
                guard
                    let c = CGContext(
                        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
                else { continue }
                c.interpolationQuality = .high
                c.draw(tile, in: CGRect(x: 0, y: 0, width: w, height: h))
                guard let img = c.makeImage() else { continue }
                if let found = try VerticalText.recognize(in: img).first(where: {
                    abs($0.box.midX - CGFloat(w) * 0.5) < line.box.width * f * 0.4
                        && $0.box.height > line.box.height * f * 0.8
                }) {
                    readings.append(found.text)
                }
            }
            let old = line.text
            if let new = readings.first, readings.count >= 2, readings.allSatisfy({ $0 == new }),
                new.count == old.count - 1, new.first == old.first, new.suffix(3) == old.suffix(3),
                new.range(of: "^[ぁ-ん]+$", options: .regularExpression) != nil
            {
                cropped[i] = TextLine(text: new, box: line.box, vertical: true)
            }
        }
        return cropped
    }
}
