import CoreGraphics
import Foundation

extension ReadingArea {
    struct Reply {
        let inverted: Bool
        let cells: [CGRect]
        let prefix: String
        let suffix: String
        let box: CGRect
        enum Mode { case replace, extend, append }
        var mode: Mode = .replace
        var wave: String?
    }

    /// Split small ellipsis dots from short answers. Use the local background
    /// polarity, since a single panel can contain both black and white balloons.
    func reply(_ line: TextLine, mode: Reply.Mode = .replace) -> Reply? {
        let box = line.box.integral
        let u = box.width
        guard line.vertical, (10...52).contains(u), (2...7).contains(box.height / u), line.text.count <= 8,
            CGRect(origin: .zero, size: size).contains(box), let gray,
            let p = gray.data?.assumingMemoryBound(to: UInt8.self)
        else { return nil }
        let xs = Int(box.minX)..<Int(box.maxX)
        let ys = Int(box.minY)..<Int(box.maxY)
        var low = 0
        for y in ys { for x in xs where p[y * gray.bytesPerRow + x] < 105 { low += 1 } }
        let inverted = low * 2 > xs.count * ys.count
        let left = max(0, Int(box.minX) - (inverted ? 1 : 0))
        let right = min(gray.width, Int(box.maxX) + (inverted ? max(2, xs.count / 5) : 0))
        var runs = [CGRect]()
        var active = CGRect.null
        for y in ys.lowerBound..<min(gray.height, ys.upperBound + Int(u)) {
            var row = CGRect.null
            for x in left..<right {
                let value = p[y * gray.bytesPerRow + x]
                if inverted ? value > 124 : value < 142 {
                    row = row.union(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
            if !row.isNull {
                active = active.union(row)
            } else if !active.isNull {
                runs.append(active)
                active = .null
            }
        }
        func small(_ r: CGRect) -> Bool {
            r.width <= u * 0.31 && r.height <= u * 0.31 && abs(r.midX - box.midX) < u * 0.24
        }
        guard runs.count >= 4,
            let index = (0...runs.count - 3).first(where: { i in
                let a = runs[i]
                let b = runs[i + 1]
                let c = runs[i + 2]
                return small(a) && small(b) && small(c) && c.midY < box.maxY
                    && (0.5...1.35).contains((c.midY - a.midY) / u)
                    && abs(2 * b.midY - a.midY - c.midY) < u * 0.15 && abs(a.midX - c.midX) < u * 0.13
            })
        else { return nil }
        let before = index == 0
        // A tall, thin wavy line followed by ellipsis dots is a sustained
        // vowel. A real kana is typically wider and has denser strokes.
        if mode == .replace, !before, !inverted,
            let match = line.text.range(of: "(?<=[あいうえおぁぃぅぇぉ])[くし](?=[…：・.]+$)", options: .regularExpression)
        {
            let wave = runs[index - 1]
            if wave.width <= u * 0.40, wave.height >= u * 0.72, abs(wave.midX - box.midX) < u * 0.2,
                (Int(wave.minY)..<Int(wave.maxY)).allSatisfy({ y in
                    xs.filter { p[y * gray.bytesPerRow + $0] < 142 }.count <= max(3, xs.count / 5)
                })
            {
                var text = line.text
                text.replaceSubrange(match, with: "〜")
                return Reply(inverted: false, cells: [], prefix: "", suffix: "", box: box, wave: text)
            }
        }
        // For ordinary text only retry a suspicious prefix. Avoid overriding
        // a known ellipsis and a legible sentence with a weaker observation.
        guard inverted || mode != .replace || (before && !line.text.hasPrefix("…")) else { return nil }
        if mode == .append && (before || inverted) { return nil }
        var body = before ? Array(runs.dropFirst(3).filter { $0.midY < box.maxY }) : Array(runs.prefix(index))
        if mode == .extend {
            guard before, !inverted, body.count >= 5, body.suffix(3).allSatisfy(small) else { return nil }
            body.removeLast(3)
        }
        guard let first = body.first, let last = body.last else { return nil }
        let h = last.maxY - first.minY
        let count = Int((h / u).rounded())
        guard (1...4).contains(count), h >= 0.65 * u else { return nil }
        let pitch = h / CGFloat(count)
        let cells = (0..<count).map { i in
            CGRect(
                x: CGFloat(left), y: first.minY + CGFloat(i) * pitch, width: CGFloat(right - left),
                height: pitch
            ).integral
        }
        var bounds = box.union(cells[0]).union(cells[count - 1])
        var suffix = before && mode != .extend ? "" : "…"
        if !before, index + 4 < runs.count {
            let stem = runs[index + 3]
            let dot = runs[index + 4]
            if stem.width < u * 0.61, stem.height > u * 0.38, stem.height < u, small(dot),
                dot.minY - stem.maxY < u * 0.3, abs(dot.midX - stem.midX) < u * 0.24,
                stem.minY - runs[index + 2].maxY < u * 0.6
            {
                suffix += stem.width > u * 0.31 ? "？" : "！"
                bounds = bounds.union(dot)
            }
        }
        if mode == .append {
            guard cells.count == 1, suffix.count == 2, first.width > u * 0.45,
                first.minY - box.minY < u * 0.45
            else { return nil }
            bounds = cells[0].union(runs[index + 4])
        }
        return Reply(
            inverted: inverted, cells: cells, prefix: before ? "…" : "", suffix: suffix, box: bounds,
            mode: mode)
    }
}

extension JapaneseOCR {
    static func rereadReplies(_ lines: [TextLine], image: CGImage, area: ReadingArea) throws -> [TextLine] {
        var result = lines
        var jobs = [(Int, ReadingArea.Reply)]()
        for i in lines.indices where lines[i].vertical && jobs.count < 24 {
            let l = lines[i]
            let b = l.box
            if let reply = area.reply(l) {
                if let wave = reply.wave {
                    result[i] = TextLine(text: wave, box: b, vertical: true)
                } else {
                    jobs.append((i, reply))
                }
                continue
            }
            let u = b.width
            guard (10...35).contains(u) else { continue }
            // A short fragment below the first glyph of its neighbour
            // may be the tail of a column bounded by two ellipses.
            if l.text.count <= 4,
                let other = lines.first(where: {
                    $0.vertical && $0.box.minY < b.minY - u * 1.5 && abs(b.midX - $0.box.midX) > u
                        && Layout.neighbors(l, $0) && !area.hasDivider(l, $0)
                })
            {
                // Limit the search to the four missing cells plus a pause.
                let w = max(other.box.width, u, min(b.height / 2, u * 1.25))
                let y = max(other.box.minY - w * 1.2, b.minY - w * 4.5)
                let region = CGRect(x: b.midX - w / 2, y: y, width: w, height: b.maxY - y)
                let probe = TextLine(text: "", box: region, vertical: true)
                if !lines.indices.contains(where: {
                    $0 != i && lines[$0].box.intersection(region).width > w * 0.5
                }),
                    let reply = area.reply(probe, mode: .extend)
                {
                    jobs.append((i, reply))
                    continue
                }
            }
            // A lone final kana followed by …？ may sit outside the OCR
            // rectangle. Require an empty neighbour slot and the punctuation.
            if l.text.count >= 3, l.text.last?.isLetter == true {
                let region = CGRect(x: b.minX - u * 1.25, y: b.minY - u * 0.14, width: u, height: u * 3.6)
                let probe = TextLine(text: "", box: region, vertical: true)
                if !lines.contains(where: { $0.box.intersects(region) }), !area.hasDivider(l, probe),
                    let reply = area.reply(probe, mode: .append)
                {
                    jobs.append((i, reply))
                }
            }
        }
        guard !jobs.isEmpty else { return result }
        // Multiple slightly shifted samples help Vision detect a short
        // standalone strip. Don't accept an isolated guess.
        let h = max(768, jobs.count * 84 * 3 + 32)
        guard
            let c = CGContext(
                data: nil, width: 768, height: h, bitsPerComponent: 8, bytesPerRow: 768,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0),
            let ptr = c.data?.assumingMemoryBound(to: UInt8.self)
        else { return lines }
        c.setFillColor(gray: 1, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: 768, height: h))
        for (index, (_, job)) in jobs.enumerated() {
            for pass in 0..<3 {
                let row = index * 3 + pass
                // Vision often ignores isolated glyphs. Repeat a single cell on
                // the recognition sheet only and require identical readings.
                let cells = job.cells.count == 1 ? Array(repeating: job.cells[0], count: 3) : job.cells
                for (j, cell) in cells.enumerated() {
                    guard let glyph = image.cropping(to: cell.offsetBy(dx: 0, dy: CGFloat(pass - 1))) else {
                        continue
                    }
                    let x = 25 + j * 60
                    let y = row * 84 + 32
                    c.draw(glyph, in: CGRect(x: x, y: h - y - 56, width: 56, height: 56))
                    if job.inverted {
                        for yy in y..<y + 56 {
                            for xx in x..<x + 56 {
                                let k = yy * 768 + xx
                                ptr[k] = 255 - ptr[k]
                            }
                        }
                    }
                }
            }
        }
        var votes = [Int: [String: Int]]()
        guard let sheet = c.makeImage() else { return lines }
        for candidate in try self.lines(in: sheet) {
            let row = Int((candidate.box.midY - 16) / 84) / 3
            guard jobs.indices.contains(row) else { continue }
            let (i, job) = jobs[row]
            var text = candidate.text
            guard text.range(of: "^[一-龯ぁ-ヺー]+$", options: .regularExpression) != nil else { continue }
            if job.cells.count == 1 {
                guard text.count == 3, Set(text).count == 1 else { continue }
                text = String(text.prefix(1))
            }
            guard text.count == job.cells.count else { continue }
            switch job.mode {
            case .replace:
                guard job.inverted || (text.last == lines[i].text.last && lines[i].text.count > text.count)
                else { continue }
            case .append:
                guard text.range(of: "^[ぁ-ん]$", options: .regularExpression) != nil else { continue }
            case .extend:
                let old = lines[i].text.filter(\.isLetter)
                guard !old.isEmpty, text.replacingOccurrences(of: "ゃ", with: "や").hasSuffix(old),
                    text.count > old.count
                else { continue }
                text = text.replacingOccurrences(of: "(?<=[じしちにきぎ])や", with: "ゃ", options: .regularExpression)
            }
            votes[i, default: [:]][text, default: 0] += 1
            guard votes[i]?[text] == 2 else { continue }
            let line = TextLine(text: job.prefix + text + job.suffix, box: job.box, vertical: true)
            if job.mode == .append { result.append(line) } else { result[i] = line }
        }
        return result
    }
}
