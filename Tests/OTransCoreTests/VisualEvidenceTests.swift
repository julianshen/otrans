import AppKit
import XCTest

@testable import OTransCore

final class VisualEvidenceTests: XCTestCase {
    private func sample(_ draw: (_ mark: (Int, Int, Int, Int) -> Void) -> Void) throws -> (
        CGImage, ReadingArea
    ) {
        let ctx = try XCTUnwrap(
            CGContext(
                data: nil, width: 160, height: 180, bitsPerComponent: 8, bytesPerRow: 160,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 160, height: 180))
        ctx.setFillColor(gray: 0, alpha: 1)
        draw { x, y, w, h in ctx.fill(CGRect(x: x, y: 180 - y - h, width: w, height: h)) }
        let img = try XCTUnwrap(ctx.makeImage())
        return (img, ReadingArea(image: img, scale: 1))
    }

    func testBarsNeedImageEvidenceAndKana() throws {
        let b = CGRect(x: 48, y: 40, width: 16, height: 56)
        func refined(_ text: String, _ dotted: Bool) throws -> String? {
            let (image, area) = try sample { mark in
                mark(49, 43, 14, 12)
                mark(55, 61, 2, 13)
                if dotted { mark(55, 76, 2, 2) }
                mark(49, 81, 14, 12)
            }
            return try JapaneseOCR.refineVertical(
                [TextLine(text: text, box: b, vertical: true)], area: area, image: image
            ).first?.text
        }
        XCTAssertEqual(try refined("ケキ", false), "ケーキ")
        XCTAssertEqual(try refined("ケーキ", false), "ケーキ")
        XCTAssertEqual(try refined("さ！ね", true), "さ！ね")
        XCTAssertEqual(try refined("第1話", false), "第1話")
        XCTAssertEqual(try refined("ゲーム", false), "ゲーム")
    }

    func testGridNeedsCrossingRepeatedLinesOutsideGlyphs() throws {
        let token = TextLine(text: "学校", box: CGRect(x: 66, y: 60, width: 12, height: 24), vertical: true)
        let (_, grid) = try sample { mark in
            for i in stride(from: 12, to: 150, by: 12) {
                mark(i, 0, 2, 160)
                mark(0, i, 160, 2)
            }
        }
        XCTAssertTrue(grid.isGridFragment(token))
        let (_, striped) = try sample { mark in
            for i in stride(from: 12, to: 150, by: 12) { mark(i, 0, 2, 160) }
        }
        XCTAssertFalse(striped.isGridFragment(token))
        let (_, boxed) = try sample { mark in
            for i in 0..<4 {
                mark(66 + i * 3, 60, 1, 24)
                mark(66, 60 + i * 6, 12, 1)
            }
        }
        XCTAssertFalse(boxed.isGridFragment(token))
        XCTAssertFalse(grid.isGridFragment(TextLine(text: "帰る", box: token.box, vertical: true)))
    }

    func testUnsupportedSubjectsAndBeneficiaries() {
        func translated(_ ja: String, _ zh: String) -> String { SpokenJapanese.Plan(ja).render(zh) }
        XCTAssertEqual(translated("もう帰ったはずだ", "他應該已經回去了"), "應該已經回去了")
        XCTAssertEqual(translated("心配してるから", "因為我是在擔心"), "因為是在擔心")
        XCTAssertEqual(translated("係員が掃除する", "工作人員會幫我打掃"), "工作人員會打掃")
        XCTAssertEqual(translated("係員が掃除してくれる", "工作人員會幫我打掃"), "工作人員會幫我打掃")
        for (source, target) in [
            ("私は待っている", "我會等"), ("彼女は来るかも", "她可能會來"), ("「来る」", "他會來"), ("連絡して", "通知他"), ("駅で会う", "我會去找他"),
            ("弟が行く", "他會去"), ("明日帰る", "他的行李在這裡"),
        ] {
            XCTAssertEqual(translated(source, target), target)
        }
    }
}

