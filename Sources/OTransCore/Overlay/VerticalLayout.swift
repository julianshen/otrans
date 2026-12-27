import AppKit

/// Upright character cells in a flipped AppKit view. Grow downward, then start a column to the left.
struct VerticalLayout {
    struct Glyph {
        let text: String
        let center: CGPoint
    }
    let glyphs: [Glyph]
    let pitch: CGFloat

    private static let forms: [Character: Character] = [
        "「": "﹁", "」": "﹂", "『": "﹃", "』": "﹄", "（": "︵", "）": "︶",
        "【": "︻", "】": "︼", "《": "︽", "》": "︾", "…": "︙", "—": "︱",
        "，": "︐", "。": "︒", "、": "︑", "：": "︓", "；": "︔", "！": "︕", "？": "︖",
    ]

    init(text: String, bounds: CGRect) {
        let chars = text.filter { !$0.isNewline && !$0.isWhitespace }.map { Self.forms[$0] ?? $0 }
        var best: CGFloat = 0
        var rows = 1
        for columns in 1...max(1, chars.count) {
            let needed = max(1, (chars.count + columns - 1) / columns)
            let cell = min(52, bounds.height / CGFloat(needed), bounds.width / CGFloat(columns))
            if cell > best {
                best = cell
                rows = needed
            }
        }
        let columns = (chars.count + rows - 1) / rows
        let x = bounds.midX + CGFloat(columns - 1) * best / 2
        let y = bounds.midY - CGFloat(rows - 1) * best / 2
        pitch = best
        glyphs = chars.enumerated().map { index, char in
            Glyph(
                text: String(char),
                center: CGPoint(x: x - CGFloat(index / rows) * best, y: y + CGFloat(index % rows) * best))
        }
    }

    @MainActor func draw() {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont(name: "PingFangTC-Medium", size: pitch * 0.89)
                ?? NSFont.systemFont(ofSize: pitch * 0.89),
            .foregroundColor: NSColor.black,
        ]
        for glyph in glyphs {
            let label = NSAttributedString(string: glyph.text, attributes: attrs)
            let size = label.size()
            label.draw(at: CGPoint(x: glyph.center.x - size.width / 2, y: glyph.center.y - size.height / 2))
        }
    }
}
