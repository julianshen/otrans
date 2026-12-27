import CoreGraphics
import XCTest

@testable import OTransCore

final class SmallPrintTests: XCTestCase {
    func testMultiScaleAgreement() {
        let draft = "夏休みの間は町にいた。"
        let full = "夏休みの間は海辺の町にいた。"
        XCTAssertEqual(JapaneseOCR.consensus(draft, readings: [full, draft, full]), full)
        XCTAssertEqual(JapaneseOCR.consensus(draft, readings: [full, draft, draft]), draft)
        XCTAssertEqual(JapaneseOCR.consensus(full, readings: [draft, draft, draft]), full)
        XCTAssertEqual(
            JapaneseOCR.consensus("駅で太郎は太郎を見た", readings: ["駅で太郎は太朗を見た", "駅で太郎は太朗を見た"]), "駅で太郎は太郎を見た")
    }

    func testShortReplyMasks() throws {
        for inverted in [false, true] {
            let c = try XCTUnwrap(
                CGContext(
                    data: nil, width: 100, height: 120, bitsPerComponent: 8, bytesPerRow: 100,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
            c.setFillColor(gray: inverted ? 0 : 1, alpha: 1)
            c.fill(CGRect(x: 0, y: 0, width: 100, height: 120))
            c.setFillColor(gray: inverted ? 1 : 0, alpha: 1)
            func mark(_ x: Int, _ y: Int, _ w: Int, _ h: Int) {
                c.fill(CGRect(x: x, y: 120 - y - h, width: w, height: h))
            }
            let line = TextLine(text: "未知", box: CGRect(x: 34, y: 20, width: 16, height: 52), vertical: true)
            mark(36, 40, 12, 14)
            mark(36, 57, 12, 14)
            func reading() throws -> ReadingArea.Reply? {
                ReadingArea(image: try XCTUnwrap(c.makeImage()), scale: 1).reply(line)
            }
            mark(41, 21, 2, 2)
            mark(41, 27, 2, 2)
            XCTAssertNil(try reading())
            mark(41, 33, 2, 2)
            let result = try XCTUnwrap(reading())
            XCTAssertEqual(result.prefix, "…")
            XCTAssertEqual(result.cells.count, 2)
            XCTAssertEqual(result.inverted, inverted)
        }
    }

    func testShortRepliesAndQuotedSpeech() {
        XCTAssertEqual(SpokenJapanese.Plan("…僕…").render(""), "…我…")
        XCTAssertEqual(SpokenJapanese.Plan("…うん").render(""), "…嗯")
        XCTAssertEqual(SpokenJapanese.Plan("うんどう").input, "うんどう")
        XCTAssertEqual(SpokenJapanese.Plan("誰にでも話す").input, "誰にでも話す")
        XCTAssertTrue(SpokenJapanese.Plan("病院にでも…").input.contains("行ってみたら"))
        XCTAssertEqual(SpokenJapanese.Plan("「持ってくれる？」").input, "「持ってくれる？」")
    }
}

extension SmallPrintTests {
    func testMissingRowMustAgreeAcrossPasses() {
        let base = "昨日は晴れたので自転車に乗った。"
        let added = "赤い大きなかばんを持って"
        let recovered = base.replacingOccurrences(of: "自転車", with: added + "自転車")
        let samples = [
            recovered, recovered.replacingOccurrences(of: "い大", with: "大"),
            recovered.replacingOccurrences(of: "を持", with: "持"),
        ]
        XCTAssertEqual(JapaneseOCR.consensus(base, readings: samples), recovered)
        XCTAssertEqual(JapaneseOCR.consensus(base, readings: Array(samples.suffix(2))), base)
        XCTAssertEqual(JapaneseOCR.consensus(base, readings: [recovered, "雨が続いている", base]), base)
    }

    func testOnlyExtendWhereBothEndsAgree() {
        XCTAssertTrue(JapaneseOCR.shouldReplace("見つけた", with: "を見つけたよ", context: []))
        XCTAssertFalse(JapaneseOCR.shouldReplace("見つけた", with: "を片付けたよ", context: []))
        XCTAssertFalse(JapaneseOCR.shouldReplace("…返事", with: "こ返事", context: []))
        XCTAssertEqual(SpokenJapanese.Plan("折り紙と色紙").input, "折り紙と色紙")
        XCTAssertEqual(SpokenJapanese.Plan("時計屋にでも連絡する").input, "時計屋にでも連絡する")
        XCTAssertEqual(SpokenJapanese.Plan("今日も学校へ行く").input, "今日も学校へ行く")
    }
}

extension SmallPrintTests {
    func testHeadingMustBeUnambiguous() {
        let source = "田中9に連絡して"
        XCTAssertEqual(JapaneseOCR.restoreLabel(source, headings: ["田中翔"]), "田中翔に連絡して")
        XCTAssertEqual(JapaneseOCR.restoreLabel(source, headings: ["田中翔", "田中翼"]), source)
        XCTAssertEqual(JapaneseOCR.restoreLabel("田中9番地", headings: ["田中翔"]), "田中9番地")
    }
}
