import XCTest

@testable import OTransCore

final class MangaOCRTests: XCTestCase {
    private let size = CGSize(width: 1000, height: 1000)

    func testBoxesDirectionAndChrome() throws {
        let output = try MangaOCR.dialogues(
            [
                .init(text: "名前", box: [100, 200, 100, 24], vertical: false),
                .init(text: "Ｄ市だ．．．！", box: [700, 210, 100, 200], vertical: true),
                .init(text: "ページ", box: [405, 20, 80, 10], vertical: false),
                .init(text: "ナビ", box: [420, 970, 50, 18], vertical: false),
                .init(text: "12", box: [420, 400, 50, 18], vertical: false),
            ], size: size, scale: 1)
        XCTAssertEqual(output.map(\.text), ["D市だ…！", "名前"])
        XCTAssertEqual(output.map(\.vertical), [true, false])
        XCTAssertEqual(output.first?.box.midX ?? 0, 0.75, accuracy: 0.001)
        XCTAssertEqual(output.first?.box.midY ?? 0, 0.31, accuracy: 0.001)
    }

    func testCountedReaderControlsDoNotEnterDialogueBatch() {
        let bar = CGRect(x: 0.4, y: 0.92, width: 0.15, height: 0.02)
        for label in ["[2]コメントを見る（１２３）", "【】新着レビューを読む(23件)", "『一感想を表示(1,290)よ"] {
            XCTAssertTrue(MangaOCR.isCountedControl(Dialogue(text: label, box: bar), size: size))
            XCTAssertFalse(MangaOCR.isCountedControl(Dialogue(text: label, box: bar, vertical: true), size: size))
            XCTAssertFalse(MangaOCR.isCountedControl(
                Dialogue(text: label, box: bar.offsetBy(dx: 0, dy: -0.5)), size: size))
        }
        for line in ["帰ってからコメントを見る", "コメントを見る？", "第十話（24）"] {
            XCTAssertFalse(MangaOCR.isCountedControl(Dialogue(text: line, box: bar), size: size))
        }
    }

    func testRejectInvalidGeometry() {
        for rect in [[], [0, 1, 2], [-15, 50, 12, 55], [0, 0, 0, 10], [970, 80, 31, 70]] {
            XCTAssertThrowsError(
                try MangaOCR.dialogues([.init(text: "異常", box: rect, vertical: true)], size: size, scale: 1))
        }
    }

    func testTwoDistinctBalloonsBeatDuplicateOuterBox() {
        let outer = Dialogue(text: "おはよう元気", box: CGRect(x: 0, y: 0, width: 1, height: 1), vertical: true)
        let a = Dialogue(text: "おはよう", box: CGRect(x: 0.6, y: 0, width: 0.4, height: 0.7), vertical: true)
        let b = Dialogue(text: "元気", box: CGRect(x: 0, y: 0.3, width: 0.4, height: 0.7), vertical: true)
        XCTAssertEqual(MangaOCR.removeContainers([outer, a, b]).map(\.text), [a.text, b.text])
        XCTAssertEqual(MangaOCR.removeContainers([a, outer]).count, 2)
        XCTAssertEqual(MangaOCR.removeContainers([outer, a, a]).count, 3)
    }

