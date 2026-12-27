import CoreGraphics
import Foundation

extension ReadingArea {
    /// Distinguish paired vertical brackets from 一, and two fragments of
    /// a single kana from consecutive dashes. Never infer a quote from text alone.
    func restoreMarks(_ line: TextLine) -> TextLine {
        let text = line.text
        guard text.range(of: "[一－-].*[一－-]", options: .regularExpression) != nil,
            let gray, let p = gray.data?.assumingMemoryBound(to: UInt8.self)
        else { return line }
        let b = line.box.integral.intersection(CGRect(origin: .zero, size: size))
        let unit = b.width
        guard unit >= 12, b.height >= unit * 3 else { return line }
        let xs = Int(b.minX)..<Int(b.maxX)
        var bands = [CGRect]()
        var band = CGRect.null
        func ink(_ x: Int, _ y: Int) -> Bool { p[y * gray.bytesPerRow + x] < 190 }
        for y in Int(b.minY)...Int(b.maxY) {
            if y < Int(b.maxY), let first = xs.first(where: { ink($0, y) }),
                let last = xs.last(where: { ink($0, y) })
            {
                band = band.union(CGRect(x: first, y: y, width: last - first + 1, height: 1))
            } else if !band.isNull {
                bands.append(band)
                band = .null
            }
        }
        var letters = Array(text)
        // Each corner has a full horizontal stroke and a short vertical
        // stroke on the outside end. Require opposite corners in one column.
        func corner(_ index: Int, opening: Bool) -> Bool {
            let mid = b.minY + (CGFloat(index) + 0.5) * b.height / CGFloat(letters.count)
            return bands.contains { mark in
                guard abs(mark.midY - mid) < unit * 0.58, mark.width >= unit * 0.72,
                    (0.2...0.54).contains(mark.height / unit)
                else { return false }
                let y = opening ? Int(mark.minY) : Int(mark.maxY) - 1
                let delta = opening ? 1 : -1
                let rows = [y, y + delta]
                guard rows.contains(where: { yy in CGFloat(xs.filter { ink($0, yy) }.count) >= unit * 0.62 })
                else { return false }
                let foot = xs.filter { ink($0, y + delta * (Int(mark.height) - 2)) }
                return !foot.isEmpty
                    && foot.allSatisfy { x in
                        opening ? CGFloat(x) > b.midX + unit * 0.2 : CGFloat(x) < b.midX - unit * 0.2
                    }
            }
        }
        var open: Int?
        for i in letters.indices where "一－-".contains(letters[i]) {
            if let start = open, i > start + 1, corner(i, opening: false) {
                letters[start] = "「"
                letters[i] = "」"
                open = nil
            } else if corner(i, opening: true) {
                open = i
            }
        }
        // A single こ can split into two readings. Restrict recovery to a
        // kana continuation and two separate strokes fitting in one cell.
        if let i = letters.indices.first(where: { "－-".contains(letters[$0]) }),
            i + 2 < letters.count, letters[i + 1] == "一", "のとれんちら".contains(letters[i + 2])
        {
            let mid = b.minY + (CGFloat(i) + 0.5) * b.height / CGFloat(letters.count - 1)
            let pair = bands.filter { abs($0.midY - mid) < unit * 0.43 }
            if pair.count == 2, pair[0].height < unit * 0.35, pair[1].height < unit * 0.4,
                pair[0].width >= 0.3 * unit, pair[1].width > pair[0].width,
                pair[1].minY - pair[0].maxY > unit * 0.1, pair[1].maxY - pair[0].minY <= unit
            {
                letters.replaceSubrange(i...i + 1, with: ["こ"])
            }
        }
        if letters == Array(text) { return line }
        return TextLine(text: String(letters), box: line.box, vertical: true)
    }
}
