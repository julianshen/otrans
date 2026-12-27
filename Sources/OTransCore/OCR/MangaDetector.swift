import CoreML
import Foundation

extension MLFeatureProvider {
    func tensor(_ name: String, _ shape: [Int]) throws -> MLMultiArray {
        guard let a = featureValue(for: name)?.multiArrayValue,
            a.dataType == .float32, a.shape.map({ $0.intValue }) == shape
        else { throw MangaError.badResponse }
        var stride = 1
        for i in shape.indices.reversed() {
            guard shape[i] == 1 || a.strides[i].intValue == stride else { throw MangaError.badResponse }
            stride *= shape[i]
        }
        return a
    }
}

struct MangaDetector {
    let model: MLModel
    struct Block {
        let box: MangaRect
        let vertical: Bool
        // A line-mask supplement has no block probability.
        var score: Float? = nil
        var staggered = false
    }
    struct Component {
        let box: MangaRect
        let count: Int
    }

    // Eight-connected components in the detector's line probability map.
    static func components(_ pixels: UnsafePointer<Float>, stride: Int, in r: MangaRect, threshold: Float)
        -> [Component]
    {
        var seen = [Bool](repeating: false, count: r.w * r.h)
        var result = [Component]()
        var queue = [Int]()
        for y in 0..<r.h {
            for x in 0..<r.w {
                let k = y * r.w + x
                guard !seen[k], pixels[(y + r.y) * stride + x + r.x] > threshold else { continue }
                var left = x
                var right = x
                var top = y
                var bottom = y
                var count = 0
                queue.append(k)
                seen[k] = true
                while let i = queue.popLast() {
                    let px = i % r.w
                    let py = i / r.w
                    left = min(left, px)
                    right = max(right, px)
                    top = min(top, py)
                    bottom = max(bottom, py)
                    count += 1
                    for b in max(0, py - 1)...min(r.h - 1, py + 1) {
                        for a in max(0, px - 1)...min(r.w - 1, px + 1) {
                            let j = b * r.w + a
                            if !seen[j] && pixels[(b + r.y) * stride + a + r.x] > threshold {
                                seen[j] = true
                                queue.append(j)
                            }
                        }
                    }
                }
                if count > 10 {
                    result.append(
                        Component(
                            box: MangaRect(
                                x: left + r.x, y: top + r.y, w: right - left + 1, h: bottom - top + 1),
                            count: count))
                }
            }
        }
        return result
    }

    static func supplement(_ components: [Component], boxes: inout [MangaRect]) {
        for c in components {
            if boxes.count >= 64 { break }
            let r = c.box
            let small = min(r.w, r.h)
            guard small >= 8, max(r.w, r.h) >= 4 * small, Double(c.count) >= 0.58 * Double(r.w * r.h) else {
                continue
            }
            let m = Int((0.8 * Double(small)).rounded(.toNearestOrEven))
            guard
                !boxes.contains(where: {
                    r.x < $0.right + m && r.right > $0.x - m && r.y < $0.bottom + m && r.bottom > $0.y - m
                })
            else { continue }
            boxes.append(MangaRect(x: r.x - m, y: r.y - m, w: r.w + 2 * m, h: r.h + 2 * m))
        }
    }

    private func proposals(_ blocks: MLMultiArray) -> [(Float, MangaRect)] {
        let p = blocks.dataPointer.assumingMemoryBound(to: Float.self)
        var candidates = [(Float, CGRect)]()
        for i in 0..<64512 {
            let a = p.advanced(by: i * 7)
            let score = a[4] * max(a[5], a[6])
            guard score > 0.38, a[2] > 0, a[3] > 0, abs(a[0]) < 4096, abs(a[1]) < 4096, a[2] < 4096, a[3] < 4096
            else { continue }
            candidates.append(
                (
                    score,
                    CGRect(
                        x: CGFloat(a[0] - a[2] / 2), y: CGFloat(a[1] - a[3] / 2), width: CGFloat(a[2]),
                        height: CGFloat(a[3]))
                ))
        }
        var kept = [(Float, CGRect)]()
        for (score, r) in candidates.sorted(by: { $0.0 > $1.0 }) {
            if kept.contains(where: { _, other in
                let shared = r.intersection(other)
                guard !shared.isNull else { return false }
                let area = shared.width * shared.height
                return area > 0.38 * (r.width * r.height + other.width * other.height - area)
            }) {
                continue
            }
            kept.append((score, r))
            if kept.count == 64 { break }
        }
        func rounded(_ n: CGFloat) -> Int { Int(n.rounded(.toNearestOrEven)) }
        return kept.map { score, r in
            (score, MangaRect(x: rounded(r.minX), y: rounded(r.minY), w: rounded(r.width), h: rounded(r.height)))
        }
    }

    func detect(_ page: MangaImage) throws -> [Block] {
        let crop = page.band()
        let ratio = 1024.0 / Double(max(crop.w, crop.h))
        func rounded(_ val: Double) -> Int { Int(val.rounded(.toNearestOrEven)) }
        let w = max(1, rounded(Double(crop.w) * ratio))
        let h = max(1, rounded(Double(crop.h) * ratio))
        let tensor = try page.tensor(crop, w: w, h: h, detector: true)
        let result = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["images": tensor]))
        let scored = proposals(try result.tensor("blocks", [1, 64512, 7]))
        var boxes = scored.map { $0.1 }
        let lines = try result.tensor("lines", [1, 1, 1024, 1024])
        defer { withExtendedLifetime(lines) {} }
        let p = lines.dataPointer.assumingMemoryBound(to: Float.self)
        Self.supplement(
            Self.components(p, stride: 1024, in: MangaRect(x: 0, y: 0, w: w, h: h), threshold: 0.45),
            boxes: &boxes)
        var groups = [Block]()
        for (index, b) in boxes.enumerated() {
            let r = b.clipped(to: w, h)
            guard min(r.w, r.h) >= 7 else { continue }
            var direction = 0
            let lines = Self.components(p, stride: 1024, in: r, threshold: 0.3)
            for c in lines {
                if max(c.box.w, c.box.h) * 10 >= 14 * min(c.box.w, c.box.h) {
                    direction += c.box.h > c.box.w ? c.count : -c.count
                }
            }
            let vertical = direction == 0 ? b.h * 100 >= 85 * b.w : direction > 0
            let x = rounded(Double(r.x) / ratio)
            let y = rounded(Double(r.y) / ratio)
            let box = MangaRect(
                x: x + crop.x, y: y, w: rounded(Double(r.right) / ratio) - x,
                h: rounded(Double(r.bottom) / ratio) - y
            ).clipped(to: page.width, page.height)
            if min(box.w, box.h) > 0 && page.visible(box) {
                groups.append(Block(box: box, vertical: vertical,
                    score: index < scored.count ? scored[index].0 : nil,
                    staggered: vertical && HybridDetection.staggered(lines, in: r)))
            }
        }
        return groups
    }
}
