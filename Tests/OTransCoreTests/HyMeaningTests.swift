import XCTest

@testable import OTransCore

final class HyMeaningTests: XCTestCase {
    func testDefaultAndAlternatives() throws {
        XCTAssertEqual(TranslationEngine.defaultEngine, .mlx)
        for value in [TranslationEngine.ollama, .apple, .mlx] {
            XCTAssertEqual(
                try JSONDecoder().decode(TranslationEngine.self, from: JSONEncoder().encode(value)), value)
        }
    }

    func testFinalPredicate() {
        for (source, wrong, correct) in [
            ("急いで戻らなければならない", "不能趕快回去", "必須趕快回去"),
            ("守らなければならない約束がある", "有不能遵守的約定", "有必須遵守的約定"),
            ("明日は来なくてもいい", "明天不能來", "明天不用來"),
            ("ここで走ってはいけません", "必須在這裡跑", "不能在這裡跑"),
            ("知らない。まだ読んでいません", "不知道。已經讀過", "不知道。還沒讀過"),
            ("何も聞かなかったんだ", "聽到了", "沒聽到"),
        ] {
            let review = HyRevision(source: source, baseline: wrong)
            XCTAssertNotNil(review.hint, source)
            XCTAssertTrue(review.accepts(correct, protectedNames: []), source)
            XCTAssertFalse(HyRevision(source: source, baseline: correct).needsReview, source)
        }
        for s in ["危ない！", "少ないよ", "行きませんか？", "悪くないわけじゃない", "「行かない」", "見ないこともない"] {
            XCTAssertNil(HyPolarity(s), s)
        }
    }

    func testSingleSlotRetryAndVeto() async throws {
        for reply in ["必須出發", "不應出發", "你必須出發", "必須在3點出發"] {
            let result = try await PageTranslation.translateContextual(
                [Dialogue(text: "出発しないといけない", box: .zero)], names: ReadingNames(),
                guided: { _, note in
                    XCTAssertTrue(note.contains("必须"))
                    return "[1] " + reply
                }
            ) { _, _, _ in ["不能出發"] }
            XCTAssertEqual(result.first?.text, reply == "必須出發" ? reply : "不能出發")
        }
    }

    func testNameAlignmentAndBoundaries() async throws {
        var n = ReadingNames()
        let a = "アデル先生が来る"
        let b = "アデル先生を待つ"
        n.observe([a, b, "マリナ博士とエリナ博士"])
        let groups = [a, b].map { Dialogue(text: $0, box: .zero) }
        let out = try await PageTranslation.translate(groups, names: n) { _ in ["阿黛爾老師來了", "亞黛兒老師還沒來"] }
        XCTAssertEqual(out.last?.text, "阿黛爾老師還沒來")
        n.observeTranslation(a, "阿黛爾老師來了")
        n.observeTranslation("マリナ博士とエリナ博士", "瑪麗娜博士和艾琳娜博士")
        XCTAssertEqual(n.forModel("アデルはアデル先生だ"), "【阿黛爾】は【阿黛爾】先生だ")
        XCTAssertEqual(n.forModel("アデルスとマリナとエリナ"), "アデルスとマリナとエリナ")
        XCTAssertEqual(n.consistent("我找亞黛兒老師", for: b), "我找亞黛兒老師")
        XCTAssertEqual(n.consistent("亞黛兒老師", for: "あの先生"), "亞黛兒老師")
        let review = HyRevision(source: b, baseline: "等亞黛兒老師", required: ["阿黛爾"])
        XCTAssertTrue(review.accepts("等阿黛爾老師", protectedNames: []))
        XCTAssertFalse(review.accepts("等別的老師", protectedNames: []))
    }

    func testContractedPredicatesAndSourceOfReport() {
        XCTAssertEqual(SpokenJapanese.Plan("待ってらんねえ！").input, "待ってはいられない！")
        XCTAssertEqual(SpokenJapanese.Plan("遊んでらんねーよ").input, "遊んではいられないよ")
        XCTAssertEqual(SpokenJapanese.Plan("それはごめんだ！").input, "それはお断りだ！")
        XCTAssertEqual(SpokenJapanese.Plan("ごめんだけど").input, "ごめんだけど")
        XCTAssertEqual(SpokenJapanese.Plan("帰ったってマリナに聞いた").input, "「帰った」とマリナから聞いた")
        XCTAssertEqual(SpokenJapanese.Plan("帰ったって仕方ない").input, "帰ったって仕方ない")
        XCTAssertEqual(SpokenJapanese.Plan("お兄さんさリナさんが帰ったよ").input, "お兄さんは、リナさんが帰ったよ")
        XCTAssertEqual(SpokenJapanese.Plan("お父さんさ田中さんが来たよ").input, "お父さんは、田中さんが来たよ")
        XCTAssertEqual(SpokenJapanese.Plan("お父さんさすがだね").input, "お父さんさすがだね")
        XCTAssertEqual(SpokenJapanese.Plan("「待ってらんねえ」").input, "「待ってらんねえ」")
        XCTAssertEqual(HyPolarity("待ってらんねえ！"), .negative)
    }

    func testRanksAndAmbiguousNames() {
        var n = ReadingNames()
        n.observe(["アリス少尉", "ダニエル大佐", "アリス少尉とダニエル大佐"])
        n.observeTranslation("アリス少尉とダニエル大佐", "艾莉絲少尉和丹尼爾上校")
        XCTAssertTrue(n.aliases.isEmpty)
        n.observeTranslation("ダニエル大佐", "丹尼爾上校")
        XCTAssertEqual(n.forModel("ダニエル大佐が来る"), "【丹尼爾】大佐が来る")
        XCTAssertEqual(n.forModel("ダニエル・スミス"), "ダニエル・スミス")
    }
}

extension HyMeaningTests {
    func testObligationIsNotProhibition() {
        XCTAssertEqual(SpokenJapanese.Plan("失敗しないといけない").input, "失敗する必要がある")
        XCTAssertEqual(SpokenJapanese.Plan("報告しなければなりません").input, "報告する必要があります")
        for s in ["無理してはいけない", "確認しないと危ない", "「移動しないといけない」", "話さなければならない"] {
            XCTAssertEqual(SpokenJapanese.Plan(s).input, s)
        }
    }
}
