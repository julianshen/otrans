import CoreGraphics
import XCTest

@testable import OTransCore

final class UnseenPageTests: XCTestCase {
    func testVerticalDotRunsButNotNamesAndTimes() {
        XCTAssertEqual(Layout.cleanVertical("⋯・・・行こう：・：・！？"), "…行こう…！？")
        XCTAssertEqual(Layout.cleanVertical("駅で 会おう：：："), "駅で会おう…")
        XCTAssertEqual(Layout.cleanVertical("アン・リーは12：30に来る"), "アン・リーは12：30に来る")
        XCTAssertEqual(Layout.cleanVertical("急げ！"), "急げ！")
    }

    func testRestoreMarkAfterEllipsis() throws {
        let ctx = try XCTUnwrap(
            CGContext(
                data: nil, width: 96, height: 160, bitsPerComponent: 8, bytesPerRow: 96,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 96, height: 160))
        func mark(_ x: Int, _ y: Int, _ w: Int, _ h: Int) {
            ctx.setFillColor(gray: 0, alpha: 1)
            ctx.fill(CGRect(x: x, y: 160 - y - h, width: w, height: h))
        }
        func restored() throws -> TextLine {
            let area = ReadingArea(image: try XCTUnwrap(ctx.makeImage()), scale: 1)
            return area.restorePunctuation(
                TextLine(text: "誰だ", box: CGRect(x: 30, y: 20, width: 18, height: 40), vertical: true))
        }
        for y in [64, 70, 76] { mark(38, y, 2, 2) }
        mark(38, 83, 2, 10)
        XCTAssertEqual(try restored().text, "誰だ…")
        mark(38, 95, 2, 2)
        XCTAssertEqual(try restored().text, "誰だ…！")
        mark(35, 83, 7, 2)
        XCTAssertEqual(try restored().text, "誰だ…？")
        XCTAssertEqual(try restored().box.maxY, 97)
    }

    func testColloquialVariantsAndMidSentencePause() {
        for source in ["落ち着けよ！", "落ちつけ！", "落ちつけよ！"] {
            XCTAssertEqual(SpokenJapanese.Plan(source).render(""), "冷靜點！")
        }
        XCTAssertEqual(SpokenJapanese.Plan("待て…落ちつけよ！").render(""), "站住…冷靜點！")
        for text in ["落ちつけないよ", "お母さん…の話", "「森に帰ろう杏」", "もう落ち着けたよ"] {
            XCTAssertEqual(SpokenJapanese.Plan(text).input, text)
        }
        XCTAssertEqual(SpokenJapanese.Plan("村に帰ろう花子").input, "一緒に村に帰ろう、花子")
    }

    func testNoisyReadingRequiresEvidence() {
        XCTAssertTrue(JapaneseOCR.shouldReplace("二人の手", with: "二人の手紙", context: []))
        XCTAssertFalse(JapaneseOCR.shouldReplace("二人の手紙", with: "二人の手", context: []))
        XCTAssertFalse(JapaneseOCR.shouldReplace("森を・・・！？", with: "林を…！？", context: []))
        XCTAssertFalse(JapaneseOCR.shouldReplace("人間：：", with: "人間：：に：", context: []))
    }

    func testKinshipIsNotSwappedOrRewrittenInQuotations() {
        XCTAssertEqual(SpokenJapanese.Plan("姉さんの自転車").render("妹妹的腳踏車"), "姊姊的腳踏車")
        XCTAssertEqual(SpokenJapanese.Plan("姉さんと妹").render("姊姊和妹妹"), "姊姊和妹妹")
        XCTAssertEqual(SpokenJapanese.Plan("「兄さん」と弟").render("「哥哥」和弟弟"), "「哥哥」和弟弟")
    }

    func testEchoQuestionAndConcessiveAreDistinct() {
        XCTAssertEqual(SpokenJapanese.Plan("試験だって…？").input, "試験と言ったのか…？")
        XCTAssertEqual(SpokenJapanese.Plan("学生だって分かる").input, "学生だって分かる")
        XCTAssertEqual(SpokenJapanese.Plan("どうせ負ける").render("果然會輸"), "反正會輸")
    }

    func testChapterTitleAndNamesAreDistinct() {
        XCTAssertEqual(SpokenJapanese.Plan("第七話◎ニートと猫").render("第七集◎尼克和貓"), "第七話◎尼特族和貓")
        XCTAssertEqual(SpokenJapanese.Plan("第三話◎ニックと猫").render("第三集◎尼克和貓"), "第三話◎尼克和貓")
        XCTAssertEqual(SpokenJapanese.Plan("ニックの家").render("尼克的家"), "尼克的家")
        XCTAssertEqual(SpokenJapanese.Plan("大富豪だ").render("大富豪"), "大富豪")
    }
}