extension VisualEvidenceTests {
    func testSmallSideAnnotationHasToBeSeparated() throws {
        let guide = TextLine(text: "漢字を読む", box: CGRect(x: 40, y: 24, width: 24, height: 80), vertical: true)
        func crop(side: Bool) throws -> VerticalText.Column? {
            let (_, area) = try sample { mark in
                for y in stride(from: 26, to: 104, by: 16) {
                    mark(41, y, 13, 3)
                    mark(41, y + 3, 3, 10)
                    mark(50, y + 3, 3, 10)
                    if !side { mark(58, y, 4, 13) }
                }
                if side { mark(58, 41, 5, 4) }
            }
            return area.withoutRuby(guide)
        }
        let candidate = try XCTUnwrap(crop(side: true))
        XCTAssertEqual(candidate.cells.count, 5)
        XCTAssertTrue(candidate.cells.allSatisfy { $0.maxX <= 58 })
        XCTAssertNil(try crop(side: false))
    }

    func testRepeatedShapeNeedsHollowCentres() throws {
        let form = TextLine(text: "ロ口DD口", box: CGRect(x: 40, y: 40, width: 50, height: 12), vertical: false)
        let (_, area) = try sample { mark in
            for x in stride(from: 41, to: 90, by: 10) {
                mark(x, 42, 8, 1)
                mark(x, 49, 8, 1)
                mark(x, 43, 1, 6)
                mark(x + 7, 43, 1, 6)
            }
        }
        XCTAssertTrue(area.isBoxRow(form))
        XCTAssertFalse(area.isBoxRow(TextLine(text: "ハハハハハ", box: form.box, vertical: false)))
        let (_, empty) = try sample { _ in }
        XCTAssertFalse(empty.isBoxRow(form))
        func rejected(_ text: String) -> Bool {
            empty.impossibleDate(
                TextLine(text: text, box: CGRect(x: 10, y: 10, width: 42, height: 120), vertical: true))
        }
        XCTAssertFalse(rejected("12月31日"))
        XCTAssertFalse(rejected("05月02"))
        XCTAssertFalse(rejected("1000円"))
        XCTAssertTrue(rejected("00月15"))
        XCTAssertTrue(rejected("16月38日"))
        XCTAssertEqual(Layout.cleanVertical("ハ八ハハ"), "ハハハハ")
        XCTAssertEqual(Layout.cleanVertical("八月八日"), "八月八日")
    }
}

extension VisualEvidenceTests {
    func testSustainedMarkBeforePunctuationAndSmallKana() throws {
        let (image, area) = try sample { mark in
            mark(50, 42, 12, 13)
            mark(55, 59, 2, 32)
            mark(49, 94, 14, 14)
            mark(82, 42, 12, 13)
            mark(87, 59, 2, 14)
            mark(87, 78, 7, 8)
        }
        let lines = [
            TextLine(text: "だ1 ！！", box: CGRect(x: 48, y: 40, width: 16, height: 70), vertical: true),
            TextLine(text: "スぅ", box: CGRect(x: 80, y: 40, width: 16, height: 48), vertical: true),
        ]
        let result = try JapaneseOCR.refineVertical(lines, area: area, image: image)
        XCTAssertEqual(result.map(\.text), ["だー！！", "スーぅ"])
    }

    func testQuotesNeedOppositeCorners() throws {
        let line = TextLine(text: "第一夢一の", box: CGRect(x: 50, y: 20, width: 20, height: 100), vertical: true)
        for corners in [true, false] {
            let (_, area) = try sample { mark in
                mark(52, 46, 16, 1)
                mark(52, 92, 16, 1)
                if corners {
                    mark(67, 47, 1, 6)
                    mark(52, 86, 1, 6)
                }
            }
            XCTAssertEqual(area.restoreMarks(line).text, corners ? "第「夢」の" : line.text)
        }
        let broken = TextLine(text: "は－一れだ", box: CGRect(x: 50, y: 20, width: 20, height: 80), vertical: true)
        let (_, area) = try sample { mark in
            mark(56, 44, 8, 2)
            mark(53, 52, 14, 3)
        }
        XCTAssertEqual(area.restoreMarks(broken).text, "はこれだ")
    }

