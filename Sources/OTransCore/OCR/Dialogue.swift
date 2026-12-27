import Foundation

// Layout runs in image pixels, top-left origin. Only the final rectangles are normalized.
struct TextLine {
    let text: String
    let box: CGRect
    let vertical: Bool
    // One recognized character per independently segmented glyph.
    var glyphsAligned = false
}

public struct Dialogue: Codable {
    public let text: String
    public let box: CGRect

    public let vertical: Bool
    var isSoundEffect = false
    var clause: String?
    public internal(set) var speakerCue: SpeakerCue = .unknown
    public internal(set) var usedSpeakerContext = false
    public internal(set) var translationGroup: Int?
    public internal(set) var panelID: Int?
    public internal(set) var bubbleID: Int?
    public internal(set) var characterID: Int?

    public init(text: String, box: CGRect, vertical: Bool = false) {
        self.vertical = vertical
        self.text = text
        self.box = box
    }

    public func translated(_ string: String) -> Self {
        var copy = Self(text: string, box: box, vertical: vertical)
        copy.isSoundEffect = isSoundEffect
        copy.clause = clause
        copy.speakerCue = speakerCue
        copy.panelID = panelID
        copy.bubbleID = bubbleID
        copy.characterID = characterID
        return copy
    }
}

enum Layout {
    static func neighbors(_ a: TextLine, _ b: TextLine) -> Bool {
        guard a.vertical == b.vertical else { return false }
        func aligned(_ r: CGRect) -> CGRect {
            a.vertical ? CGRect(x: r.minY, y: r.minX, width: r.height, height: r.width) : r
        }
        let p = aligned(a.box)
        let q = aligned(b.box)
        let unit = min(p.height, q.height)
        guard max(p.height, q.height) < 1.85 * unit else { return false }
        let overlap = min(p.maxX, q.maxX) - max(p.minX, q.minX)
        let gap = max(p.minY, q.minY) - min(p.maxY, q.maxY)
        if gap < -0.55 * unit {
            return overlap > -(a.vertical ? 1.25 : 0.7) * unit
        }
        let nearby = gap < (a.vertical ? 1.18 : 1.05) * unit
        let staggered = a.vertical && gap < 0.72 * unit && overlap > -0.3 * unit
        return staggered || (nearby && overlap > 0.23 * min(p.width, q.width))
    }

    // Reflow often represents a vertical ellipsis as a mixture of colons and dots.
    static func cleanVertical(_ s: String) -> String {
        // Shape ambiguity in a repeated kana run, but never a mixed noun.
        if s.range(of: "^[ハ八]{3,}$", options: .regularExpression) != nil,
            s.filter({ $0 == "ハ" }).count == s.count - 1
        {
            return String(repeating: "ハ", count: s.count)
        }
        if s.range(of: "^ア?ー?[ハッツ]+$", options: .regularExpression) != nil,
            s.filter({ $0 == "ハ" }).count >= 3
        {
            return s.replacingOccurrences(of: "(?<=ハ)ツ(?=ハ)", with: "ッ", options: .regularExpression)
        }
        return s.replacingOccurrences(of: "(?<=[ぁ-ん])：(?=[ぁ-ん])", with: "…", options: .regularExpression)
            .replacingOccurrences(
                of: "[：:・.…⋯]{2,}|[：⋯](?=[！？]*$)|^・(?=[一-龯])", with: "…", options: .regularExpression
            )
            .replacingOccurrences(
                of: "(?<=[ァ-ヺ])[I｜1](?=[ァ-ヺ])|(?<=ヒ)[I｜](?=[！？…]|$)", with: "ー", options: .regularExpression
            )
            .replacingOccurrences(
                of: "(?<=[ねせよゆ])1{1,3}(?=[！？…よのか]|$)", with: "ー", options: .regularExpression
            )
            .replacingOccurrences(of: "(?<=ね)！(?=よ[！。])", with: "ー", options: .regularExpression)
            .replacingOccurrences(of: "(?<=[ぁ-ん一-龯]) +(?=[ぁ-ん一-龯])", with: "", options: .regularExpression)
    }

    static func sharesCell(_ a: TextLine, _ b: TextLine) -> Bool {
        guard a.text.count >= 3, b.text.count >= 3, let c = b.text.first, ("ぁ"..."ん").contains(c) else {
            return false
        }
        let pitch = min(a.box.height / CGFloat(a.text.count), b.box.height / CGFloat(b.text.count))
        return abs(a.box.midX - b.box.midX) < pitch * 0.35
            && (0.52...1.18).contains((a.box.maxY - b.box.minY) / pitch)
    }

    static func group(
        _ lines: [TextLine], size: CGSize, finishColumn: (TextLine) -> TextLine = { $0 },
        divided: (TextLine, TextLine) -> Bool = { _, _ in false }
    ) -> [Dialogue] {
        var todo = lines
        var result: [Dialogue] = []
        while let seed = todo.popLast() {
            var group = [seed]
            var i = 0
            while i < group.count {
                for j in todo.indices.reversed()
                where neighbors(group[i], todo[j]) && !divided(group[i], todo[j]) {
                    group.append(todo.remove(at: j))
                }
                i += 1
            }

            // Sort columns right to left, or rows top to bottom. Fragments within a row
            // or column are read along the other axis.
            var ordered: [TextLine] = []
            let v = seed.vertical
            while !group.isEmpty {
                group.sort { v ? $0.box.midX > $1.box.midX : $0.box.midY < $1.box.midY }
                let start = group.removeFirst()
                var row = [start]
                for j in group.indices.reversed() {
                    let b = group[j].box
                    let a = start.box
                    if v ? abs(a.midX - b.midX) < a.width / 2 : abs(a.midY - b.midY) < a.height / 2 {
                        row.append(group.remove(at: j))
                    }
                }
                ordered += row.sorted { v ? $0.box.minY < $1.box.minY : $0.box.minX < $1.box.minX }
            }
            // Restore detached punctuation after grouping so its width cannot split a bubble.
            if let last = ordered.indices.last { ordered[last] = finishColumn(ordered[last]) }
            let rect = ordered.reduce(CGRect.null) { $0.union($1.box) }
            let box = rect.applying(.init(scaleX: 1 / size.width, y: 1 / size.height))
            // Overlapping crops sometimes report the same terminal cell
            // twice. A repeated syllable in separate cells is intentional.
            var text = ""
            for (i, line) in ordered.enumerated() {
                if v, i > 0, ordered[i - 1].text.last == line.text.first,
                    sharesCell(ordered[i - 1], line)
                {
                    text += line.text.dropFirst()
                } else {
                    text += line.text
                }
            }
            result.append(Dialogue(text: v ? cleanVertical(text) : text, box: box, vertical: v))
        }
        return readingOrder(result)
    }

    static func readingOrder(_ result: [Dialogue]) -> [Dialogue] {
        result.sorted {
            let rowA = Int($0.box.minY * 10)
            let rowB = Int($1.box.minY * 10)
            return rowA == rowB ? $0.box.maxX > $1.box.maxX : rowA < rowB
        }
    }
}
