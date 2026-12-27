import CoreGraphics
import Foundation

extension ReadingArea {
    /// Vision often clips a column at the last kana. Follow a regular row of dots,
    /// first below the glyph and then in the next column to its left.
    func restorePunctuation(_ line: TextLine) -> TextLine {
        let box = line.box
        guard line.vertical, let gray, let data = gray.data?.assumingMemoryBound(to: UInt8.self),
            box.width >= 9, box.width < 60, box.height >= box.width * 1.4
        else { return line }
        let unit = box.width
        let limit = max(2, Int(unit * 0.26))
        let marked = line.text.last.map { "・.…".contains($0) } ?? false
        func scan(_ x: CGFloat, from y: CGFloat, to end: CGFloat) -> CGRect? {
            let left = max(0, Int(x - unit * 0.36))
            let right = min(gray.width, Int(x + unit * 0.36))
            let top = max(0, Int(y))
            let bottom = min(gray.height, Int(end))
            guard left < right, top < bottom else { return nil }
            var dots: [CGRect] = []
            var active = CGRect.null
            for row in top..<bottom {
                var ink = CGRect.null
                for col in left..<right where data[row * gray.bytesPerRow + col] < 160 {
                    ink = ink.union(CGRect(x: col, y: row, width: 1, height: 1))
                }
                if !ink.isNull {
                    active = active.union(ink)
                } else if !active.isNull {
                    if active.width <= CGFloat(limit), active.height <= CGFloat(limit) {
                        if let prior = dots.last,
                            abs(prior.midX - active.midX) > unit * 0.14
                                || active.midY - prior.midY > unit * 0.62
                        {
                            if dots.count >= 3 { break }
                            dots.removeAll()
                        }
                        dots.append(active)
                    } else if dots.count >= 3 {
                        break
                    } else {
                        dots.removeAll()
                    }
                    active = .null
                }
            }
            guard dots.count >= 3, let first = dots.first, let last = dots.last, first.minY - y < unit * 1.05,
                (last.midY - first.midY) / CGFloat(dots.count - 1) >= unit * 0.18
            else { return nil }
            return first.union(last)
        }
        var dots = scan(box.midX, from: box.maxY - unit * (marked ? 0.82 : 0.25), to: box.maxY + unit * 2.6)
        // Reflow sometimes reports just one middle dot even though its box
        // includes both an ellipsis and a final pair of exclamation marks.
        if dots == nil && marked && box.height >= unit * 3 {
            let start = box.maxY - unit * 2.35
            if let prior = scan(box.midX, from: start, to: box.maxY + unit * 0.3),
                let bangs = doubleExclamation(
                    unit: unit, x: box.midX, y: prior.maxY, gray: gray, pixels: data)
            {
                let cleaned = line.text.replacingOccurrences(
                    of: "[・.…]+$", with: "", options: .regularExpression)
                return TextLine(text: cleaned + "…！！", box: box.union(bangs), vertical: true)
            }
        }
        if dots == nil && !marked {
            let next = scan(box.midX - unit * 1.25, from: box.minY, to: box.maxY + unit * 0.5)
            if let next, next.height > unit * 1.1 { dots = next }
        }
        if dots == nil, let last = line.text.last, last.isLetter,
            let bangs = doubleExclamation(
                unit: unit, x: box.minX - unit * 0.70, y: box.minY, gray: gray, pixels: data)
        {
            return TextLine(text: line.text + "！！", box: box.union(bangs), vertical: true)
        }
        guard let dots else { return line }
        let cleaned = line.text.replacingOccurrences(of: "[・.…]+$", with: "", options: .regularExpression)
        if let mark = markAfterDots(dots, unit: unit, gray: gray, pixels: data) {
            return TextLine(text: cleaned + "…" + mark.0, box: box.union(dots).union(mark.1), vertical: true)
        }
        return TextLine(text: cleaned + "…", box: box.union(dots), vertical: true)
    }