    func testCallsAndEchoesAreContextual() {
        XCTAssertEqual(Layout.cleanVertical("ハハツハハ"), "ハハッハハ")
        XCTAssertEqual(Layout.cleanVertical("ハツカネズミ"), "ハツカネズミ")
        XCTAssertEqual(SpokenJapanese.Plan("アーハッハハ").render(""), "哈哈哈")
        XCTAssertEqual(SpokenJapanese.Plan("お…おい誰だ").render("咦…餵，是誰"), "咦…喂，是誰")
        XCTAssertEqual(SpokenJapanese.Plan("猫に餌をやる").render("餵貓"), "餵貓")
        XCTAssertEqual(SpokenJapanese.Plan("今すぐ帰れだと").input, "「今すぐ帰れ」と言ったのか！？")
        XCTAssertEqual(SpokenJapanese.Plan("嫌なら早く行けだと").input, "「嫌なら早く行け」と言ったのか！？")
        XCTAssertEqual(SpokenJapanese.Plan("寒けりゃ着て").input, "もし寒いのなら、着て")
        for source in ["休みだと聞いた", "雨だと困る", "学生だと"] {
            XCTAssertEqual(SpokenJapanese.Plan(source).input, source)
        }
        XCTAssertEqual(SpokenJapanese.Plan("父が妹を迎えに行く").render("爸爸會幫我妹妹拿包包"), "爸爸會幫我妹妹拿包包")
    }
}

extension VisualEvidenceTests {
    func testPunctuationAtLeftRequiresTwoUprightRuns() {
        let row = TextLine(text: "！読物", box: CGRect(x: 20, y: 40, width: 60, height: 36), vertical: false)
        let short = TextLine(text: "何を", box: CGRect(x: 62, y: 43, width: 15, height: 32), vertical: true)
        let long = TextLine(text: "きました", box: CGRect(x: 42, y: 62, width: 16, height: 70), vertical: true)
        XCTAssertFalse(JapaneseOCR.crossesColumns(row, candidates: [short]))
        XCTAssertFalse(JapaneseOCR.crossesColumns(row, candidates: [long, long]))
        XCTAssertTrue(JapaneseOCR.crossesColumns(row, candidates: [short, long]))
        XCTAssertEqual(SpokenJapanese.Plan("あ…おい来るな").render("啊…餵，不要來"), "啊…喂，不要來")
    }

    func testHeadingRequiresSeparatedFaintTailAndUnderline() throws {
        let line = TextLine(text: "山田葵：3", box: CGRect(x: 20, y: 36, width: 116, height: 28), vertical: false)
        for underlined in [true, false] {
            let (_, area) = try sample { m in
                for x in [21, 47, 73] { m(x, 40, 24, 17) }
                m(104, 43, 6, 2)
                m(104, 51, 6, 2)
                if underlined { m(20, 66, 116, 3) }
            }
            XCTAssertEqual(area.cleanHeading(line).text, underlined ? "山田葵" : line.text)
        }
    }
}

extension VisualEvidenceTests {
    func testDetachedQuestionNeedsMatchingPixels() throws {
        let line = TextLine(text: "見せて", box: CGRect(x: 42, y: 42, width: 16, height: 58), vertical: true)
        let row = TextLine(text: "？細工", box: CGRect(x: 20, y: 40, width: 60, height: 35), vertical: false)
        let (_, area) = try sample { m in
            m(26, 43, 8, 2)
            m(32, 45, 2, 4)
            m(29, 49, 4, 2)
            m(29, 51, 2, 3)
            m(29, 56, 2, 2)
        }
        XCTAssertEqual(area.restoreDetachedMark(line, rows: [row]).text, "見せて？")
        let (_, empty) = try sample { _ in }
        XCTAssertEqual(empty.restoreDetachedMark(line, rows: [row]).text, "見せて")
        XCTAssertEqual(area.restoreDetachedMark(line, rows: []).text, "見せて")
    }
}
