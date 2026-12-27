import CoreGraphics
import Foundation

extension ReadingArea {
    // Large vertical artwork sometimes yields a string of digits and
    // one date unit. Only reject structurally impossible calendar fragments.
    func impossibleDate(_ line: TextLine) -> Bool {
        guard line.vertical, line.box.width >= 28 * scale,
            line.text.range(of: "^[0-9]+月[0-9]+日?$", options: .regularExpression) != nil
        else { return false }
        let parts = line.text.dropLast(line.text.hasSuffix("日") ? 1 : 0).split(separator: "月")
        guard parts.count == 2, let month = Int(parts[0]), let day = Int(parts[1]) else { return false }
        return !(1...12).contains(month) || !(1...31).contains(day)
    }

    /// A short kanji-like shape at a plaid intersection can look convincing
    /// in isolation. Check for repeated lines continuing beyond its bounds.
    func isGridFragment(_ line: TextLine) -> Bool {
        guard let gray, let pixels = gray.data?.assumingMemoryBound(to: UInt8.self),
            line.text.range(of: "^[一-龯]{1,3}$", options: .regularExpression) != nil
        else { return false }
        let r = line.box
        let pitch = min(r.width, r.height)
        guard pitch >= 7, pitch <= 36 * scale, max(r.width, r.height) <= pitch * 3.5 else { return false }
        let patch = r.insetBy(dx: -pitch * 1.55, dy: -pitch * 1.55).integral.intersection(
            CGRect(origin: .zero, size: size))
        guard !patch.isNull else { return false }
        let xs = Int(patch.minX)..<Int(patch.maxX)
        let ys = Int(patch.minY)..<Int(patch.maxY)
        guard xs.count >= Int(3 * pitch), ys.count >= Int(3 * pitch) else { return false }
        func hasRepeat(
            _ positions: Range<Int>, _ run: Range<Int>, _ center: CGFloat, _ ink: (Int, Int) -> Bool
        ) -> Bool {
            var stripes = [Int]()
            var previous = false
            for i in positions {
                let hits = run.reduce(0) { $0 + (ink(i, $1) ? 1 : 0) }
                let strong = hits * 10 >= 7 * run.count
                if strong && !previous { stripes.append(i) }
                previous = strong
            }
            guard stripes.count >= 3, stripes.contains(where: { abs(CGFloat($0) - center) < pitch }) else {
                return false
            }
            return zip(stripes, stripes.dropFirst()).contains { CGFloat($1 - $0) >= pitch * 0.46 }
        }
        return hasRepeat(xs, ys, r.midX) { x, y in pixels[y * gray.bytesPerRow + x] < 180 }
            && hasRepeat(ys, xs, r.midY) { y, x in pixels[y * gray.bytesPerRow + x] < 180 }
    }
}

extension ReadingArea {
    /// Form checkboxes may alternate between Latin and Japanese readings.
    /// Require repeated open centres and dark edges, not just repeated letters.
    func isBoxRow(_ line: TextLine) -> Bool {
        let n = line.text.count
        guard !line.vertical, (4...18).contains(n), let gray,
            let pixels = gray.data?.assumingMemoryBound(to: UInt8.self),
            line.text.range(of: "^[ロ口囗〇OD]+$", options: .regularExpression) != nil,
            line.text.contains(where: { $0.isASCII }), line.text.contains(where: { !$0.isASCII })
        else { return false }
        let r = line.box.integral.intersection(CGRect(origin: .zero, size: size))
        let unit = r.width / CGFloat(n)
        guard unit >= 6, (0.55...1.45).contains(unit / r.height) else { return false }
        var boxes = 0
        for i in 0..<n {
            let centre = Int(r.minX + (CGFloat(i) + 0.5) * unit)
            let y = Int(r.midY)
            let radius = Int(unit * 0.48)
            func dark(_ x: Int, _ y: Int) -> Bool { pixels[y * gray.bytesPerRow + x] < 212 }
            // Allow a small shift within each cell for perspective and
            // the padding Vision adds at either end of the row.
            let shift = max(1, Int(unit * 0.15))
            guard radius >= 2,
                (centre - shift...centre + shift).contains(where: { x in
                    x >= radius && x + radius < gray.width && !dark(x, y)
                        && (1...radius).contains(where: { dark(x - $0, y) })
                        && (1...radius).contains(where: { dark(x + $0, y) })
                        && (Int(r.minY)..<y).contains(where: { dark(x, $0) })
                        && (y..<Int(r.maxY)).contains(where: { dark(x, $0) })
                })
            else { continue }
            boxes += 1
        }
        return boxes >= 3 && boxes * 3 >= n * 2
    }
}

extension ReadingArea {
    /// Small readings beside large horizontal headings often become a
    /// colon and a digit. Require a gap, lighter ink and a rule underneath.
    func cleanHeading(_ line: TextLine) -> TextLine {
        guard !line.vertical, line.box.height >= 20,
            line.text.range(of: "^[一-龯]{2,6}[：:][0-9；;，,]+$", options: .regularExpression) != nil,
            let gray, let p = gray.data?.assumingMemoryBound(to: UInt8.self)
        else { return line }
        let r = line.box.integral.intersection(CGRect(origin: .zero, size: size))
        guard r.width >= 3 * r.height, r.height >= 20 else { return line }
        let prefix = String(line.text.prefix { !"：:".contains($0) })
        let xs = Int(r.minX)..<Int(r.maxX)
        let ys = Int(r.minY)..<Int(r.maxY)
        func ink(_ x: Int, _ y: Int) -> Bool { p[y * gray.bytesPerRow + x] < 145 }
        let counts = xs.map { x in ys.filter { ink(x, $0) }.count }
        let n = Int(r.height)
        let gap = max(3, n / 6)
        let start = max(xs.count / 2, Int(Double(prefix.count * n) * 0.75))
        guard start < xs.count - gap,
            let cut = (start..<xs.count - gap).first(where: { i in counts[i..<i + gap].allSatisfy { $0 <= 1 }
            }),
            cut <= xs.count - n / 2
        else { return line }
        let tail = counts.dropFirst(cut).prefix(n)
        guard tail.reduce(0, +) > 4,
            tail.reduce(0, +) * 4 * cut < counts.prefix(cut).reduce(0, +) * tail.count,
            (Int(r.maxY) - 2..<min(gray.height, Int(r.maxY) + n / 2)).contains(where: { y in
                xs.prefix(cut).filter { ink($0, y) }.count * 4 >= cut * 3
            })
        else { return line }
        return TextLine(text: prefix, box: line.box, vertical: false)
    }
}
