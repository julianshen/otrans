import XCTest

@testable import OTransCore

final class HyContextTests: XCTestCase {
    private func line(_ text: String, _ cue: SpeakerCue = .unknown, panel: Int? = 2, person: Int? = nil) -> Dialogue {
        var g = Dialogue(text: text, box: CGRect(x: 0.6, y: 0.1, width: 0.06, height: 0.16), vertical: true)
        g.panelID = panel
        g.characterID = person
        g.speakerCue = cue
        return g
    }

    func testSpeakerAndSlotMapping() async throws {
        let lines = [
            line("空が青い"), line("これを借りてもいい？", person: 7),
            line("はい。", .reply, person: 3), line("ありがとう", .differentVoice, person: 7),
        ]
        let result = try await PageTranslation.translateContextual(
            lines, names: ReadingNames(),
            guided: { text, info in
                XCTAssertTrue(info.contains("一问一答"))
                XCTAssertTrue(info.contains("第1、3句来自同一人"))
                XCTAssertFalse(text.contains("空が青い"))
                XCTAssertTrue(text.hasPrefix("[1] "))
                let client = try Ollama(
                    settings: LocalModel(address: "http://localhost:11434", model: ModelPreset.hyMT.rawValue))
                let request = client.request(for: text, background: info)
                XCTAssertTrue((request.body["prompt"] as? String)?.contains(info) == true)
                return "[1] 可以借嗎？\n[2] 好。\n[3] 謝謝"
            }
        ) { _, _, _ in ["天空很藍", "可以借", "是。", "謝啦"] }
        XCTAssertEqual(result.map(\.box), lines.map(\.box))
        XCTAssertEqual(result.map(\.usedSpeakerContext), [false, true, false, false])
        XCTAssertEqual(result[0].text, "天空很藍")
        XCTAssertEqual(result.map(\.text), ["天空很藍", "可以借嗎？", "是。", "謝啦"])
    }

    func testSameDifferentAndUnknownAreDistinct() throws {
        let a = line("わかった")
        func info(_ b: Dialogue) -> String? {
            HyContext.plan([a, b], pending: [0, 1], links: [])?.background
        }
        XCTAssertTrue(try XCTUnwrap(info(line("行く", .sameVoice))).contains("同一人"))
        XCTAssertTrue(try XCTUnwrap(info(line("行く", .differentVoice))).contains("换了"))
        XCTAssertNil(info(line("行く")))
        XCTAssertNil(info(line("行く", .conflicting)))
        XCTAssertNil(info(line("行く", .sameVoice, panel: 7)))
        XCTAssertNil(info(line("「行く」", .sameVoice)))
        XCTAssertNil(HyContext.plan([a, a, line("行く", .reply)], pending: [0, 2], links: []))
    }

    func testMalformedGuidanceLeavesOriginalTranslation() async throws {
        for invalid in ["[1] 甲：好\n[2] 好", "[2] 甲\n[1] 乙", "[1] 一起走", "[1] 誰\n[2] だれ"] {
            var called = false
            let pair = [line("行こう？"), line("歩こう", .sameVoice)]
            let result = try await PageTranslation.translateContextual(
                pair, names: ReadingNames(),
                guided: { _, _ in
                    called = true
                    return invalid
                }
            ) {
                _, _, _ in ["走吧", "散步吧"]
            }
            XCTAssertEqual(result.map(\.text), ["走吧", "散步吧"])
            XCTAssertTrue(called)
            XCTAssertFalse(result.contains(where: \.usedSpeakerContext))
        }
    }

    func testRequireVisualAndTextualEvidence() {
        let option = GlyphOption(index: 1, glyph: "リ", probability: 0.25, original: 0.6, logGap: 1)
        func select(_ context: [String], _ options: [GlyphOption]) -> String {
            CandidateContext.select("マソナさん", options: options, nearby: context, knownNames: [])
        }
        XCTAssertEqual(select(["マリナ様"], [option]), "マリナさん")
        XCTAssertEqual(select([], [option]), "マソナさん")
        XCTAssertEqual(select(["マリナ様"], []), "マソナさん")
        XCTAssertEqual(select(["マリナ様", "マソナ様"], [option]), "マソナさん")
        let weak = GlyphOption(index: 1, glyph: "リ", probability: 0.03, original: 0.6, logGap: nil)
        XCTAssertEqual(select(["マリナ様"], [weak]), "マソナさん")
        XCTAssertEqual(select(["マリナさん"], [weak]), "マリナさん")
        XCTAssertEqual(CandidateContext.select("マソナさん", options: [option], nearby: [], knownNames: ["マリナ"]), "マリナさん")
    }

    func testPunctuationOnlyRequiresRegularDots() throws {
        let ctx = try XCTUnwrap(
            CGContext(
                data: nil, width: 32, height: 80, bitsPerComponent: 8, bytesPerRow: 32,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 32, height: 80))
        ctx.setFillColor(gray: 0, alpha: 1)
        for y in stride(from: 16, to: 65, by: 8) { ctx.fill(CGRect(x: 15, y: y, width: 2, height: 2)) }
        let r = MangaRect(x: 9, y: 6, w: 14, h: 68)
        XCTAssertTrue(try CandidateContext.onlyDots(r, page: MangaImage(XCTUnwrap(ctx.makeImage()))))
        ctx.fill(CGRect(x: 11, y: 67, width: 10, height: 3))
        XCTAssertFalse(try CandidateContext.onlyDots(r, page: MangaImage(XCTUnwrap(ctx.makeImage()))))
    }

    func testLocalHyRolePair() async throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["OTRANS_MANGA_E2E"] != "1")
        let client = try Ollama(
            settings: LocalModel(address: "http://localhost:11434", model: ModelPreset.hyMT.rawValue))
        for cue in [SpeakerCue.sameVoice, .reply] {
            let result = try await client.translate([line("この本は誰の？"), line("私のだよ", cue)])
            XCTAssertFalse(result[1].usedSpeakerContext)
            XCTAssertEqual(result.count, 2)
            print("Role fixture", cue, result.map(\.text))
        }
    }
}
