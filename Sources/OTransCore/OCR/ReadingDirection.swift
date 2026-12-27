import CoreGraphics
import Foundation

extension ReadingArea {
    // An outline behind the characters can erase all whitespace between
    // consecutive glyphs. Check the expected cells against the ink itself.
    func regularCells(x: CGFloat, y: CGFloat, pitch: CGFloat, count: Int) -> [CGRect] {
        guard let gray, let pixels = gray.data?.assumingMemoryBound(to: UInt8.self),
            pitch >= 10, pitch <= 48
        else { return [] }
        let page = CGRect(origin: .zero, size: size)
        var cells = [CGRect]()
        for i in 0..<count {
            let cell = CGRect(
                x: (x - pitch / 2).rounded(), y: (y + CGFloat(i) * pitch).rounded(), width: pitch.rounded(),
                height: pitch.rounded())
            guard page.contains(cell) else { break }
            var ink = 0
            var rows = 0
            for j in Int(cell.minY)..<Int(cell.maxY) {
                let before = ink
                for k in Int(cell.minX)..<Int(cell.maxX) where pixels[j * gray.bytesPerRow + k] < 140 {
                    ink += 1
                }
                if ink > before { rows += 1 }
            }
            guard CGFloat(rows) > pitch * 0.46, (0.065...0.52).contains(CGFloat(ink) / (pitch * pitch)) else {
                break
            }
            cells.append(cell)
        }
        return cells
    }
}

extension JapaneseOCR {
    // The first characters of parallel columns can form a spurious horizontal
    // row. Require two distinct upright runs supported by that row's letters.
    static func crossesColumns(_ row: TextLine, candidates: [TextLine]) -> Bool {
        let letters = row.text.filter(\.isLetter)
        guard !row.vertical, (2...6).contains(letters.count) else { return false }
        // A punctuation mark to the left of multiple columns often
        // starts a spurious row. Require one full kana column and a
        // distinct adjacent run extending below the supposed baseline.
        if row.text.first.map({ "！？".contains($0) }) == true {
            let runs = candidates.filter {
                $0.vertical && $0.text.count >= 2 && row.box.contains(CGPoint(x: $0.box.midX, y: $0.box.minY))
                    && $0.box.width < row.box.width * 0.4
                    && $0.text.range(of: "[ぁ-ヺ]", options: .regularExpression) != nil
            }
            if runs.contains(where: { a in
                a.box.minY < row.box.midY && a.box.height >= 1.7 * a.box.width
                    && runs.contains { b in
                        b.box.maxY > row.box.maxY + b.box.width
                            && abs(b.box.midX - a.box.midX) > min(a.box.width, b.box.width)
                            && Layout.neighbors(a, b)
                    }
            }) {
                return true
            }
        }
        let pitch = row.box.width / CGFloat(letters.count)
        var matches = [TextLine]()
        for (i, letter) in letters.enumerated() {
            let x = row.box.minX + pitch * (CGFloat(i) + 0.5)
            if let match = candidates.first(where: {
                $0.vertical && $0.text.first == letter && $0.text.count >= 3
                    && abs($0.box.midX - x) < pitch * 0.48
                    && abs($0.box.minY - row.box.minY) < pitch * 0.55
                    && $0.box.height > pitch * 2 && $0.box.width < pitch * 1.15
            }) {
                matches.append(match)
            }
        }
        return matches.count >= 2 && matches.count * 2 >= letters.count
            && matches.contains { $0.text.range(of: "[ぁ-ヺ]", options: .regularExpression) != nil }
    }

    static func inspectShortRows(
        _ rows: [TextLine], image: CGImage, area: ReadingArea, gridOnly: Bool = false
    ) throws -> [TextLine] {
        var columns = [VerticalText.Column]()
        var local = [TextLine]()
        for row in rows.prefix(24) {
            let count = row.text.count
            let pitch = (gridOnly ? row.box.integral.width : row.box.width) / CGFloat(count)
            guard (2...6).contains(count), (12...44).contains(pitch),
                row.box.height < 1.85 * pitch, row.text.allSatisfy(\.isLetter)
            else { continue }
            try Task.checkCancellation()
            let width = (pitch * 0.8).rounded()
            let top = row.box.minY + pitch * 0.1
            let region = CGRect(
                x: row.box.minX - 0.7 * pitch, y: top - 0.8 * pitch, width: row.box.width + pitch * 1.4,
                height: pitch * 10
            ).integral.intersection(CGRect(origin: .zero, size: area.size))
            if !gridOnly, let tile = image.cropping(to: region) {
                for c in try VerticalText.columns(in: tile)
                where c.cells.count >= 3 && c.box.maxY < region.height - 1 {
                    let move = CGAffineTransform(translationX: region.minX, y: region.minY)
                    columns.append(
                        .init(
                            box: c.box.applying(move), cells: c.cells.map { $0.applying(move) },
                            splitInitial: c.splitInitial))
                }
            }
            for i in 0..<count {
                let x = row.box.minX + pitch * (CGFloat(i) + 0.5)
                if gridOnly {
                    let grid = area.regularCells(
                        x: row.box.integral.minX + (pitch * 0.45).rounded() + pitch.rounded(.down)
                            * CGFloat(i), y: row.box.integral.minY,
                        pitch: pitch * 0.78, count: 10)
                    if grid.count >= 3, let first = grid.first, let last = grid.last {
                        columns.append(.init(box: first.union(last), cells: grid, splitInitial: false))
                    }
                    continue
                }
                let guide = TextLine(
                    text: "", box: CGRect(x: x - width / 2, y: top, width: width, height: pitch * 9),
                    vertical: true)
                if let column = area.alignedColumn(beside: guide, direction: 0) { columns.append(column) }
            }
            if columns.count >= 56 { break }
        }
        let probes = try VerticalText.recognize(columns: Array(columns.prefix(64)), in: image).filter(
            area.includes)
        let usable = probes.map { c -> TextLine in
            guard gridOnly else { return c }
            let text = c.text.replacingOccurrences(
                of: "(?<=[ぁ-ん])[1！：、]{1,3}$", with: "", options: .regularExpression)
            return TextLine(text: text, box: c.box, vertical: true)
        }
        for row in rows where crossesColumns(row, candidates: usable) {
            local += usable.filter { c in
                c.text.count >= 3 && c.box.intersects(row.box) && row.box.minX...row.box.maxX ~= c.box.midX
                    && abs(c.box.minY - row.box.minY) < c.box.width * 0.65
                    && c.text.first.map(row.text.contains) == true
                    && c.text.range(of: "^[ぁ-ヺ一-龯々ー！？…]+$", options: .regularExpression) != nil
            }
        }
        return local
    }
}