    func testSettingsAreIndependent() throws {
        XCTAssertEqual(OCREngine.defaultEngine, MangaOCR.installed ? .manga : .vision)
        XCTAssertTrue(OCREngine.defaultEngine.available)
        XCTAssertEqual(OCREngine.vision.resolved, .vision)
        XCTAssertEqual(OCREngine.manga.resolved, .defaultEngine)
        XCTAssertEqual(OCREngine.mangaScene.resolved, OCREngine.mangaScene.available ? .mangaScene : .defaultEngine)
        XCTAssertTrue(OCREngine.allCases.contains(.vision))
        XCTAssertEqual(try JSONDecoder().decode(OCREngine.self, from: Data(#""vision""#.utf8)), .vision)
        for item in OCREngine.allCases {
            XCTAssertEqual(try JSONDecoder().decode(OCREngine.self, from: JSONEncoder().encode(item)), item)
        }
        XCTAssertEqual(ModelPreset.defaultModel, .hyMT)
    }
}

extension MangaOCRTests {
    func testLineCoresAvoidRubyNextToDetectedText() {
        var pixels = [Float](repeating: 0, count: 160 * 128)
        for y in 12..<68 {
            for x in 30..<40 { pixels[y * 160 + x] = 0.9 }
            for x in 46..<54 { pixels[y * 160 + x] = 0.9 }
        }
        for y in 90..<100 { for x in 45..<132 { pixels[y * 160 + x] = 0.9 } }
        let cores = MangaDetector.components(
            pixels, stride: 160, in: .init(x: 0, y: 0, w: 160, h: 128), threshold: 0.45)
        var boxes = [MangaRect(x: 20, y: 10, w: 24, h: 65)]
        MangaDetector.supplement(cores, boxes: &boxes)
        XCTAssertEqual(boxes.count, 2)
        XCTAssertEqual(boxes.last, MangaRect(x: 37, y: 82, w: 103, h: 26))
    }

    func testGlyphConsensusDoesNotRewriteWholeAlternative() {
        let src = MangaReading(text: "君は走ろよ", confidence: [1, 1, 1, 0.5, 1])
        XCTAssertEqual(src.weak, 3)
        let alt = MangaReading(text: "僕は走るよ", confidence: Array(repeating: 0.9, count: 5))
        XCTAssertEqual(src.corrected([alt, alt]), "君は走るよ")
        for other in [
            MangaReading(text: "君は走れよ", confidence: alt.confidence),
            MangaReading(text: "僕は走るよ", confidence: Array(repeating: 0.4, count: 5)),
            MangaReading(text: "君は走る", confidence: alt.confidence),
        ] {
            XCTAssertEqual(src.corrected([alt, other]), src.text)
        }
        XCTAssertNil(MangaReading(text: "ああああ", confidence: [1, 0.1, 0.2, 1]).weak)
        XCTAssertNil(MangaReading(text: "こんにちは", confidence: [0.1, 1]).weak)
        let initial = MangaReading(text: "青い花だね", confidence: [0.1, 1, 1, 1, 1])
        let vote = MangaReading(text: "白い花だ", confidence: [1, 1, 1, 1])
        XCTAssertEqual(initial.corrected([vote, vote]), "白い花だね")
    }

    func testBeamBlocksOnlyExistingTrigrams() {
        var beam = MangaDecoder.Beam()
        beam.ids = [2, 10, 11, 12, 10, 11, 13, 10, 11]
        XCTAssertEqual(beam.banned, [12, 13])
        beam.ids.append(14)
        XCTAssertTrue(beam.banned.isEmpty)
    }
}

extension MangaOCRTests {
    func testNonverbalMarksAndWorkContext() throws {
        func read(_ text: String) throws -> [String] {
            try MangaOCR.dialogues(
                [.init(text: text, box: [400, 200, 40, 240], vertical: true)], size: size, scale: 1
            ).map(\.text)
        }
        XCTAssertTrue(try read("ー").isEmpty)
        XCTAssertTrue(try read("......").isEmpty)
        XCTAssertEqual(try read("あー....本当..？"), ["あー…本当…？"])
        XCTAssertEqual(try read("パイトを探す"), ["バイトを探す"])
        XCTAssertEqual(try read("アルパイト先"), ["アルパイト先"])
        XCTAssertEqual(try read("パイトさん"), ["パイトさん"])
    }

    func testOnlyConfirmedEffectsCanSupportAnotherReading() {
        let strong = MangaReading(text: "ゴー...", confidence: [0.85, 0.9])
        let other = MangaReading(text: "ゴー", confidence: [0.91, 0.9])
        XCTAssertEqual(MangaEffects.confirmed([strong, other]), "ゴー")
        XCTAssertNil(MangaEffects.confirmed([strong, .init(text: "ゴー", confidence: [0.8, 0.2])]))
        XCTAssertNil(MangaEffects.confirmed([strong, .init(text: "コー", confidence: [0.8, 0.9])]))
        var normal = Dialogue(text: "ゴー", box: .zero)
        let weak = MangaReading(text: "ゴ!!", confidence: [0.2, 0.7, 0.4])
        XCTAssertTrue(MangaEffects.uncertain(weak))
        XCTAssertNil(MangaEffects.repeated(weak, among: [normal]))
        normal.isSoundEffect = true
        XCTAssertEqual(MangaEffects.repeated(weak, among: [normal]), "ゴー")
        XCTAssertFalse(MangaEffects.uncertain(.init(text: "あ!!", confidence: [0.97])))
    }

    func testEffectsDoNotShiftNamesOrQuestions() async throws {
        let name = Dialogue(text: "ドン", box: .zero)
        var sound = Dialogue(text: "ドン", box: CGRect(x: 0.5, y: 0.2, width: 0.1, height: 0.2))
        sound.isSoundEffect = true
        let question = Dialogue(text: "帰るか？", box: .zero)
        let result = try await PageTranslation.translate([name, sound, question], names: ReadingNames()) {
            XCTAssertEqual($0, ["ドン", "帰るか？"])
            return ["唐", "要回家嗎？"]
        }
        XCTAssertEqual(result.map(\.text), ["唐", "砰", "要回家嗎？"])
        XCTAssertEqual(result[1].box, sound.box)
        XCTAssertEqual(SpokenJapanese.Plan("帰るか", afterEffect: true).input, "さあ、帰ろう")
        XCTAssertEqual(SpokenJapanese.Plan("帰るか", afterEffect: true).render("來吧，我們回家吧"), "回家吧")
        XCTAssertEqual(SpokenJapanese.Plan("帰るか").input, "帰るか")
        XCTAssertEqual(SpokenJapanese.Plan("誰が帰るか", afterEffect: true).input, "誰が帰るか")
    }

    func testConditionDoesNotConsumePreviousThought() throws {
        XCTAssertEqual(SpokenJapanese.Plan("安心した…勝てただろうかそれが本当なら…").input,
            "安心した…それが本当なら、勝てただろうか…？")
        XCTAssertEqual(SpokenJapanese.Plan("試験だって……？").input, "試験と言ったのか…？")
        XCTAssertEqual(try PageTranslation.traditional("徬彿"), "彷彿")
        XCTAssertEqual(SpokenJapanese.Plan("探す探して取り戻すこの手で時計を").input,
            "探す。探して、この手で時計を取り戻す")
    }
}
