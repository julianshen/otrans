import CoreGraphics
import Foundation

/// On sparse pages ask the native text detector for possible missed areas.
/// The transcript must come from two independent Manga OCR crops. In
/// particular, do not use Vision's guesses at irregularly drawn kana.
enum MangaSupplement {
    static func accepted(_ a: MangaReading, _ b: MangaReading) -> String? {
        guard a.text == b.text, a.text.count >= 2,
            [a, b].allSatisfy({
                $0.confidence.count == a.text.count && $0.confidence.allSatisfy { $0 >= 0.4 }
            })
        else { return nil }
        return a.text
    }

    static func elongated(_ a: String, _ b: String) -> String? {
        guard a.first == b.first, a.count >= 5, b.count >= 5 else { return nil }
        let common = String(zip(a, b).prefix { $0 == $1 }.map { $0.0 })
        guard
            let range = common.range(
                of: #"^([ァ-ヺ]{1,2})([アイウエオァィゥェォ])\2{2,}"#,
                options: .regularExpression)
        else { return nil }
        let sound = String(common[range])
        return SoundEffect.gloss(sound) == nil ? nil : sound
    }

    // Diagonal lettering can be segmented into several short vertical
    // runs. Combine only end-to-end runs of similar pitch, never neighbors.
    static func joinedColumns(_ boxes: [CGRect]) -> [TextLine] {
        var result = [TextLine]()
        for top in boxes.prefix(40) {
            for bottom in boxes.prefix(40) {
                let unit = min(top.width, bottom.width)
                let gap = bottom.minY - top.maxY
                guard unit > 0, max(top.width, bottom.width) < 1.5 * unit,
                    top.height >= unit * 2, bottom.height >= unit * 2,
                    gap >= 0, gap <= unit * 0.6, abs(top.midX - bottom.midX) <= unit * 0.85
                else { continue }
                result.append(TextLine(text: "", box: top.union(bottom), vertical: true))
            }
        }
        return result
    }

    static func recover(
        proposals: [TextLine], _ groups: [Dialogue], image: CGImage, page: MangaImage, scale: CGFloat,
        decoder: MangaDecoder
    ) throws -> [Dialogue] {
        let size = CGSize(width: image.width, height: image.height)
        let norm = CGAffineTransform(scaleX: 1 / size.width, y: 1 / size.height)
        var output = groups
        var budget = 5
        for line in proposals {
            let box = line.box.integral.intersection(CGRect(origin: .zero, size: size))
            guard !box.isNull, min(box.width, box.height) >= 22 * scale,
                max(box.width, box.height) >= 64 * scale,
                ReadingArea.includes(line, size: size, scale: scale)
            else { continue }
            let pos = box.applying(norm)
            let overlap = output.indices.filter { output[$0].box.intersects(pos) }
            let wide = box.width > 2 * box.height
            let earlier = overlap.first
            if let i = earlier {
                let old = output[i].box
                guard wide, overlap.count == 1, !output[i].vertical,
                    pos.width > old.width * 1.08, pos.width < old.width * 1.8,
                    old.intersection(pos).width >= old.width * 0.9,
                    old.intersection(pos).height >= old.height * 0.75
                else { continue }
            }
            let rect = MangaRect(x: Int(box.minX), y: Int(box.minY), w: Int(box.width), h: Int(box.height))
            guard budget > 0 else { break }
            budget -= 1
            let margin = max(2, min(rect.w, rect.h) / 30)
            let a = try decoder.read(page, box: rect, margin: margin)
            let b = try decoder.read(page, box: rect, margin: max(2 * margin, min(rect.w, rect.h) / 12))
            let exact = accepted(a, b)
            let strong = (a.confidence + b.confidence).allSatisfy { $0 > 0.8 }
            if let i = earlier {
                let old = output[i]
                guard let text = exact, strong, text.count > old.text.count,
                    text.hasPrefix(old.text) || text.hasSuffix(old.text)
                else { continue }
                output[i] = Dialogue(text: text, box: old.box.union(pos))
            } else if let text = exact, wide, strong,
                text.range(of: #"^[0-9０-９]+[一-龯]{1,4}$"#, options: .regularExpression) != nil
            {
                output.append(Dialogue(text: text, box: pos))
            } else if let word = (line.text.isEmpty ? nil : exact) ?? elongated(a.text, b.text),
                SoundEffect.gloss(word) != nil
            {
                var result = Dialogue(text: word, box: pos, vertical: box.height > box.width)
                result.isSoundEffect = true
                output.append(result)
            }
        }
        return output
    }
}
