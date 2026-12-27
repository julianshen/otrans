import CoreGraphics
import Foundation

extension JapaneseOCR {
    // Use a different sampling grid close to detected vertical text. This recovers
    // narrow adjacent columns which get joined to the artwork in the full image.
    static func recoverColumns(_ original: [TextLine], in image: CGImage, area: ReadingArea) throws
        -> [TextLine]
    {
        let regions = Layout.group(
            original, size: area.size, finishColumn: area.restorePunctuation, divided: area.hasDivider)
        var lines = original
        let page = CGRect(origin: .zero, size: area.size)
        let transform = CGAffineTransform(scaleX: area.size.width, y: area.size.height)
        let scale = min(2, max(0.65, area.size.width / 1920))
        var retries = 16
        for group in regions where group.vertical {
            try Task.checkCancellation()
            let rect = group.box.applying(transform)
            guard rect.height >= 30 * scale, rect.width < 230 * scale, rect.height < 400 * scale else {
                continue
            }
            let wide = rect.insetBy(dx: -39 * scale, dy: -26 * scale).integral.intersection(page)

            let fragmented = lines.contains { a in
                a.vertical && rect.intersects(a.box)
                    && lines.contains { b in
                        b.vertical && rect.intersects(b.box)
                            && abs(a.box.midX - b.box.midX) < a.box.width * 0.4
                            && b.box.minY - a.box.maxY > a.box.width * 0.5
                    }
            }
            let tiny = lines.contains { $0.vertical && rect.intersects($0.box) && $0.box.width <= 18 * scale }
            var factors = fragmented ? [1.45, 2.0] : [1.45]
            if tiny && retries > 0 {
                retries -= 1
                if !fragmented { factors.append(2.0) }
                if rect.height < 140 * scale && rect.width > 30 * scale { factors.append(3) }
            }
            for factor in factors {
                let window =
                    factor == 1.45
                    ? wide : rect.insetBy(dx: -15 * scale, dy: -20 * scale).integral.intersection(page)
                guard let crop = image.cropping(to: window) else { continue }
                let w = Int(window.width * factor / scale)
                let h = Int(window.height * factor / scale)
                guard
                    let ctx = CGContext(
                        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                else { continue }
                ctx.interpolationQuality = .high
                ctx.draw(crop, in: CGRect(x: 0, y: 0, width: w, height: h))
                guard let tile = ctx.makeImage(), let candidates = try? VerticalText.recognize(in: tile)
                else {
                    try Task.checkCancellation()
                    continue
                }
                for reading in candidates {
                    let box = reading.box.applying(
                        CGAffineTransform(scaleX: window.width / CGFloat(w), y: window.height / CGFloat(h))
                    ).offsetBy(dx: window.minX, dy: window.minY)
                    let candidate = TextLine(text: reading.text, box: box, vertical: true)
                    guard box.minX > window.minX, box.maxX < window.maxX, box.minY > window.minY,
                        area.includes(candidate),
                        box.maxY < window.maxY - 1 || reading.text.last.map({ "・.…：".contains($0) }) == true,
                        candidate.text.range(of: "[ぁ-ヺ]", options: .regularExpression) != nil,
                        !noisyColumn(candidate.text)
                    else { continue }
                    let overlaps = lines.indices.filter { idx in
                        let l = lines[idx]
                        let overlap = l.box.intersection(box)
                        return overlap.width > min(l.box.width, box.width) * 0.48
                            && overlap.height > min(l.box.height, box.height) * 0.42
                    }
                    if overlaps.isEmpty {
                        guard
                            lines.contains(where: {
                                $0.vertical && rect.intersects($0.box) && Layout.neighbors($0, candidate)
                                    && !area.hasDivider($0, candidate)
                            })
                        else { continue }
                        lines.append(candidate)
                    } else if overlaps.count == 1, let i = overlaps.first, lines[i].vertical {
                        let old = lines[i]
                        // One additional head cell with an unchanged stem.
                        // Preserve the original small vowel at a trailing pause.
                        if old.text.count >= 3, reading.text.count == old.text.count + 1,
                            let end = old.text.last, let full = reading.text.last,
                            zip("ぁぃぅぇぉ", "あいうえお").contains(where: { $0 == end && $1 == full }),
                            reading.text.dropFirst().dropLast() == old.text.dropLast(),
                            old.box.minY - box.minY > old.box.width * 0.6,
                            abs(old.box.maxY - box.maxY) < old.box.width * 0.5
                        {
                            lines[i] = TextLine(
                                text: String(reading.text.prefix(1)) + old.text, box: box, vertical: true)
                            continue
                        }
                        guard shouldReplace(old.text, with: reading.text, context: lines) else { continue }
                        lines[i] = candidate
                    }
                }
            }
        }
        return try recoverAlignedColumns(lines, in: image, area: area)
    }

    static func shouldReplace(_ original: String, with reading: String, context: [TextLine]) -> Bool {
        let a = original.filter { $0.isLetter && $0 != "ー" }
        let b = reading.filter { $0.isLetter && $0 != "ー" }
        guard !a.isEmpty, !b.isEmpty,
            reading.range(of: "[・…：.]{2,}[ぁ-ん][・…：.]", options: .regularExpression) == nil
        else { return false }
        if b.count > a.count && (b.hasPrefix(a) || b.hasSuffix(a)) {
            if b.count == a.count + 1 && (b.first == "こ" || b.last == "こ")
                && original.range(of: "[・：.…]", options: .regularExpression) != nil
            {
                return false
            }
            return true
        }
        if a.count >= 4, b.count == a.count + 2, b.dropFirst().dropLast() == a[...] { return true }

        if b.count >= 3, b.count == a.count + 1, b.contains("々"), !a.contains("々"),
            b.suffix(2) == a.suffix(2),
            context.contains(where: { $0.text.contains(b.prefix(2)) })
        {
            return true
        }
        if noisyColumn(original), b.count >= a.count, a.first == b.first || a.last == b.last { return true }
        // Keep a full-sized や in the contemptuous auxiliary only if a
        // second reading of the same region actually found that spelling.
        if a == "しゃがる", b == "しやがる" { return true }
        // One disputed initial kanji, with identical kana and punctuation.
        guard a.count >= 2, a.dropFirst() == b.dropFirst(), let first = b.first, let previous = a.first,
            first != previous,
            first.unicodeScalars.first?.properties.isIdeographic == true,
            original.range(of: "[・.：:]{2,}[！？]+$", options: .regularExpression) != nil,
            original.last == reading.last
        else { return false }
        return context.contains { $0.text.contains(first) }
            && !context.contains { $0.text != original && $0.text.contains(previous) }
    }

    private static func noisyColumn(_ text: String) -> Bool {
        text.range(of: "ーー|[-~]|[ぁ-ん][・：.][ぁ-ん]", options: .regularExpression) != nil
    }
}
