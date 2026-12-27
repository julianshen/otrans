import Foundation

/// The white interior around the lettering, in screenshot pixels. Unbounded
/// paper, clipped panels and isolated holes inside glyphs are not balloons.
struct BalloonOutline {
    let bounds: CGRect
    let seed: Int
    let tail: Int  // -1 left, 1 right, 0 ambiguous

    static func find(in page: MangaImage, box: CGRect) -> Self? {
        let w = page.width, h = page.height
        let rect = box.applying(.init(scaleX: CGFloat(w), y: CGFloat(h))).integral
        let area = Int(rect.width * rect.height)
        guard area > 120, area < w * h / 7, rect.minX > 0, rect.minY > 0,
            rect.maxX < CGFloat(w), rect.maxY < CGFloat(h) else { return nil }

        // Pick the largest white component crossing the box. Bounds limit
        // work even when the artwork or the browser background is white.
        let pad = min(140, max(36, Int(max(rect.width, rect.height) * 0.85)))
        let x0 = max(0, Int(rect.minX) - pad), y0 = max(0, Int(rect.minY) - pad)
        let x1 = min(w, Int(rect.maxX) + pad), y1 = min(h, Int(rect.maxY) + pad)
        let stride = x1 - x0
        guard stride * (y1 - y0) <= 550_000 else { return nil }
        var seen = [Bool](repeating: false, count: stride * (y1 - y0))
        var queue = [Int]()
        let sample = max(2, min(Int(rect.width), Int(rect.height)) / 5)
        for y in Swift.stride(from: Int(rect.minY), to: Int(rect.maxY), by: sample) {
            for x in Swift.stride(from: Int(rect.minX), to: Int(rect.maxX), by: sample) {
                let start = (y - y0) * stride + x - x0
                guard !seen[start], page.gray[y*w+x] >= 210 else { continue }
                seen[start] = true
                queue.removeAll(keepingCapacity: true)
                queue.append(start)
                var head = 0, inside = 0, key = Int.max
                var left = x, right = x, top = y, bottom = y
                var clipped = false
                while head < queue.count {
                    let u = queue[head]
                    head += 1
                    let px = x0 + u % stride, py = y0 + u / stride
                    if px == x0 || px == x1 - 1 || py == y0 || py == y1 - 1 {
                        clipped = true
                        continue
                    }
                    let offset = py * w + px
                    key = min(key, offset)
                    if rect.contains(CGPoint(x: px, y: py)) { inside += 1 }
                    left = min(left, px)
                    right = max(right, px)
                    top = min(top, py)
                    bottom = max(bottom, py)
                    func visit(_ index: Int, _ pixel: Int) {
                        if !seen[index] && page.gray[pixel] >= 210 {
                            seen[index] = true
                            queue.append(index)
                        }
                    }
                    visit(u-1, offset-1)
                    visit(u+1, offset+1)
                    visit(u-stride, offset-w)
                    visit(u+stride, offset+w)
                }
                if clipped && inside * 2 >= area { return nil }
                let width = right - left + 1, height = bottom - top + 1
                guard !clipped, inside * 2 > area, queue.count > area,
                    queue.count * 2 > width * height, width * height < w * h / 8,
                    width > 18, height > 18 else { continue }
                let bounds = CGRect(x: left, y: top, width: width, height: height)
                // Look for a narrow off-centre extension below the body.
                // A flat base, symmetric oval or rectangular caption abstains.
                let depth = max(4, height / 10)
                let tip = queue.filter { $0 / stride + y0 > bottom - depth }.map { $0 % stride + x0 }
                var tail = 0
                if let lo = tip.min(), let hi = tip.max(), (hi - lo) * 3 < width,
                    abs(lo + hi - left - right) * 2 > width {
                    tail = lo + hi < left + right ? -1 : 1
                }
                return Self(bounds: bounds, seed: key, tail: tail)
            }
        }
        return nil
    }
}
