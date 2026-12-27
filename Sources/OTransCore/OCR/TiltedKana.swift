import CoreGraphics
import Foundation

extension JapaneseOCR {
    // In hand lettering the column can be slanted while the glyphs stay upright.
    // Only retry unusually wide, short, vertical katakana with a repeated sound.
    static func retryTiltedKana(_ line: TextLine, in image: CGImage) throws -> TextLine {
        let box = line.box
        guard line.vertical, (5...8).contains(line.text.count), box.width >= 32,
            box.width > box.height * 1.65 / CGFloat(line.text.count),
            line.text.range(of: "^[ァ-ヺー]+$", options: .regularExpression) != nil,
            line.text.range(of: #"([ァ-ヺ])\1"#, options: .regularExpression) != nil,
            let crop = image.cropping(to: box.insetBy(dx: -1, dy: -2)),
            let ctx = CGContext(
                data: nil, width: 350, height: 600, bitsPerComponent: 8, bytesPerRow: 1400,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return line }
        let scale = min(3, 480 / CGFloat(crop.height), 275 / CGFloat(crop.width))
        let w = CGFloat(crop.width) * scale
        let h = CGFloat(crop.height) * scale
        for angle in [20.0, -20.0] {
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: 350, height: 600))
            ctx.saveGState()
            ctx.translateBy(x: 175, y: 300)
            ctx.rotate(by: angle * .pi / 180)
            ctx.draw(crop, in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
            ctx.restoreGState()
            guard let frame = ctx.makeImage() else { continue }
            guard let alternatives = try? lines(in: frame) else {
                try Task.checkCancellation()
                continue
            }
            for alt in alternatives where alt.text.count == line.text.count {
                guard
                    alt.text.last == line.text.last || Set([alt.text.last, line.text.last]) == Set(["ン", "ッ"])
                else { continue }
                // Require a longer repeated run in the middle agreeing with the original.
                // Retain the original ending if the two passes disagree on ン vs. ッ.
                let middle = alt.text.dropFirst().dropLast()
                guard middle.count >= 3, Set(middle).count == 1,
                    let repeated = middle.first,
                    String(repeated).range(of: "[ァ-ヺ]", options: .regularExpression) != nil,
                    line.text.dropLast().suffix(middle.count - 1) == middle.dropFirst(),
                    let initial = alt.text.first,
                    String(initial).range(of: "[ァ-ヺ]", options: .regularExpression) != nil
                else { continue }
                return TextLine(
                    text: String(alt.text.dropLast()) + line.text.suffix(1), box: box, vertical: true)
            }
        }
        return line
    }
}
