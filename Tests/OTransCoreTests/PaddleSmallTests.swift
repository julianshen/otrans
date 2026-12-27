import CoreGraphics
import CoreText
import XCTest
@testable import OTransCore

final class PaddleSmallTests: XCTestCase {
    private func reading(_ text: String, weak: [Int] = []) -> MangaReading {
        MangaReading(text: text, confidence: text.indices.enumerated().map { weak.contains($0.offset) ? 0.3 : 0.99 })
    }

    func testCTCRepeatsBlankAndInvalidTokens() throws {
        let dictionary = ["blank", "海", "空", " "]
        let r = try PaddleSmall.decode(ids: [1,1,0,1,3,2], scores: [0.8,0.4,1,0.9,1,1], dictionary: dictionary)
        XCTAssertEqual(r.text, "海海空")
        XCTAssertEqual(r.confidence, [0.8,0.9,1])
        for id in [-1, 4] {
            XCTAssertThrowsError(try PaddleSmall.decode(ids: [id], scores: [1], dictionary: dictionary))
        }
        XCTAssertThrowsError(try PaddleSmall.decode(ids: [1], scores: [.nan], dictionary: dictionary))
        XCTAssertThrowsError(try PaddleSmall.decode(ids: [1], scores: [], dictionary: dictionary))
    }

    func testRequiresLocalEvidenceAndWeakPrimary() {
        var src = reading("来週の水曜目です", weak: [5])
        src.options = [GlyphOption(index: 5, glyph: "口", probability: 0.1, original: 0.3, logGap: nil)]
        let correct = reading("来週の水曜日です")
        func result(_ a: MangaReading, _ b: MangaReading) -> MangaReading {
            ColumnConsensus.revise(src, cells: 8, first: a, second: b)
        }
        XCTAssertFalse(ColumnConsensus.needsReview(correct, cells: 8))
        XCTAssertTrue(ColumnConsensus.needsReview(src, cells: 8))
        XCTAssertEqual(result(correct, correct).text, correct.text)
        XCTAssertTrue(result(correct, correct).options.isEmpty)
        XCTAssertEqual(result(correct, src).text, src.text)
        let shifted = reading("来週の木曜日だよ")
        XCTAssertEqual(result(shifted, shifted).text, src.text)
        XCTAssertEqual(result(correct, reading(correct.text, weak: [5])).text, src.text)
        src = reading(src.text, weak: [0])
        XCTAssertEqual(result(correct, correct).text, src.text)
        src = reading("来週の水曜目です")
        src = MangaReading(text: src.text, confidence: [0.3])
        XCTAssertFalse(ColumnConsensus.needsReview(src, cells: 8))
    }

    func testSpuriousSymbolPreservesCandidatePositions() {
        var line = reading("次の駅は>西口です")
        line.options = [GlyphOption(index: 6, glyph: "目", probability: 0.1, original: 0.2, logGap: nil)]
        let ref = reading("次の駅は西口です")
        let r = ColumnConsensus.revise(line, cells: 8, first: ref, second: ref)
        XCTAssertEqual(r.text, ref.text)
        XCTAssertEqual(r.confidence.count, ref.text.count)
        XCTAssertEqual(r.options.first?.index, 5)
        let number = reading("次の駅は3西口です")
        XCTAssertEqual(ColumnConsensus.revise(number, cells: 8, first: ref, second: ref).text, number.text)
    }

    func testOmittedTerminalMarkKeepsAlignment() {
        let source = reading("木日は休みです。", weak: [0])
        var ref = MangaReading(text: "本日は休みです", confidence: [0.82] + Array(repeating: 0.99, count: 6))
        func vote(_ b: MangaReading) -> String {
            ColumnConsensus.revise(source, cells: 8, first: ref, second: b).text
        }
        XCTAssertEqual(vote(ref), "本日は休みです。")
        XCTAssertEqual(vote(reading("本日は休みです", weak: [0])), source.text)
        XCTAssertEqual(vote(reading("本は休みです。")), source.text)
        ref = MangaReading(text: ref.text, confidence: Array(repeating: 0.7, count: 7))
        XCTAssertEqual(vote(ref), source.text)
    }

    func testNativeInferenceOnVerticalGlyphs() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { root.deleteLastPathComponent() }
        root.appendPathComponent("Models/MangaOCR")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: root.appendingPathComponent("PaddleSmall.mlmodelc").path))
        let model = try PaddleSmall(root: root)
        let phrase = "明日は晴れるかな"
        let h = phrase.count * 48
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 48, height: h, bitsPerComponent: 8, bytesPerRow: 48,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 48, height: h))
        let font = CTFontCreateWithName("HiraginoSans-W3" as CFString, 43, nil)
        ctx.setFillColor(gray: 0, alpha: 1)
        for (i, c) in phrase.enumerated() {
            let label = NSAttributedString(string: String(c), attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font])
            ctx.textPosition = CGPoint(x: 2, y: h - (i+1)*48 + 7)
            CTLineDraw(CTLineCreateWithAttributedString(label), ctx)
        }
        let page = try MangaImage(XCTUnwrap(ctx.makeImage()))
        let cells = PaddleSmall.Cells(x: 0, side: 48, starts: Array(stride(from: 0, to: h, by: 48)))
        XCTAssertEqual(try model.read(page, cells: cells).text, phrase)
        XCTAssertThrowsError(try model.read(page, cells: .init(x: 1, side: 48, starts: [0])))
        XCTAssertThrowsError(try model.read(page, cells: .init(x: 0, side: 48, starts: [h])))
    }
}
