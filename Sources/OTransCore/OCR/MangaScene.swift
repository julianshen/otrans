import CoreML
import Foundation

/// A single page in screenshot pixel coordinates. IDs have page-local scope.
struct MangaScene {
    struct Instance {
        enum Kind: Int { case character, panel, bubble }
        let kind: Kind
        let box: CGRect
        let score: Float
        // The mask is stored on the 256-square prototype grid, cropped to its box.
        let grid: CGRect
        let pixels: [UInt8]

        func coverage(_ rect: CGRect, band: MangaRect) -> CGFloat {
            guard box.intersects(rect), !rect.isEmpty else { return 0 }
            let factor = 256 / CGFloat(max(band.w, band.h))
            var hits = 0
            for y in 0..<9 {
                for x in 0..<9 {
                    let u = (rect.minX - CGFloat(band.x) + rect.width * (CGFloat(x) + 0.5) / 9) * factor
                    let v = (rect.minY - CGFloat(band.y) + rect.height * (CGFloat(y) + 0.5) / 9) * factor
                    let i = Int(floor(u)) - Int(grid.minX)
                    let j = Int(floor(v)) - Int(grid.minY)
                    if i >= 0, j >= 0, i < Int(grid.width), j < Int(grid.height) {
                        hits += Int(pixels[j * Int(grid.width) + i])
                    }
                }
            }
            return CGFloat(hits) / 81
        }
    }

    let band: MangaRect
    let objects: [Instance]
    let words: [SpeechLink.Word]

    static func detect(_ page: MangaImage, scene: MLModel, link: MLModel) throws -> MangaScene {
        let band = page.band()
        let f = 1024.0 / Double(max(band.w, band.h))
        let x = try page.tensor(
            band, w: max(1, Int((Double(band.w) * f).rounded())),
            h: max(1, Int((Double(band.h) * f).rounded())), detector: true)
        let result = try scene.prediction(from: MLDictionaryFeatureProvider(dictionary: ["page": x]))
        let pred = try result.tensor("instances", [1, 39, 21504])
        let masks = try result.tensor("masks", [1, 32, 256, 256])
        let objects = try decode(pred, masks, band)
        try Task.checkCancellation()
        guard objects.contains(where: { $0.kind == .bubble }) else {
            return MangaScene(band: band, objects: objects, words: [])
        }
        let words = try SpeechLink.detect(page, band: band, model: link, objects: objects)
        return MangaScene(band: band, objects: objects, words: words)
    }

    private static func decode(_ pred: MLMultiArray, _ masks: MLMultiArray, _ band: MangaRect) throws
        -> [Instance]
    {
        defer { withExtendedLifetime((pred, masks)) {} }
        let p = pred.dataPointer.assumingMemoryBound(to: Float.self)
        let m = masks.dataPointer.assumingMemoryBound(to: Float.self)
        let n = 21504
        var candidates = [(index: Int, kind: Instance.Kind, score: Float)]()
        for i in 0..<n {
            var k = 0
            for j in 1...2 where p[(4 + j) * n + i] > p[(4 + k) * n + i] { k = j }
            let score = p[(4 + k) * n + i]
            if score >= 0.4 { candidates.append((i, Instance.Kind(rawValue: k)!, score)) }
        }
        let units = CGFloat(max(band.w, band.h)) / 1024
        var kept = [Instance]()
        for (i, kind, score) in candidates.sorted(by: { $0.score > $1.score }).prefix(1024) {
            try Task.checkCancellation()
            if kept.count >= 80 { break }
            let w = CGFloat(p[i + 2 * n])
            let h = CGFloat(p[i + 3 * n])
            let x = CGFloat(p[i]) - w / 2
            let y = CGFloat(p[i + n]) - h / 2
            guard x.isFinite, y.isFinite, w > 4, h > 4, w < 2048, h < 2048 else { continue }
            let box = CGRect(
                x: CGFloat(band.x) + x * units, y: CGFloat(band.y) + y * units, width: w * units,
                height: h * units
            )
            .intersection(band.rect)
            guard !box.isEmpty, !kept.contains(where: { $0.kind == kind && $0.box.overlap(box) > 0.52 })
            else { continue }
            let grid = CGRect(x: x / 4, y: y / 4, width: w / 4, height: h / 4).integral
                .intersection(CGRect(x: 0, y: 0, width: 256, height: 256))
            guard !grid.isEmpty else { continue }
            let stride = Int(grid.width)
            let rows = Int(grid.height)
            var logits = [Float](repeating: 0, count: stride * rows)
            for c in 0..<32 {
                let a = p[(7 + c) * n + i]
                for row in 0..<rows {
                    let base = c * 65536 + (row + Int(grid.minY)) * 256 + Int(grid.minX)
                    for j in 0..<stride { logits[row * stride + j] += a * m[base + j] }
                }
            }
            let mask: [UInt8] = logits.map { $0 > 0 ? 1 : 0 }
            guard mask.contains(1) else { continue }
            kept.append(Instance(kind: kind, box: box, score: score, grid: grid, pixels: mask))
        }
        return kept
    }
}

extension MangaRect {
    var rect: CGRect { CGRect(x: x, y: y, width: w, height: h) }
}

extension CGRect {
    var sceneArea: CGFloat { isEmpty ? 0 : width * height }
    func overlap(_ other: CGRect) -> CGFloat {
        let common = intersection(other).sceneArea
        return common / max(1, sceneArea + other.sceneArea - common)
    }
}
