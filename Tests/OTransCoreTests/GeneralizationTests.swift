import AppKit
import XCTest

@testable import OTransCore

final class GeneralizationTests: XCTestCase {
    func testDefaultAndNameBoundaries() {
        XCTAssertEqual(ModelPreset.defaultModel, .hyMT)
        XCTAssertEqual(ModelPreset(model: "translategemma:4b"), .translateGemma)
        for name in ["弥勒", "彌勒", "ミロク"] {
            let plan = SpokenJapanese.Plan(name + "を呼んで")
            XCTAssertEqual(plan.input, "弥勒を呼んで")
            XCTAssertEqual(plan.render("把米羅克叫來"), "把彌勒叫來")
        }
        XCTAssertEqual(SpokenJapanese.Plan("聞けミロク！").render("聽著！"), "彌勒，聽著！")
        XCTAssertEqual(SpokenJapanese.Plan("ミロクの家").render("他家"), "他家")
        for source in ["ミロクス", "カミロク", "ミロク・ホテル", "誰だ"] {
            let plan = SpokenJapanese.Plan(source)
            XCTAssertEqual(plan.input, source)
            XCTAssertEqual(plan.render("米羅克"), "米羅克")
        }
    }

    func testIdiomsAndLiteralUses() {
        func plan(_ text: String) -> SpokenJapanese.Plan { .init(text) }
        XCTAssertEqual(plan("いえ、結構です。").render("沒關係。"), "不用了。")
        XCTAssertEqual(plan("結構ですっ…！").render("沒關係"), "不用了…！")
        XCTAssertEqual(plan("お：おいっ").render("餵"), "喂…喂")
        XCTAssertEqual(plan("目をそらすな！").render(""), "別移開視線！")
        XCTAssertTrue(plan("悪人の手にかかる前に").input.contains("被害者"))
        XCTAssertTrue(plan("まさに地獄の沙汰だ！").input.contains("地獄でしか"))
        for text in ["それで結構です", "結構ですか？", "「いえ、結構です」", "地獄の沙汰も金次第", "大人の手をつなぐ", "時計職人の手にかかる", "おいしい"] {
            XCTAssertEqual(plan(text).input, text)
        }
    }
}

extension GeneralizationTests {
    func testAlignedNeighborIgnoresRubyAndSeparatesTouchingCharacters() throws {
        let ctx = try XCTUnwrap(
            CGContext(
                data: nil, width: 128, height: 180, bitsPerComponent: 8, bytesPerRow: 128,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 128, height: 180))
        func ink(_ x: Int, _ y: Int, _ width: Int, _ height: Int) {
            ctx.setFillColor(gray: 0, alpha: 1)
            ctx.fill(CGRect(x: x, y: 180 - y - height, width: width, height: height))
        }
        let seed = TextLine(
            text: "ですか", box: CGRect(x: 24, y: 36, width: 16, height: 48), vertical: true)
        for y in [36, 52, 68] {
            ink(46, y, 16, 3)
            ink(46, y + 3, 3, 11)
            ink(64, y, 6, 5)
        }
        ink(56, 49, 1, 3)
        let area = ReadingArea(image: try XCTUnwrap(ctx.makeImage()), scale: 1)
        let found = try XCTUnwrap(area.alignedColumn(beside: seed, direction: 1))
        XCTAssertEqual(found.cells.count, 3)
        XCTAssertEqual(found.box.maxX, 62)
        XCTAssertNil(area.alignedColumn(beside: seed, direction: -1))
        let neighbor = TextLine(text: "本当に", box: found.box, vertical: true)
        XCTAssertFalse(area.hasDivider(seed, neighbor))
        ink(42, 36, 2, 48)
        let split = ReadingArea(image: try XCTUnwrap(ctx.makeImage()), scale: 1)
        XCTAssertTrue(split.hasDivider(seed, neighbor))
        XCTAssertEqual(
            Layout.group([seed, neighbor], size: area.size, divided: split.hasDivider).count, 2)
        XCTAssertEqual(
            Layout.group([seed, neighbor], size: area.size, divided: area.hasDivider).first?.text,
            "本当にですか")
    }
}

extension GeneralizationTests {
    func testOnlyExtendMatchingColumns() {
        XCTAssertEqual(JapaneseOCR.extendedReading("友人だとし", "友人だどして"), "友人だとして")
        XCTAssertNil(JapaneseOCR.extendedReading("友人だとし", "友達だとして"))
        XCTAssertNil(JapaneseOCR.extendedReading("はし", "ばしら"))
        XCTAssertNil(JapaneseOCR.extendedReading("知っている", "知って"))
    }

    func testRefusalEchoDependsOnPriorBubble() {
        let echo = "一結構です「…っ"
        XCTAssertEqual(SpokenJapanese.Plan(echo, previous: "結構ですっ…").render("一沒關係"), "「不用了」…？")
        XCTAssertEqual(SpokenJapanese.Plan(echo, previous: "それで結構です").input, echo)
        XCTAssertEqual(SpokenJapanese.Plan("美人局かよ！！").render("美人局"), "是仙人跳啊！！")
    }
}

