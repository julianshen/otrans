import CoreGraphics
import Foundation

/// Work in screenshot pixels. Use points for window chrome so Retina and 1x behave alike.
struct ReadingArea {
    let size: CGSize
    let scale: CGFloat
    let gray: CGContext?

    init(image: CGImage, scale: CGFloat) {
        size = CGSize(width: image.width, height: image.height)
        self.scale = scale
        gray = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
        gray?.draw(image, in: CGRect(origin: .zero, size: size))
    }

    func includes(_ line: TextLine) -> Bool {
        Self.includes(line, size: size, scale: scale)
    }

    static func includes(_ line: TextLine, size: CGSize, scale: CGFloat) -> Bool {
        let r = line.box
        // Keep long vertical text near the edge, but drop short icon labels and navigation strips.
        let top = min(96 * scale, size.height * 0.105)
        let bottom = min(56 * scale, size.height * 0.065)
        let edge = r.midY < top || r.midY > size.height - bottom
        // Reflowing large artwork that straddles the browser toolbar can
        // produce isolated pairs of kanji. Retain longer columns near the edge.
        if r.minY < top * 0.65, r.width > 40 * scale, line.text.count <= 2,
            line.text.range(of: "^[一-龯]+$", options: .regularExpression) != nil
        {
            return false
        }
        if edge && (!line.vertical || r.height < 44 * scale) { return false }
        if !line.vertical && (r.midX < 0.035 * size.width || r.midX > 0.965 * size.width)
            && line.text.count < 4
        {
            return false
        }
        return true
    }

    // A speech balloon outline crosses nearly every scanline in the gutter between two columns.
    func hasDivider(_ a: TextLine, _ b: TextLine) -> Bool {
        guard let gray, let pixels = gray.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        let p = a.box
        let q = b.box
        // A short right-aligned heading can have a larger horizontal
        // offset than its distance to the paragraph below the rule.
        let stacked = !a.vertical && min(p.maxX, q.maxX) - max(p.minX, q.minX) > min(p.width, q.width) * 0.5
        let acrossX =
            !stacked
            && (abs(p.midX - q.midX) > abs(p.midY - q.midY)
                || (a.vertical && p.maxY > q.minY && q.maxY > p.minY))
        func axis(_ r: CGRect) -> CGRect {
            acrossX ? r : CGRect(x: r.minY, y: r.minX, width: r.height, height: r.width)
        }
        let u = axis(p)
        let v = axis(q)
        let start = max(0, Int(min(u.maxX, v.maxX).rounded(.up)))
        let end = min(acrossX ? gray.width : gray.height, Int(max(u.minX, v.minX).rounded(.down)))
        let low = max(0, Int(max(u.minY, v.minY).rounded(.up)))
        let high = min(acrossX ? gray.height : gray.width, Int(min(u.maxY, v.maxY)))
        guard end - start >= 2, high - low >= 4 else { return false }
        var hits = 0
        for i in low..<high {
            for j in start..<end {
                let offset = acrossX ? i * gray.bytesPerRow + j : j * gray.bytesPerRow + i
                if pixels[offset] < 145 {
                    hits += 1
                    break
                }
            }
        }
        return hits * 4 >= (high - low) * 3
    }
}
