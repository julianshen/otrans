import CoreGraphics
import XCTest

@testable import OTransCore

final class DensePrintTests: XCTestCase {
    func testOnlyFullSizeColumnsAcrossRuby() throws {
        func bands(_ divider: Bool) throws -> [CGRect] {
            let g = try XCTUnwrap(
                CGContext(
                    data: nil, width: 280, height: 180, bitsPerComponent: 8, bytesPerRow: 280,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
            g.setFillColor(gray: 1, alpha: 1)
            g.fill(CGRect(x: 0, y: 0, width: 280, height: 180))
            g.setFillColor(gray: 0, alpha: 1)
            for x in [66, 96, 126, 156] {
                for i in 0..<4 {
                    g.fill(CGRect(x: x, y: 130 - i * 21, width: 18, height: 18))
                    if i < 2 { g.fill(CGRect(x: x + 20, y: 136 - i * 21, width: 6, height: 9)) }
                }
            }
            if divider { g.fill(CGRect(x: 123, y: 50, width: 2, height: 110)) }
            let seed = TextLine(text: "仮名", box: CGRect(x: 66, y: 32, width: 18, height: 81), vertical: true)
            return ReadingArea(image: try XCTUnwrap(g.makeImage()), scale: 1).denseBands(around: seed)
        }
        XCTAssertEqual(try bands(false).map(\.width), [18, 18, 18, 18])
        XCTAssertTrue(try bands(true).isEmpty)
    }
    func testShortRunsAndUncertainAlternatives() {
        XCTAssertNil(JapaneseOCR.denseReading(["青空", "青空", "晴天だ"], cells: 3))
        XCTAssertNil(JapaneseOCR.denseReading(["青空だ", "晴天だ", "青い空"], cells: 3))
        XCTAssertEqual(JapaneseOCR.denseReading(["青空だ", "青空だ", "青空"], cells: 3), "青空だ")
        XCTAssertNil(JapaneseOCR.denseReading(["星※1", "星※1"], cells: 3))
        XCTAssertNil(JapaneseOCR.gridReading("いつか", trials: ["うか", "うか", "うか"], cells: 2))
    }
    func testEmbeddedTitleCanBeReused() {
        var names = ReadingNames()
        names.observe(["それはアルカ様だ"])
        names.observeTranslation("それはアルカ様だ", "原來如此，阿爾卡大人。")
        XCTAssertEqual(names.forModel("あれはアルカ様です"), "あれは【阿爾卡】様です")
        XCTAssertEqual(names.forModel("スーパーアルカ様"), "スーパーアルカ様")
    }
}

extension DensePrintTests {
    func testRapidTurnsDeferPublication() {
        var activity = TurnActivity()
        XCTAssertTrue(activity.quiet(changed: false, now: 0))
        XCTAssertFalse(activity.quiet(changed: true, now: 1))
        XCTAssertFalse(activity.quiet(changed: true, now: 1.2))
        XCTAssertFalse(activity.quiet(changed: true, now: 1.4))
        XCTAssertFalse(activity.quiet(changed: false, now: 1.6))
        XCTAssertTrue(activity.quiet(changed: false, now: 1.8))
    }
}

extension DensePrintTests {
    func testDrawingAndCries() {
        XCTAssertEqual(SpokenJapanese.Plan("君みてーな人").input, "君みたいな人")
        XCTAssertEqual(SpokenJapanese.Plan("みて！なんだろう").input, "みて！なんだろう")
        XCTAssertTrue(SpokenJapanese.Plan("マジックで絵をかいた").input.contains("油性ペン"))
        XCTAssertEqual(SpokenJapanese.Plan("マジックで消えた").input, "マジックで消えた")
        XCTAssertEqual(SpokenJapanese.Plan("ひいいっ").render(""), "咿呀呀呀")
        XCTAssertEqual(SpokenJapanese.Plan("ひつじ").input, "ひつじ")
    }
}
