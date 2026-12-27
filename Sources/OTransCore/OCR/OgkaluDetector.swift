import CoreML
import Foundation


/// Distinguish the bubble outline from the actual text crop.
struct OgkaluDetector {
    static let url = LocalModels.directory("Experimental").appendingPathComponent("Ogkalu.mlmodelc")
    static var installed: Bool {
        FileManager.default.isReadableFile(atPath: url.appendingPathComponent("coremldata.bin").path)
    }
    let model: MLModel
    init() throws {
        let config = MLModelConfiguration()
        config.computeUnits = .cpuAndGPU
        model = try MLModel(
            contentsOf: Self.url,
            configuration: config)
    }

    struct Hit {
        let label: Int
        let score: Float
        let box: CGRect
    }

    static func decode(_ scores: [Float], _ boxes: [Float], in band: CGRect) throws -> [Hit] {
        guard scores.count == 900, boxes.count == 1200 else { throw MangaError.badResponse }
        var candidates = [Hit]()
        for i in 0..<300 {
            let s = scores[(3*i)..<(3*i+3)]
            let q = boxes[(4*i)..<(4*i+4)]
            guard s.allSatisfy(\.isFinite), q.allSatisfy(\.isFinite) else { throw MangaError.badResponse }
            guard let best = s.indices.max(by: { s[$0] < s[$1] }), scores[best] >= 0.5 else { continue }
            let w = CGFloat(boxes[4*i+2]) * band.width
            let h = CGFloat(boxes[4*i+3]) * band.height
            guard w > 0, h > 0 else { continue }
            let x = band.minX + CGFloat(boxes[4*i]) * band.width - w/2
            let y = band.minY + CGFloat(boxes[4*i+1]) * band.height - h/2
            let crop = CGRect(x: x, y: y, width: w, height: h).integral.intersection(band)
            guard !crop.isNull, min(crop.width, crop.height) >= 7 else { continue }
            candidates.append(Hit(label: best % 3, score: scores[best], box: crop))
        }
        var hits = [Hit]()
        for c in candidates.sorted(by: { $0.score > $1.score }) {
            if hits.contains(where: { h in
                guard (h.label == 0) == (c.label == 0) else { return false }
                let overlap = h.box.intersection(c.box)
                let shared = overlap.width * overlap.height
                return shared > 0.65 * (h.box.width*h.box.height + c.box.width*c.box.height - shared)
            }) { continue }
            hits.append(c)
        }
        return hits
    }

    func predict(_ page: MangaImage) throws -> [Hit] {
        let b = page.band()
        let input = try page.tensor(b, w: 640, h: 640, detector: true, sideOverride: 640)
        let prediction = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["page": input]))
        func values(_ name: String, _ count: Int) throws -> [Float] {
            let tensor = try prediction.tensor(name, [1, 300, count])
            return tensor.withUnsafeBytes { Array($0.bindMemory(to: Float.self).prefix(300 * count)) }
        }
        return try Self.decode(values("scores", 3), values("boxes", 4),
                               in: CGRect(x: b.x, y: b.y, width: b.w, height: b.h))
    }
}
