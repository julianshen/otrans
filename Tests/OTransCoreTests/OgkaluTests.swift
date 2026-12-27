import CoreText
import ImageIO
import OTransMLX
import XCTest
@testable import OTransCore

final class OgkaluTests: XCTestCase {
    func testCoordinatesAndClassSuppression() throws {
        let band = CGRect(x: 110, y: 8, width: 400, height: 800)
        var boxes = [Float](repeating: 0, count: 1200)
        var scores = [Float](repeating: 0, count: 900)
        scores[0] = 0.9
        scores[4] = 0.91
        scores[8] = 0.75
        scores[11] = 0.49
        for i in 0..<4 { boxes.replaceSubrange(4*i..<4*i+4, with: [0, 0.5, 0.25, 0.125]) }
        let hits = try OgkaluDetector.decode(scores, boxes, in: band)
        XCTAssertEqual(hits.map(\.label), [1, 0])
        XCTAssertEqual(hits.first?.box, CGRect(x: 110, y: 358, width: 50, height: 100))
        scores[2] = .nan
        XCTAssertThrowsError(try OgkaluDetector.decode(scores, boxes, in: band))
        XCTAssertThrowsError(try OgkaluDetector.decode([], [], in: band))
    }
}

extension OgkaluTests {
    // Explicitly opt in. Neither the source pixels nor recognized text are logged.
    func testLocalComparison() async throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["OTRANS_OGKALU_E2E"] == "1")
        let image: CGImage
        if let path = env["OTRANS_COMPARE_IMAGE"] {
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil))
            image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        } else {
            image = try sampleBubbles()
        }
        let candidate = try OgkaluDetector()
        try await MangaOCR.shared.verify()
        try await HyMLX.shared.verify()
        let clock = ProcessInfo.processInfo
        for useNew in [false, true, true, false] {
            var detected = 0
            var bubbleCount = 0
            var detectTime = 0.0
            let start = clock.systemUptime
            let rows = try await MangaOCR.shared.recognize(image, scale: 1, detect: { page, original in
                let begin = clock.systemUptime
                let blocks: [MangaDetector.Block]
                if useNew {
                    let hits = try candidate.predict(page)
                    bubbleCount = hits.filter { $0.label == 0 }.count
                    blocks = OgkaluDetector.blocks(hits, page: page)
                } else {
                    blocks = try original.detect(page)
                }
                detected = blocks.count
                detectTime = clock.systemUptime - begin
                return blocks
            })
            let ocrEnd = clock.systemUptime
            var names = ReadingNames()
            names.observe(rows.map(\.text))
            let translated = try await HyMLX.shared.translate(rows, names: names)
            let finish = clock.systemUptime
            XCTAssertEqual(rows.map(\.box), translated.map(\.box))
            print(useNew ? "ogkalu" : "CTD", "blocks", detected, "rows", rows.count,
                  "detect_s", detectTime, "ocr_s", ocrEnd-start, "mt_s", finish-ocrEnd)
            if useNew && env["OTRANS_COMPARE_IMAGE"] == nil {
                XCTAssertGreaterThanOrEqual(bubbleCount, 2)
                XCTAssertGreaterThanOrEqual(rows.filter(\.vertical).count, 2)
                for x in [180, 470] {
                    let p = CGPoint(x: CGFloat(x)/640, y: 0.5)
                    XCTAssertTrue(rows.contains { $0.box.contains(p) })
                }
            }
        }
    }

    private func sampleBubbles() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 640, height: 640, bitsPerComponent: 8,
            bytesPerRow: 640, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        context.setFillColor(gray: 0.68, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 640, height: 640))
        let font = CTFontCreateWithName("HiraginoSans-W3" as CFString, 25, nil)
        for (x, line) in [(180, "明日は晴れるかな"), (470, "駅で待ってるよ")] {
            let oval = CGRect(x: x-80, y: 155, width: 160, height: 330)
            context.setFillColor(gray: 1, alpha: 1)
            context.fillEllipse(in: oval)
            context.strokeEllipse(in: oval)
            context.setFillColor(gray: 0, alpha: 1)
            for (i, c) in line.enumerated() {
                context.textPosition = CGPoint(x: x-12, y: 405-30*i)
                let label = NSAttributedString(string: String(c), attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font])
                CTLineDraw(CTLineCreateWithAttributedString(label), context)
            }
        }
        return try XCTUnwrap(context.makeImage())
    }
}

