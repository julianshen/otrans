import CoreML
import Foundation

/// PP-OCRv6_small_rec. One fixed, horizontal CTC strip at a time.
/// All inference runs inside the existing MangaOCR actor.
final class PaddleSmall {
    struct Cells {
        let x: Int
        let side: Int
        let starts: [Int]
    }

    private let model: MLModel
    private let dictionary: [String]

    init(root: URL) throws {
        dictionary = try JSONDecoder().decode(
            [String].self, from: Data(contentsOf: root.appendingPathComponent("paddle.json")))
        guard dictionary.count == 18710, dictionary.first == "blank" else { throw MangaError.offline }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuOnly
        model = try MLModel(
            contentsOf: root.appendingPathComponent("PaddleSmall.mlmodelc"), configuration: configuration)
    }

    static func decode(ids: [Int], scores: [Float], dictionary: [String]) throws -> MangaReading {
        guard ids.count == scores.count else { throw MangaError.badResponse }
        var text = ""
        var confidence = [Float]()
        var previous = 0
        for (id, p) in zip(ids, scores) {
            guard dictionary.indices.contains(id), p.isFinite, (0...1).contains(p) else {
                throw MangaError.badResponse
            }
            defer { previous = id }
            guard id != previous, id != 0, let glyph = dictionary[id].first, !glyph.isWhitespace else { continue }
            text.append(glyph)
            confidence.append(p)
        }
        guard text.count == confidence.count else { throw MangaError.badResponse }
        return MangaReading(text: text, confidence: confidence)
    }

    func read(_ page: MangaImage, cells: Cells, alternate: Bool = false) throws -> MangaReading {
        try Task.checkCancellation()
        let n = cells.starts.count
        if (21...48).contains(n) {
            var combined = MangaReading(text: "", confidence: [])
            let parts = (n + 19) / 20
            for i in 0..<parts {
                let range = (i * n / parts)..<((i + 1) * n / parts)
                let part = Cells(x: cells.x, side: cells.side, starts: Array(cells.starts[range]))
                let result = try read(page, cells: part, alternate: alternate)
                combined = MangaReading(text: combined.text + result.text,
                    confidence: combined.confidence + result.confidence)
            }
            return combined
        }
        let side = cells.side
        guard side > 0, side <= page.width, side <= page.height, cells.x >= 0,
            cells.x <= page.width - side, (1...20).contains(n),
            cells.starts.allSatisfy({ $0 >= 0 && $0 <= page.height - side })
        else { throw MangaError.badResponse }
        let plane = 48 * 960
        let input = try MLMultiArray(shape: [1, 3, 48, 960], dataType: .float32)
        let p = input.dataPointer.assumingMemoryBound(to: Float.self)
        let size = alternate ? 40 : 46
        let step = size + 2
        // White borders, normalized mid-gray padding after the last glyph.
        for y in 0..<48 {
            (p + y * 960).initialize(repeating: 1, count: step * n)
            (p + y * 960 + step * n).initialize(repeating: 0, count: 960 - step * n)
        }
        // Reflow top-to-bottom as left-to-right, keeping the glyphs upright.
        let coords = (0..<size).map { i -> (Int, Int, Float) in
            let v = max(0, (Float(i) + 0.5) * Float(side) / Float(size) - 0.5)
            return (Int(v), min(side - 1, Int(v) + 1), v - floor(v))
        }
        for (k, top) in cells.starts.enumerated() {
            for (j, y) in coords.enumerated() {
                let a = (top + y.0) * page.width + cells.x
                let b = (top + y.1) * page.width + cells.x
                let offset = (j + (48 - size) / 2) * 960 + k * step + 1
                for (i, x) in coords.enumerated() {
                    let u = Float(page.gray[a+x.0]) * (1-x.2) + Float(page.gray[a+x.1]) * x.2
                    let v = Float(page.gray[b+x.0]) * (1-x.2) + Float(page.gray[b+x.1]) * x.2
                    let gray = (u * (1-y.2) + v * y.2) / 255
                    p[offset+i] = 2 * (alternate ? sqrt(gray) : gray) - 1
                }
            }
        }
        for channel in 1...2 { (p + plane * channel).initialize(from: p, count: plane) }
        let features = try MLDictionaryFeatureProvider(dictionary: ["pixels": input])
        let result = try model.prediction(from: features)
        guard let ids = result.featureValue(for: "ids")?.multiArrayValue, ids.dataType == .int32,
            ids.shape == [1, 120] else { throw MangaError.badResponse }
        let scores = try result.tensor("scores", [1, 120])
        return try Self.decode(
            ids: (0..<120).map { ids[$0].intValue }, scores: (0..<120).map { scores[$0].floatValue },
            dictionary: dictionary)
    }
}
