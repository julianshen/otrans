import XCTest

@testable import OTransCore

final class HandLetteringTests: XCTestCase {
    func testDifferentPredicatesAndTypesOfDislocation() {
        for (source, expected) in [
            ("ここで待ってくれ、次の列車を！", "次の列車をここで待ってくれ！"),
            ("見つけたか、青い鳥を？", "青い鳥を見つけたか？"),
            ("間に合うのかなもし雪が降ったら…", "もし雪が降ったら、間に合うのかな…？"),
            ("不思議だなあの人は…", "あの人は不思議だな…"),
            ("…どこにいるんだ彼は？", "…彼はどこにいるんだ？"),
            ("開けるこの鍵で扉を", "この鍵で扉を開ける"),
            ("直す。直して届ける自分の足で荷物を", "直す。直して、自分の足で荷物を届ける"),
        ] {
            XCTAssertEqual(JapaneseInversion.normalize(source), expected)
        }
        for s in [
            "彼が選んだ本を", "「助けてくれ、妹を」", "これは冗談だあの人は", "まだかな…その時まで",
            "壊れた時計を、指輪を", "手を貸してくれ、友人を", "窓を開けたら", "ここで描く絵を",
        ] {
            XCTAssertEqual(JapaneseInversion.normalize(s), s)
        }
    }

    func testSplitRequiresTwoAgreeingColumns() throws {
        let square = MangaRect(x: 12, y: 20, w: 40, h: 41)
        let read = MangaReading(text: "トン", confidence: [0.9, 0.96])
        XCTAssertEqual(MangaEffects.repetition("トトン", box: square) { _ in read }, "トントン")
        XCTAssertNil(
            MangaEffects.repetition("トトン", box: square) { col in
                col.x == square.x ? read : MangaReading(text: "タン", confidence: [0.95, 0.9])
            })
        XCTAssertNil(
            MangaEffects.repetition("トトン", box: square) { _ in
                MangaReading(text: "トン", confidence: [0.25, 0.7])
            })
        XCTAssertEqual(SoundEffect.gloss("トントン"), "咚咚")
    }

    func testJoinedEffectRequiresIndependentConfirmation() {
        var group = Dialogue(text: "ゴー", box: .zero)
        let a = MangaReading(text: "ーゴッ", confidence: [0.1, 0.5, 0.8])
        let b = MangaReading(text: "ごっ", confidence: [0.8, 0.7])
        XCTAssertNil(MangaEffects.joinedSound([a, b], among: [group]))
        group.isSoundEffect = true
        XCTAssertNil(MangaEffects.joinedSound([a], among: [group]))
        XCTAssertEqual(MangaEffects.joinedSound([a, b], among: [group]), "ゴーゴッ")
        XCTAssertEqual(SoundEffect.gloss("ゴーゴッ"), "轟——轟")
    }

    func testDuplicateNestedClauseOnly() {
        let large = Dialogue(
            text: "朝だよ。急いで！", box: CGRect(x: 0, y: 0, width: 100, height: 110), vertical: true)
        let inner = Dialogue(text: "朝だよ。", box: CGRect(x: 40, y: 10, width: 50, height: 60), vertical: true)
        let separate = Dialogue(text: inner.text, box: inner.box.offsetBy(dx: 200, dy: 0), vertical: true)
        XCTAssertEqual(
            MangaOCR.removeContainers([large, inner, separate]).map(\.box), [large.box, separate.box])
        XCTAssertEqual(MangaOCR.removeContainers([large, inner.translated("別の話だ")]).count, 2)
    }
}

extension HandLetteringTests {
    func testSplitQuestionAndUnrelatedNextSentence() {
        let continuation = SpokenJapanese.Plan("止められなかったのだろう", previous: "どうして――")
        XCTAssertTrue(continuation.input.hasPrefix("なぜ"))
        XCTAssertEqual(continuation.render("為什麼沒能阻止呢？"), "沒能阻止呢？")
        XCTAssertEqual(SpokenJapanese.Plan("雨が降るだろう", previous: "行くの？").input, "雨が降るだろう")
        XCTAssertEqual(JapaneseInversion.normalize("おかしいこんな話…"), "こんな話はおかしい…")
    }

    func testShortColumnIsPlacedBeforeItsNoun() {
        let noun = Dialogue(
            text: "秘密だ", box: CGRect(x: 0.35, y: 0.28, width: 0.04, height: 0.21), vertical: true)
        let genitive = Dialogue(
            text: "二人の", box: CGRect(x: 0.42, y: 0.31, width: 0.04, height: 0.12), vertical: true)
        let size = CGSize(width: 800, height: 900)
        XCTAssertEqual(MangaOCR.ordered([noun, genitive], size: size).first?.text, genitive.text)
        XCTAssertEqual(
            MangaOCR.ordered([noun, genitive.translated("知ってるの")], size: size).first?.text, noun.text)
    }
}

extension HandLetteringTests {
    func testUnstableGuessCannotSupplyText() {
        let a = MangaReading(text: "パキ", confidence: [0.75, 0.8])
        XCTAssertEqual(MangaSupplement.accepted(a, a), "パキ")
        XCTAssertNil(MangaSupplement.accepted(a, .init(text: "バキ", confidence: [0.92, 0.9])))
        XCTAssertNil(MangaSupplement.accepted(a, .init(text: "パキ", confidence: [0.3, 0.9])))
        XCTAssertEqual(MangaSupplement.elongated("ヒュウウウウ", "ヒュウウウッ"), "ヒュウウウ")
        XCTAssertNil(MangaSupplement.elongated("ヒュウウウウ", "ジュウウウッ"))
    }
}
