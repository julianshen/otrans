import XCTest

@testable import OTransCore

final class HyRevisionTests: XCTestCase {
    func testWrittenClockHoursRequireMatchingValueAndUnit() {
        for (s, c) in [("3時", "三點"), ("２時", "兩點"), ("10時", "十點"), ("12時", "十二時"), ("23時", "二十三點")] {
            let source = "明日は" + s + "に出発"
            let candidate = "明天" + c + "出發"
            let review = HyRevision(source: source, baseline: "明天4點出發")
            XCTAssertTrue(review.accepts(candidate, protectedNames: []))
            XCTAssertFalse(HyRevision(source: source, baseline: candidate).needsReview)
        }
        let review = HyRevision(source: "3時に集合", baseline: "4點集合")
        for bad in ["十三點集合", "三人集合", "三點或四點集合", "二十三點集合", "三點4分集合"] {
            XCTAssertFalse(review.accepts(bad, protectedNames: []))
        }
        XCTAssertFalse(HyRevision(source: "3時間", baseline: "4小時").accepts("三點", protectedNames: []))
    }

    func testNoEditsWithoutEvidence() {
        for (source, first, other) in [
            ("もう帰るの？", "要回去了嗎？", "你要回家了嗎？"),
            ("あれだけ…", "就那些…", "那…"),
            ("泣いていないよ", "我沒有哭", "我沒想到哭"),
            ("君の鞄", "我的背包", "你的背包"),
        ] {
            let review = HyRevision(source: source, baseline: first)
            XCTAssertFalse(review.needsReview)
            XCTAssertFalse(review.accepts(other, protectedNames: []))
        }
    }

    func testRepairAndVeto() {
        let q = HyRevision(source: "まだ3人来ないの？", baseline: "還有3人沒來")
        XCTAssertTrue(q.accepts("還有3人沒來嗎？", protectedNames: []))
        for bad in ["還有3個人沒來", "還有3人來嗎？", "還有4人沒來嗎？", "你還有3人沒來嗎？", "嗎？"] {
            XCTAssertFalse(q.accepts(bad, protectedNames: []))
        }
        let person = HyRevision(source: "僕が勝った", baseline: "你贏了")
        XCTAssertTrue(person.accepts("我贏了", protectedNames: []))
        XCTAssertFalse(person.accepts("我們不會輸", protectedNames: []))
        let number = HyRevision(source: "明日は１３時", baseline: "明天3點")
        XCTAssertTrue(number.accepts("明天13點", protectedNames: []))
        let kana = HyRevision(source: "まだ知らない", baseline: "まだ知らない")
        XCTAssertTrue(kana.accepts("還不知道", protectedNames: []))
        XCTAssertFalse(kana.accepts("已經知道", protectedNames: []))
        let negative = HyRevision(source: "今日は来ません", baseline: "今天會來")
        XCTAssertTrue(negative.accepts("今天不會來", protectedNames: []))
        let name = HyRevision(source: "見えた？", baseline: "看見小夏了")
        XCTAssertFalse(name.accepts("看見了嗎？", protectedNames: ["小夏"]))
    }

    func testSkipNoEvidenceAndPreserveOnFailure() async throws {
        var second = Dialogue(text: "はい", box: .zero)
        second.speakerCue = .reply
        let pair = [Dialogue(text: "来ますか？", box: .zero), second]
        var count = 0
        for first in ["會來嗎？", "會來"] {
            let out = try await PageTranslation.translateContextual(
                pair, names: ReadingNames(),
                guided: { _, _ in
                    count += 1
                    throw TranslationError.server(503)
                }
            ) { _, _, _ in [first, "好的"] }
            XCTAssertEqual(out[0].text, first)
            XCTAssertFalse(out[0].usedSpeakerContext)
        }
        XCTAssertEqual(count, 1)
    }

    func testCancellationIsNotAFallback() async throws {
        var second = Dialogue(text: "帰る", box: .zero)
        second.speakerCue = .reply
        do {
            _ = try await PageTranslation.translateContextual(
                [Dialogue(text: "帰る？", box: .zero), second], names: ReadingNames(),
                guided: { _, _ in throw CancellationError() }
            ) { _, _, _ in ["回去", "回去"] }
            XCTFail("Cancellation swallowed")
        } catch is CancellationError {}
    }
}