    // A rejected horizontal row can include real punctuation at its
    // left edge. Reuse it only when both the position and ink agree.
    func restoreDetachedMark(_ line: TextLine, rows: [TextLine]) -> TextLine {
        guard line.vertical, line.text.last?.isLetter == true, let gray,
            let pixels = gray.data?.assumingMemoryBound(to: UInt8.self)
        else { return line }
        for row in rows {
            let pitch = row.box.width / CGFloat(row.text.count)
            let x = row.box.minX + pitch * 0.5
            guard (0.75...1.45).contains((line.box.midX - x) / pitch),
                abs(row.box.minY - line.box.minY) < pitch * 0.5,
                let mark = markAfterDots(
                    CGRect(x: x, y: row.box.minY, width: 0, height: 0), unit: pitch, gray: gray,
                    pixels: pixels),
                row.text.hasPrefix(mark.0)
            else { continue }
            return TextLine(text: line.text + mark.0, box: line.box.union(mark.1), vertical: true)
        }
        return line
    }

    // Look for a hook or short vertical stem followed by an isolated dot.
    private func markAfterDots(_ dots: CGRect, unit: CGFloat, gray: CGContext, pixels: UnsafePointer<UInt8>)
        -> (String, CGRect)?
    {
        let left = max(0, Int(dots.midX - unit * 0.42))
        let right = min(gray.width, Int(dots.midX + unit * 0.42))
        let bottom = min(gray.height, Int(dots.maxY + unit * 1.65))
        guard bottom > Int(dots.maxY), right > left else { return nil }
        var widest = 0
        var stem = CGRect.null
        var point = CGRect.null
        var gap = 0
        for y in Int(dots.maxY)..<bottom {
            let row = (left..<right).filter { pixels[y * gray.bytesPerRow + $0] < 165 }
            guard let start = row.first, let last = row.last else {
                if !point.isNull { break }
                if !stem.isNull { gap += 1 }
                continue
            }
            let run = CGRect(x: start, y: y, width: last - start + 1, height: 1)
            if gap == 0 {
                widest = max(widest, row.count)
                stem = stem.union(run)
            } else {
                point = point.union(run)
            }
        }
        guard !point.isNull, stem.minY - dots.maxY < unit * 0.65, stem.height >= unit * 0.36,
            stem.height <= unit * 0.9,
            stem.width <= unit * 0.6, gap <= max(2, Int(unit * 0.25)), point.width <= unit * 0.26,
            point.height <= unit * 0.26,
            abs(stem.midX - point.midX) < unit * 0.25, abs(point.midX - dots.midX) < unit * 0.23
        else { return nil }
        return (stem.width >= unit * 0.32 && CGFloat(widest) >= unit * 0.23 ? "？" : "！", stem.union(point))
    }

    // A pair of exclamation marks sometimes occupies the first cell of a new
    // column. Require two narrow parallel stems and two separate dots below.
    private func doubleExclamation(
        unit: CGFloat, x: CGFloat, y: CGFloat, gray: CGContext, pixels: UnsafePointer<UInt8>
    ) -> CGRect? {
        let left = max(0, Int(x - unit * 0.58))
        let right = min(gray.width, Int(x + unit * 0.57))
        let top = max(0, Int(y))
        let bottom = min(gray.height, Int(y + unit * 1.35))
        guard right > left, bottom > top else { return nil }
        var strokes = CGRect.null
        var dots = CGRect.null
        var gap = 0
        for y in top..<bottom {
            let row = (left..<right).filter { pixels[y * gray.bytesPerRow + $0] < 155 }
            guard let x = row.first, let end = row.last else {
                if !dots.isNull { break }
                if !strokes.isNull { gap += 1 }
                continue
            }
            // One of the dots can be one pixel taller than its neighbor.
            if !dots.isNull && CGFloat(end - x) < unit * 0.16 { break }
            let span = CGFloat(end - x)
            guard span >= unit * 0.24, span <= unit * 0.57,
                row.allSatisfy({ CGFloat(min($0 - x, end - $0)) <= unit * 0.13 })
            else { return nil }
            let ink = CGRect(x: x, y: y, width: end - x + 1, height: 1)
            if gap == 0 { strokes = strokes.union(ink) } else { dots = dots.union(ink) }
        }
        guard !dots.isNull, gap <= max(2, Int(unit * 0.19)),
            strokes.height >= unit * 0.4, strokes.height <= unit * 0.9, dots.height <= unit * 0.24,
            abs(strokes.midX - dots.midX) < unit * 0.24
        else { return nil }
        return strokes.union(dots)
    }
}
