import CoreGraphics
import XCTest

@testable import OTransCore

final class ProofreadingTests: XCTestCase {
    func testAlignedGlyphsOutweighMinorDifferencesInPadding() {
        let raw = TextLine(text: "その黒を", box: CGRect(x: 100, y: 100, width: 16, height: 64), vertical: true)
        let cut = TextLine(
            text: "その馬を", box: CGRect(x: 102, y: 100, width: 16, height: 60), vertical: true,
            glyphsAligned: true)
        let longer = TextLine(
            text: "その馬を見て", box: CGRect(x: 100, y: 100, width: 16, height: 98), vertical: true)
        XCTAssertEqual(JapaneseOCR.reconcile([raw, cut]).map(\.text), [cut.text])
        XCTAssertEqual(JapaneseOCR.reconcile([raw, cut, longer]).map(\.text), [longer.text])
    }

    func testSplitStrokesButNotEllipsis() {
        let bands = [0..<5, 10..<15, 18..<35, 38..<40, 44..<46, 50..<52]
        XCTAssertEqual(
            VerticalText.joinStrokes(bands, width: 18), [0..<15, 18..<35, 38..<40, 44..<46, 50..<52])
    }

    func testRepeatedKanaRequiresSameColumn() {
        let a = TextLine(text: "キレラッ", box: CGRect(x: 20, y: 60, width: 18, height: 73), vertical: true)
        func other(_ x: Int) -> TextLine {
            TextLine(text: "7ララッ", box: CGRect(x: x, y: 57, width: 26, height: 74), vertical: true)
        }
        XCTAssertEqual(JapaneseOCR.reconcile([a, other(19)]).map(\.text), ["キララッ"])
        XCTAssertTrue(JapaneseOCR.reconcile([a, other(37)]).contains { $0.text == a.text })
    }

    func testPunctuationRestoresOnlyRegularMarks() throws {
        let ctx = try XCTUnwrap(
            CGContext(
                data: nil, width: 200, height: 200, bitsPerComponent: 8, bytesPerRow: 200,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
        ctx.setFillColor(gray: 0, alpha: 1)
        func mark(_ x: Int, _ y: Int, _ h: Int) {
            ctx.fill(CGRect(x: x, y: 200 - y - h, width: 2, height: h))
        }
        func restored() throws -> TextLine {
            let area = ReadingArea(image: try XCTUnwrap(ctx.makeImage()), scale: 1)
            return area.restorePunctuation(
                TextLine(text: "待て", box: CGRect(x: 100, y: 50, width: 18, height: 42), vertical: true))
        }
        mark(83, 53, 9)
        mark(89, 53, 9)
        XCTAssertEqual(try restored().text, "待て")
        mark(83, 64, 2)
        mark(89, 64, 2)
        XCTAssertEqual(try restored().text, "待て！！")
        XCTAssertEqual(try restored().box.minX, 83)
        for y in [95, 101, 107] { mark(108, y, 2) }
        XCTAssertEqual(try restored().text, "待て…")
        XCTAssertEqual(try restored().box.maxY, 109)
        mark(105, 113, 10)
        mark(112, 113, 10)
        mark(105, 125, 2)
        mark(112, 125, 3)
        let area = ReadingArea(image: try XCTUnwrap(ctx.makeImage()), scale: 1)
        let clipped = TextLine(text: "待って・", box: CGRect(x: 100, y: 50, width: 18, height: 79), vertical: true)
        XCTAssertEqual(area.restorePunctuation(clipped).text, "待って…！！")
    }

    func testPunctuationDoesNotChangeGrouping() {
        let lines = [100, 124].map {
            TextLine(text: "文", box: CGRect(x: $0, y: 22, width: 18, height: 54), vertical: true)
        }
        let groups = Layout.group(
            lines, size: CGSize(width: 400, height: 400),
            finishColumn: { line in
                TextLine(
                    text: line.text + "…", box: line.box.union(CGRect(x: 70, y: 22, width: 18, height: 30)),
                    vertical: true)
            })
        XCTAssertEqual(groups.map(\.text), ["文文…"])
        XCTAssertEqual(groups.first?.box.minX ?? -1, 0.175, accuracy: 1e-8)
    }

    func testCommandAndInvitation() {
        XCTAssertEqual(SpokenJapanese.Plan("行かねえか！！！").render("錯誤問句"), "還不快走！！！")
        for line in ["行かねえか？", "行かねえか！？", "「行かねえか！」", "お父さんの本", "待てと言ったら帰るんだ！"] {
            XCTAssertEqual(SpokenJapanese.Plan(line).input, line)
        }
        XCTAssertEqual(SpokenJapanese.Plan("聞けと言ったら聞くんだ！").render(""), "叫你聽就聽！")
        XCTAssertEqual(SpokenJapanese.Plan("白馬").render("這只白馬"), "這匹白馬")
        XCTAssertEqual(SpokenJapanese.Plan("犬").render("這隻狗"), "這隻狗")
    }

    func testPrefixPreservesModelOutputAndNames() throws {
        let plan = SpokenJapanese.Plan("お母さん！春子を呼んで")
        XCTAssertEqual(plan.input, "春子を呼んで")
        XCTAssertEqual(plan.render("叫春子來"), "媽媽！叫春子來")
        XCTAssertEqual(SpokenJapanese.Plan("彼らをやめさせて…！").render(""), "快阻止他們…！")
        XCTAssertEqual(SpokenJapanese.Plan("彼らをやめさせて・").render(""), "快阻止他們…")
        XCTAssertEqual(SpokenJapanese.Plan("メアリー・リー").input, "メアリー・リー")
        XCTAssertEqual(SpokenJapanese.Plan("彼らをやめさせてくれた").input, "彼らをやめさせてくれた")
        XCTAssertEqual(SpokenJapanese.Plan("おいおい・・・").render(""), "喂喂…")
        XCTAssertEqual(try PageTranslation.traditional("喂喂…"), "喂喂…")
        XCTAssertEqual(try PageTranslation.traditional("喂小狗"), "餵小狗")
    }
}