private extension OgkaluDetector {
    static func blocks(_ hits: [Hit], page: MangaImage) -> [MangaDetector.Block] {
        Array(hits.filter { $0.label != 0 }.compactMap { hit -> MangaDetector.Block? in
            let r = hit.box
            let b = MangaRect(x: Int(r.minX), y: Int(r.minY), w: Int(r.width), h: Int(r.height))
            guard page.visible(b) else { return nil }
            // RT-DETR has neither line masks nor orientation labels. Use the original
            // aspect fallback, but also admit wide paragraphs with a strong vertical grid.
            let vertical = b.h * 100 >= 85 * b.w || DenseColumns.grid(in: b, page: page) != nil
            return MangaDetector.Block(box: b, vertical: vertical)
        }.prefix(64))
    }
}

extension OgkaluTests {
    func testHybridGateAndFailureIsolation() throws {
        let page = try MangaImage(sampleBubbles())
        let box = MangaRect(x: 160, y: 190, w: 40, h: 230)
        let block = MangaDetector.Block(box: box, vertical: true, score: 0.96)
        let read = MangaReading(text: "明日は晴れるかな", confidence: [0.95, 0.97])
        XCTAssertFalse(HybridDetection.suspect(block, reading: read, page: page))
        XCTAssertTrue(HybridDetection.suspect(block, reading: .init(text: read.text, confidence: [0.4]), page: page))
        var low = block
        low.score = 0.48
        XCTAssertTrue(HybridDetection.suspect(low, reading: read, page: page))
        XCTAssertTrue(HybridDetection.hasGutter(.init(x: 60, y: 190, w: 500, h: 230), page: page))
        var regions = [MangaOCR.Region(text: read.text, box: [160,190,40,230], vertical: true)]
        var runs = 0
        for suspects in [[], [box]] {
            let report = try HybridDetection.review(
                regions: &regions, suspects: suspects, blocks: [block], page: page, scale: 1,
                predict: { runs += 1; throw MangaError.offline },
                read: { _, _ in XCTFail("Decoder called"); return read })
            XCTAssertEqual(report.triggered, !suspects.isEmpty)
            XCTAssertEqual(report.failed, !suspects.isEmpty)
            XCTAssertEqual(regions.map(\.text), [read.text])
        }
        XCTAssertEqual(runs, 1)
        XCTAssertThrowsError(try HybridDetection.review(
            regions: &regions, suspects: [box], blocks: [block], page: page, scale: 1,
            predict: { throw CancellationError() }, read: { _,_ in read })) {
                XCTAssertTrue($0 is CancellationError)
            }
    }

    func testHybridRequiresSeparateBalloonsAndTextRetention() {
        let l = CGRect(x: 0, y: 30, width: 80, height: 160)
        let r = CGRect(x: 110, y: 0, width: 90, height: 155)
        let box = l.union(r)
        let hits = [l,r].map { OgkaluDetector.Hit(label: 1, score: 0.9, box: $0) }
        let shared = hits + [.init(label: 0, score: 0.9, box: box)]
        XCTAssertNil(HybridDetection.split(box, candidates: HybridDetection.proposals(shared)))
        let separate = hits + [l,r].map { OgkaluDetector.Hit(label: 0, score: 0.9, box: $0.insetBy(dx: -8, dy: -12)) }
        XCTAssertEqual(HybridDetection.split(box, candidates: HybridDetection.proposals(separate)), [r,l])
        XCTAssertTrue(HybridDetection.preserves("明日は晴れるかな", ["明日は","晴れるかな"]))
        XCTAssertFalse(HybridDetection.preserves("明日は晴れるかな", ["明日","かな"]))
        XCTAssertFalse(HybridDetection.preserves("明日は晴れるかな", ["晴れるかな","明日は"]))
    }

    func testHybridMissingBalloonNeedsAgreement() throws {
        let page = try MangaImage(sampleBubbles())
        let box = CGRect(x: 156, y: 190, width: 48, height: 255)
        let hits = [OgkaluDetector.Hit(label: 0, score: 0.9, box: box.insetBy(dx: -40, dy: -15)),
                    .init(label: 1, score: 0.9, box: box),
                    .init(label: 2, score: 0.99, box: box.offsetBy(dx: 290, dy: 0))]
        for agree in [true, false] {
            var rows = [MangaOCR.Region]()
            let report = try HybridDetection.review(regions: &rows, suspects: [], blocks: [], page: page, scale: 1,
                predict: { hits }, read: { _, margin in
                    MangaReading(text: agree || margin == 1 ? "明日は晴れるかな" : "昨日は雨", confidence: [0.94])
                })
            XCTAssertEqual(report.additions, agree ? 1 : 0)
            XCTAssertEqual(rows.count, report.additions)
        }
    }
}
