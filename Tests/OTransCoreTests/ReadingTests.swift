import CoreGraphics
import XCTest

@testable import OTransCore

final class ReadingTests: XCTestCase {
    func testNamesLearnBothOrdersAndDoNotRewriteCompounds() {
        var names = ReadingNames()
        names.observe(["玲奈？", "山田玲奈ぁ！？"])
        XCTAssertEqual(names.normalized("レナ…"), "レナ…")
        names.observe(["ヤマダレナ…"])
        XCTAssertEqual(names.normalized("レナ…"), "玲奈…")
        XCTAssertEqual(names.normalized("ヤマダレナ…"), "山田玲奈…")
        XCTAssertEqual(names.normalized("レナード？"), "レナード？")
        XCTAssertEqual(names.normalized("コレナノ？"), "コレナノ？")
        XCTAssertEqual(names.normalized("綺麗なレナさん"), "綺麗なレナさん")
        var other = ReadingNames()
        other.observe(["タナカさん！", "田中さん！"])
        XCTAssertEqual(other.normalized("タナカさん！"), "田中さん！")
        XCTAssertEqual(other.normalized("レナ…"), "レナ…")
        XCTAssertNil(other.call("会社？"))
    }

    func testPageStability() throws {
        func sample(_ rect: CGRect) throws -> PageSample {
            let c = try XCTUnwrap(
                CGContext(
                    data: nil, width: 640, height: 480, bitsPerComponent: 8, bytesPerRow: 640,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
            c.setFillColor(gray: 1, alpha: 1)
            c.fill(CGRect(x: 0, y: 0, width: 640, height: 480))
            c.setFillColor(gray: 0, alpha: 1)
            c.fill(rect)
            return try PageSample(XCTUnwrap(c.makeImage()))
        }
        let blank = try sample(.zero)
        let bar = try sample(CGRect(x: 0, y: 435, width: 640, height: 45))
        let cursor = try sample(CGRect(x: 250, y: 220, width: 25, height: 25))
        let a = try sample(CGRect(x: 90, y: 110, width: 160, height: 175))
        let b = try sample(CGRect(x: 360, y: 95, width: 200, height: 245))
        var d = PageChangeDetector(blank)
        XCTAssertTrue(d.matchesCurrentPage(bar))
        XCTAssertTrue(d.matchesCurrentPage(cursor))
        XCTAssertFalse(d.matchesCurrentPage(a))
        XCTAssertEqual(d.observe(bar), .unchanged)
        XCTAssertEqual(d.observe(cursor), .unchanged)
        XCTAssertEqual(d.observe(a), .hide)
        XCTAssertFalse(d.matchesCurrentPage(blank))
        XCTAssertEqual(d.observe(a), .waiting)
        XCTAssertEqual(d.observe(b), .waiting)
        XCTAssertEqual(d.observe(b), .waiting)
        XCTAssertEqual(d.observe(b), .ready)
        XCTAssertTrue(d.matchesCurrentPage(b))
        XCTAssertFalse(d.matchesCurrentPage(blank))
        XCTAssertEqual(d.observe(b), .unchanged)
        XCTAssertEqual(d.observe(blank, confirmation: false), .hide)
        for _ in 0..<50 { XCTAssertEqual(d.observe(blank, confirmation: false), .waiting) }
        XCTAssertEqual(d.observe(blank), .waiting)
        XCTAssertEqual(d.observe(a, confirmation: false), .waiting)
        XCTAssertEqual(d.observe(b, confirmation: false), .waiting)
        XCTAssertEqual(d.observe(b), .waiting)
        XCTAssertEqual(d.observe(b), .ready)
        XCTAssertEqual(d.observe(b), .unchanged)
    }
}

extension ReadingTests {
    func testCallsNeedPhoneticEvidence() {
        var names = ReadingNames()
        names.observe(["趣味？", "会社？", "玲奈？"])
        XCTAssertNil(names.call("趣味？"))
        XCTAssertNil(names.call("会社？"))
        names.observe(["山田玲奈ぁ！？"])
        names.observe(["ヤマダレナ…"])
        XCTAssertEqual(names.call(names.normalized("レナ…")), "玲奈…")
        XCTAssertEqual(names.call(names.normalized("ヤマダレナ！")), "山田玲奈！")
        XCTAssertEqual(names.normalized("レナードさん"), "レナードさん")
    }
    func testHesitation() {
        XCTAssertEqual(SpokenJapanese.Plan("あ…ここつこつこ…").render("無關句子"), "啊…ko、ko、ko、ko…")
        XCTAssertEqual(SpokenJapanese.Plan("ま、ま、待て！").render(""), "站、站、站住！")
        XCTAssertEqual(SpokenJapanese.Plan("だ、だれ？").render("誰？"), "誰、誰？")
        XCTAssertEqual(SpokenJapanese.Plan("わ…わたしは").render("我…"), "我、我…")
        XCTAssertEqual(SpokenJapanese.Plan("ここにいる").input, "ここにいる")
        XCTAssertEqual(SpokenJapanese.Plan("ははは…").render("哈哈哈…"), "哈哈哈…")
        XCTAssertEqual(SpokenJapanese.Plan("パパー").render(""), "爸爸——")
        XCTAssertEqual(SpokenJapanese.Plan("うえーん").render(""), "嗚嗚……")
        XCTAssertEqual(SpokenJapanese.Plan("雨だと困る").input, "雨だと困る")
        XCTAssertTrue(SpokenJapanese.Plan("試験？試験だと").input.contains("言ったのか"))
    }
    func testSmallPrintVotes() {
        let base = "あの駅の近くで美女を見た"
        let new = "あの駅の近くで養女を見た"
        XCTAssertEqual(JapaneseOCR.consensus(base, readings: [new, new, "あの駅の近く"]), new)
        XCTAssertEqual(JapaneseOCR.consensus(base, readings: [new, new, base]), base)
        XCTAssertEqual(JapaneseOCR.gridReading("ルミナ", trials: ["アルミナ", "アルミナ", "ルミ"], cells: 4), "アルミナ")
        XCTAssertNil(JapaneseOCR.gridReading("ルミナ", trials: ["アルミナ", "ルミナ", "アルミナ"], cells: 4))
        XCTAssertNil(JapaneseOCR.gridReading("ルミナ", trials: ["アルミナ", "アルミナ"], cells: 5))
    }
}

extension ReadingTests {
    func testNameNeedsMatchingGlyphsAndTitle() {
        var n = ReadingNames()
        n.observe(["アルベルト様が来る"])
        n.observeTranslation("アルベルト様が来る", "亞伯特大人要來了")
        XCTAssertEqual(n.forModel("アルベルト様は？"), "【亞伯特】様は？")
        XCTAssertEqual(n.forModel("アルベルトス様は？"), "アルベルトス様は？")
        XCTAssertEqual(n.restore("【亞伯特】大人"), "亞伯特大人")
        let old = "ルト様が"
        let trial = ["アルベルト様が", "ルベルト様が"]
        XCTAssertNil(JapaneseOCR.gridReading(old, trials: trial, cells: 7))
        XCTAssertEqual(JapaneseOCR.gridReading(old, trials: trial, cells: 7, known: n.titled), trial.first)
        XCTAssertNil(JapaneseOCR.gridReading(old, trials: ["ルベルト様が"], cells: 7, known: n.titled))
        XCTAssertNil(JapaneseOCR.gridReading(old, trials: trial, cells: 7, known: ["アルベルト", "ロベルト"]))
    }

    func testReadingsNextToVerticalType() {
        let body = TextLine(text: "国際会議", box: CGRect(x: 100, y: 100, width: 22, height: 94), vertical: true)
        let ruby = TextLine(text: "こくさいかいぎ", box: CGRect(x: 121, y: 98, width: 10, height: 94), vertical: true)
        XCTAssertTrue(JapaneseOCR.isRuby(ruby, among: [body]))
        let name = TextLine(text: "A棟", box: body.box, vertical: true)
        let kana = TextLine(text: "エー", box: CGRect(x: 124, y: 102, width: 11, height: 21), vertical: true)
        XCTAssertTrue(JapaneseOCR.isRuby(kana, among: [name]))
        XCTAssertFalse(JapaneseOCR.isRuby(TextLine(text: "まって", box: ruby.box, vertical: true), among: [body]))
        XCTAssertFalse(
            JapaneseOCR.isRuby(
                TextLine(text: ruby.text, box: ruby.box.offsetBy(dx: 20, dy: 0), vertical: true), among: [body])
        )
    }

    func testSmallRubyOnlyNextToKanji() {
        let tiny = TextLine(text: "きた", box: CGRect(x: 36, y: 30, width: 9, height: 23), vertical: true)
        let full = TextLine(text: "北の町", box: CGRect(x: 10, y: 25, width: 24, height: 88), vertical: true)
        XCTAssertTrue(JapaneseOCR.isRuby(tiny, among: [full]))
        XCTAssertFalse(JapaneseOCR.isRuby(tiny, among: []))
        XCTAssertFalse(
            JapaneseOCR.isRuby(tiny, among: [TextLine(text: "きたのまち", box: full.box, vertical: true)]))
        let a = TextLine(text: "見てい", box: CGRect(x: 20, y: 15, width: 20, height: 60), vertical: true)
        let b = TextLine(text: "いるの", box: CGRect(x: 20, y: 55, width: 20, height: 60), vertical: true)
        XCTAssertTrue(Layout.sharesCell(a, b))
        XCTAssertFalse(
            Layout.sharesCell(a, TextLine(text: b.text, box: b.box.offsetBy(dx: 0, dy: 20), vertical: true)))
    }
}

extension ReadingTests {
    func testNeutralThreatAndEcho() {
        XCTAssertEqual(ImplicitSubject.render("如果抓到你就罰款", source: "捕まえたら罰金だ"), "如果抓到就罰款")
        XCTAssertEqual(ImplicitSubject.render("如果抓到你就罰款", source: "君を捕まえたら罰金だ"), "如果抓到你就罰款")
        XCTAssertEqual(SpokenJapanese.Plan("友達が医者をしている者だ").input, "友達が医者をしている者だ")
        XCTAssertEqual(SpokenJapanese.Plan("戻ったところで").input, "戻ったところで")
        XCTAssertEqual(SpokenJapanese.Plan("「ワンパンで」").input, "「ワンパンで」")
        XCTAssertEqual(SpokenJapanese.Plan("見えたクックックックッ").render("看見了"), "看見了呵呵呵呵…")
    }
}
