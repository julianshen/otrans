import CoreGraphics
import Foundation

enum SmallLettering {
    /// A tapering run of small handwritten kana on an otherwise clean
    /// background. A candidate is only a location; the two reads must agree.
    static func trails(
        _ parts: [MangaDetector.Component], page: MangaImage, unit: Int, excluding: [MangaRect]
    ) -> [MangaRect] {
        let marks = parts.filter {
            let b = $0.box
            return b.w >= 3 && b.h >= 3 && b.w < unit * 2 && b.h < unit * 2 && $0.count * 5 >= b.w * b.h
                && b.y > page.height / 10 && b.bottom < page.height * 9 / 10
        }
        guard marks.count < 6000 else { return [] }
        var found = [MangaRect]()
        let compact = marks.map(\.box)
        for mark in marks {
            let b = mark.box
            guard b.w * 3 >= unit * 2, b.h * 3 >= unit * 2, b.w < unit * 3 / 2, b.h < unit * 3 / 2,
                b.h * 4 >= b.w * 3, b.w * 4 >= b.h * 3, mark.count * 5 < b.w * b.h * 3
            else { continue }
            let x = b.x - b.w / 3
            let y = b.y - b.h / 2
            let vicinity = MangaRect(x: x, y: y, w: b.w * 4, h: b.h * 5 / 2)
            guard y >= 0, vicinity.bottom <= page.height, x > page.width / 16,
                vicinity.right < page.width * 15 / 16,
                !excluding.contains(where: {
                    $0.x < vicinity.right && $0.right > x && $0.y < vicinity.bottom && $0.bottom > y
                })
            else { continue }
            var density = 0
            for row in y..<vicinity.bottom {
                for c in x..<vicinity.right where page.gray[row * page.width + c] < 175 { density += 1 }
                if density > b.w * b.h { break }
            }
            guard density <= b.w * b.h else { continue }
            let trailing = compact.filter {
                $0.x >= b.right && $0.right <= vicinity.right && $0.y >= y && $0.bottom <= vicinity.bottom
            }
            guard (2...10).contains(trailing.count),
                let last = trailing.max(by: { $0.right < $1.right }), last.right - b.x >= 2 * b.w,
                last.w < b.w, last.h < b.h,
                trailing.contains(where: { $0.x < b.right + b.w / 2 && $0.w >= b.w / 4 })
            else { continue }
            let top = min(b.y, trailing.map(\.y).min() ?? b.y)
            let bottom = max(b.bottom, trailing.map(\.bottom).max() ?? b.bottom)
            guard bottom - top <= b.h * 3 / 2 else { continue }
            let rect = MangaRect(x: b.x, y: top, w: last.right - b.x, h: bottom - top)
            if !found.contains(rect) { found.append(rect) }
            if found.count >= 3 { break }
        }
        return found
    }

    static func trusted(_ a: MangaReading, _ b: MangaReading) -> String? {
        guard let text = MangaSupplement.accepted(a, b), text.count >= 3,
            text.range(of: #"^[ァ-ヺー]+$"#, options: .regularExpression) != nil,
            (a.confidence + b.confidence).allSatisfy({ $0 >= 0.6 }), SoundEffect.gloss(text) != nil
        else { return nil }
        return text
    }
    /// Use foreground centroids rather than the aspect ratio alone. The
    /// direction has opposite sign to the drift in top-left image space.
    static func tilt(_ page: MangaImage, _ box: MangaRect) -> Double? {
        var total = 0.0
        var sx = 0.0
        var sy = 0.0
        var sxy = 0.0
        var syy = 0.0
        for y in 0..<box.h {
            var sum = 0
            var count = 0
            for x in 0..<box.w where page.gray[(box.y + y) * page.width + box.x + x] < 120 {
                sum += x
                count += 1
            }
            guard count >= 2, count * 4 < box.w * 3 else { continue }
            let x = Double(sum) / Double(count)
            let row = Double(y)
            total += 1
            sx += x
            sy += row
            sxy += x * row
            syy += row * row
        }
        guard total > Double(box.h) * 0.3, syy * total > sy * sy else { return nil }
        let radians = -atan((sxy * total - sx * sy) / (syy * total - sy * sy))
        guard abs(radians) > 0.145, abs(radians) < 0.93 else { return nil }
        return radians
    }

    static func consensus(_ reads: [MangaReading], original: MangaReading) -> String? {
        guard let first = reads.first, first.text != original.text, reads.count >= 2,
            first.text.range(of: #"^[ぁ-ヺー]{2,7}[!！?？]*$"#, options: .regularExpression) != nil,
            abs(first.text.count - original.text.count) <= 1,
            reads.allSatisfy({
                $0.text == first.text && $0.confidence.count == first.text.count
                    && $0.confidence.allSatisfy { $0 > 0.8 }
            }),
            (original.confidence.min() ?? 1) < 0.65
        else { return nil }
        return first.text
    }

    static func deskew(
        _ box: MangaRect, in page: MangaImage, image: CGImage, initial: MangaReading,
        decoder: MangaDecoder
    ) throws -> String? {
        guard box.h >= box.w, box.h <= box.w * 4, box.w >= 14, box.h <= min(400, page.height / 4),
            (initial.confidence.min() ?? 1) < 0.65,
            initial.text.range(of: #"^[ぁ-ヺー〈＜]{2,7}[!！?？]*$"#, options: .regularExpression) != nil
        else { return nil }
        let angles: [Double]
        if let estimate = tilt(page, box) {
            // Edge artwork tends to pull the axis towards the centre.
            angles = [estimate, estimate * 1.4]
        } else {
            guard box.w * 2 > box.h, (initial.confidence.min() ?? 1) < 0.45 else { return nil }
            angles = [.pi / 9, -.pi / 9]
        }
        var matches = Set<String>()
        for angle in angles {
            if let value = try rotated(
                box, in: page, image: image, angle: angle, initial: initial, decoder: decoder)
            {
                matches.insert(value)
            }
        }
        return matches.count == 1 ? matches.first : nil
    }

    private static func rotated(
        _ box: MangaRect, in page: MangaImage, image: CGImage, angle: Double,
        initial: MangaReading, decoder: MangaDecoder
    ) throws -> String? {
        let width = box.w + 20
        let height = box.h + 20
        guard
            let ctx = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
        else { return nil }
        ctx.translateBy(x: CGFloat(width) / 2, y: CGFloat(height) / 2)
        ctx.rotate(by: angle)
        ctx.draw(
            image,
            in: CGRect(
                x: -CGFloat(box.x) - CGFloat(box.w) / 2,
                y: CGFloat(box.y - page.height) + CGFloat(box.h) / 2, width: CGFloat(page.width),
                height: CGFloat(page.height)))
        guard let rotated = ctx.makeImage() else { return nil }
        let corrected = try MangaImage(rotated)
        let w = max(12, box.w - Int(Double(box.h) * abs(sin(angle)) * 0.76))
        let r = MangaRect(x: (width - w) / 2, y: 10, w: w, h: box.h)
        let reads = try [3, 7].map { try decoder.read(corrected, box: r, margin: $0) }
        return consensus(reads, original: initial)
    }
}
