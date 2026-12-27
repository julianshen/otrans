import XCTest
@testable import OTransCore

final class SentenceTranslationTests: XCTestCase {
    private func row(_ source: String, _ x: Double) -> Dialogue {
        Dialogue(text: source, box: CGRect(x:x, y:0.3, width:0.06, height:0.19), vertical:true)
    }

    func testOneInputTwoOriginalFrames() async throws {
        let rows = [row("明日の朝には",0.8), row("駅に着くよ",0.72)]
        let output = try await SentenceTranslation.translate(rows) { lines in
            XCTAssertEqual(lines.map(\.text), ["明日の朝には駅に着くよ"])
            return [lines[0].translated("明天早上，就會到車站了。")]
        }
        XCTAssertEqual(output.map(\.text), ["明天早上，","就會到車站了。"])
        XCTAssertEqual(output.map(\.box), rows.map(\.box))
        XCTAssertEqual(output.map(\.translationGroup), [0,0])
        XCTAssertTrue(output.allSatisfy(\.vertical))
    }

    func testIsolationAndLocalFallback() async throws {
        let one = row("君の声を",0.8), two = row("聞きたい",0.72)
        for cue in [SpeakerCue.opposingTails, .differentVoice, .reply, .conflicting] {
            var reply = two
            reply.speakerCue = cue
            XCTAssertFalse(SentenceTranslation.joins(one, reply))
        }
        XCTAssertFalse(SentenceTranslation.joins(one,row("聞きたい",0.54)))
        XCTAssertFalse(SentenceTranslation.joins(row("本当？",0.8),two))
        var a = one, b = two
        a.characterID = 1
        b.characterID = 2
        XCTAssertFalse(SentenceTranslation.joins(a,b))
        var calls = 0
        let output = try await SentenceTranslation.translate([one,two,row("待って！",0.3)]) { input in
            calls += 1
            XCTAssertEqual(input.count,calls == 1 ? 3 : 1)
            let answers = calls == 1 ? ["你的聲音","我想聽","等等！"] : ["好"]
            return zip(input,answers).map { $0.translated($1) }
        }
        XCTAssertEqual(calls,2)
        XCTAssertEqual(output.map(\.text),["你的聲音","我想聽","等等！"])
        XCTAssertTrue(output.allSatisfy { $0.translationGroup == nil })
    }

    func testPreserveUnaffectedSlotsAndAnchors() async throws {
        let rows = [row("ここは",0.83),row("図書館ですか？",0.76),row("はい",0.33)]
        let output = try await SentenceTranslation.translate(rows) { input in
            let answers = input.count == 3 ? ["這裡是","圖書館？","對"] : ["這裡是圖書館嗎？"]
            return zip(input, answers).map { $0.translated($1) }
        }
        XCTAssertEqual(output.map(\.text), ["這裡是","圖書館嗎？","對"])
        XCTAssertEqual(output.map(\.translationGroup), [0,0,nil])
        XCTAssertEqual(output.map(\.box),rows.map(\.box))
    }

    func testThreePartsKeepAllCharacters() throws {
        let text = "天一亮，我就出發，去找你。"
        let parts = try XCTUnwrap(SentenceTranslation.split(text, sources: [
            row("夜が明けたら",0.8), row("出発して",0.73), row("会いに行く",0.66)]))
        XCTAssertEqual(parts.count,3)
        XCTAssertEqual(parts.joined(),text)
        XCTAssertNil(SentenceTranslation.split("まだ", sources:[row("一",0.8),row("二",0.72)]))
    }
}