extension GeneralizationTests {
    func testVerticalColumnsMustAgreeBeforeDiscardingRow() {
        let row = TextLine(text: "明今", box: CGRect(x: 10, y: 20, width: 35, height: 16), vertical: false)
        let cols = [10, 30].map { x in
            TextLine(
                text: x == 10 ? "明日も" : "今日は", box: CGRect(x: x, y: 20, width: 15, height: 48),
                vertical: true, glyphsAligned: true)
        }
        XCTAssertEqual(JapaneseOCR.reconcile(cols, horizontalLines: [row]).count, 2)
        XCTAssertTrue(JapaneseOCR.reconcile([cols[0]], horizontalLines: [row]).contains { !$0.vertical })
    }
}

extension GeneralizationTests {
    func testNameCallsAndLongVowels() {
        XCTAssertEqual(SpokenJapanese.Plan("分かったよヒカル…").render("知道了，ヒカル…"), "知道了，光…")
        XCTAssertEqual(SpokenJapanese.Plan("急げよリサ！").render("快啊麗莎！"), "快啊莉莎！")
        XCTAssertEqual(SpokenJapanese.Plan("リサーチ").render("麗莎"), "麗莎")
        XCTAssertEqual(Layout.cleanVertical("コIヒI！"), "コーヒー！")
        XCTAssertEqual(Layout.cleanVertical("1人で11時"), "1人で11時")
    }
}

extension GeneralizationTests {
    func testNegativeSlangAndElongation() {
        let complaint = Layout.cleanVertical("笑えね！よ！どこがだ！？")
        XCTAssertEqual(SpokenJapanese.Plan(complaint).render("好笑"), "一點都不好笑！哪裡啊！？")
        XCTAssertEqual(Layout.cleanVertical("じゃね1の！？"), "じゃねーの！？")
        XCTAssertEqual(Layout.cleanVertical("朝までに3本って言ったのによ111"), "朝までに3本って言ったのによー")
        XCTAssertEqual(Layout.cleanVertical("ね11時に"), "ね11時に")
        XCTAssertEqual(SpokenJapanese.Plan("放っとけよ").render(""), "別管了")
        XCTAssertEqual(SpokenJapanese.Plan("放っておけば").input, "放っておけば")
    }

    func testAdjacentNamesAndUnrelatedWords() {
        let names = SpokenJapanese.Plan("ヒカルリサに厳しくね？")
        XCTAssertEqual(names.input, "ヒカルは、リサに厳しすぎないか？")
        XCTAssertEqual(names.render("希卡爾對莉薩太嚴了嗎？"), "光對莉莎太嚴了嗎？")
        XCTAssertEqual(SpokenJapanese.Plan("リサヒカルを知ってる？").input, "リサは、ヒカルを知ってる？")
        XCTAssertEqual(SpokenJapanese.Plan("日光が眩しい").render("日光很刺眼"), "日光很刺眼")
        XCTAssertEqual(SpokenJapanese.Plan("ご飯を食べる").render("吃點心"), "吃點心")
    }
}

extension GeneralizationTests {
    func testNamesAndRhetoricalQuestions() {
        XCTAssertEqual(SpokenJapanese.Plan("ヒカルリサに厳しくね？").render("比卡爾對麗莎太嚴了嗎？"), "光對莉莎太嚴了嗎？")
        XCTAssertEqual(SpokenJapanese.Plan("なにそれ？マジウケる！！").render("超讚"), "那是什麼？笑死我了！！")
        XCTAssertEqual(SpokenJapanese.Plan("バカじゃないの！？").render("不笨"), "是白痴嗎！？")
        XCTAssertEqual(SpokenJapanese.Plan("姉さんの見合い").render("姊姊的約會"), "姊姊的相親")
        XCTAssertEqual(SpokenJapanese.Plan("デート").render("約會"), "約會")
    }
}

extension GeneralizationTests {
    func testNameHintsUseOnlyWholeNames() {
        let input = CharacterNames.prepare("ヒカルリサに厳しい")
        XCTAssertEqual(CharacterNames.forModel(input), "【光】は、【莉莎】に厳しい")
        XCTAssertEqual(CharacterNames.restore("【光】對【莉莎】很嚴格", for: "ヒカルリサに厳しい"), "光對莉莎很嚴格")
        XCTAssertEqual(CharacterNames.forModel("リサーチ"), "リサーチ")
        XCTAssertEqual(CharacterNames.restore("【光】", for: "太陽"), "【光】")
    }
}

extension GeneralizationTests {
    func testAddressRecoveryAndDoubleNegation() {
        XCTAssertEqual(SpokenJapanese.Plan("待てミーロク！").render("站住，米羅克！"), "站住，彌勒！")
        XCTAssertEqual(SpokenJapanese.Plan("ミーロクの店").input, "ミーロクの店")
        XCTAssertEqual(SpokenJapanese.Plan("おいリサ！").render("餵莉莎！"), "喂，莉莎！")
        XCTAssertEqual(SpokenJapanese.Plan("猫に餌をやる").render("餵小貓"), "餵小貓")
        XCTAssertTrue(SpokenJapanese.Plan("先生の目にとまんねえわけねえだろ").input.contains("必ず"))
        XCTAssertEqual(SpokenJapanese.Plan("先生の目にとまんねえ").input, "先生の目にとまんねえ")
    }
}

extension GeneralizationTests {
    func testSlangObligationAndIntervention() {
        XCTAssertEqual(SpokenJapanese.Plan("なぜ行かなきゃなんねんだよ").input, "なぜ行かなければならないのだよ")
        XCTAssertEqual(SpokenJapanese.Plan("助け舟なんか出したら").input, "助けようとしたら")
        XCTAssertEqual(SpokenJapanese.Plan("舟を出したら").input, "舟を出したら")
    }
}
