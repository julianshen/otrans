import XCTest

@testable import OTransCore

final class DisplayLetteringTests: XCTestCase {
    func testIndependentReadingsOfExtendedSound() {
        func read(_ s: String) -> MangaReading {
            .init(text: s, confidence: Array(repeating: 0.8, count: s.count))
        }
        let whole = [read("バァァー"), read("バキン")]
        XCTAssertEqual(DisplayLettering.reconcile(whole, tail: [read("アアン")]), "バァァン")
        XCTAssertEqual(SoundEffect.gloss("バァァン"), "砰——")
        XCTAssertEqual(SoundEffect.gloss("ヒュウゥ"), "咻——")
        XCTAssertNil(DisplayLettering.reconcile([whole[0]], tail: [read("アアン")]))
        XCTAssertNil(DisplayLettering.reconcile(whole, tail: [read("オオン")]))
        XCTAssertNil(DisplayLettering.reconcile(whole, tail: [read("アアッ")]))
        XCTAssertNil(SoundEffect.gloss("ゲーム"))
    }

    func testRejectsImpossibleTextDensityAndMusicSymbols() throws {
        let bad = MangaOCR.Region(
            text: String(repeating: "架空の文章", count: 8), box: [100, 300, 55, 29], vertical: false)
        let valid = MangaOCR.Region(text: "休日", box: [100, 300, 55, 29], vertical: false)
        let notes = MangaOCR.Region(text: "♪♪「日」♫", box: [400, 300, 50, 80], vertical: true)
        let result = try MangaOCR.dialogues(
            [bad, valid, notes], size: .init(width: 1000, height: 800), scale: 1)
        XCTAssertEqual(result.map(\.text), ["休日"])
    }

    func testPreserveUnknownActorAndDirection() {
        XCTAssertEqual(ImplicitSubject.render("難道你覺得很方便嗎？", source: "便利だと思ってるのかしら？"), "難道覺得很方便嗎？")
        XCTAssertEqual(ImplicitSubject.render("跑上三樓來找我很累", source: "三階まで走っていくのは疲れる"), "跑上三樓很累")
        XCTAssertEqual(ImplicitSubject.render("進門時，大家都笑了", source: "入った時笑った"), "進門時，笑了")
        for (ja, zh) in [
            ("彼は来るのかな", "他打算過來嗎"), ("君もそう思うのかな", "你覺得也是這樣嗎"),
            ("走って来てくれた", "跑來找我真好"), ("登っていくと会える", "爬上樓去見她"),
            ("帰った時みんな笑った", "回來時，大家都笑了"), ("「行くのかな」", "你打算去嗎"),
        ] {
            XCTAssertEqual(ImplicitSubject.render(zh, source: ja), zh)
        }
    }
}
