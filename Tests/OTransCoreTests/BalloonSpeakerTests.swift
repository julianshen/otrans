import XCTest
@testable import OTransCore

final class BalloonSpeakerTests: XCTestCase {
    private func sample(_ paint: (CGContext) -> Void) throws -> MangaImage {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 500, height: 480, bitsPerComponent: 8,
            bytesPerRow: 500, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 500, height: 480))
        ctx.setStrokeColor(gray: 0, alpha: 1)
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.setLineWidth(3)
        paint(ctx)
        return try MangaImage(XCTUnwrap(ctx.makeImage()))
    }

    func testNarrowNeckNeedsTwoIndependentTextRuns() throws {
        func image(waist: Bool, lower: Bool) throws -> MangaImage {
            try sample { ctx in
                for x in [230, 250, 270] {
                    for y in stride(from: 94, to: 390, by: 15) where y < 205 || (lower && y > 266) {
                        ctx.fill(CGRect(x: x - 5, y: y, width: 10, height: 10))
                    }
                }
                if waist {
                    for sign in [-1, 1] {
                        ctx.beginPath()
                        for y in 60...420 {
                            let radius = min(62, 26 + abs(y - 240))
                            let p = CGPoint(x: 250 + sign * radius, y: y)
                            if y == 60 { ctx.move(to: p) } else { ctx.addLine(to: p) }
                        }
                        ctx.strokePath()
                    }
                } else {
                    ctx.stroke(CGRect(x: 185, y: 60, width: 130, height: 360))
                }
            }
        }
        let r = MangaRect(x: 214, y: 80, w: 72, h: 320)
        let split = try XCTUnwrap(BalloonBoundary.split(r, in: image(waist: true, lower: true)))
        XCTAssertEqual(split.count, 2)
        XCTAssertLessThan(split[0].bottom, split[1].y)
        XCTAssertEqual(split[1].bottom, r.bottom)
        XCTAssertNil(BalloonBoundary.split(r, in: try image(waist: false, lower: true)))
        XCTAssertNil(BalloonBoundary.split(r, in: try image(waist: true, lower: false)))
    }

    private func bubble(_ text: String, _ x: CGFloat = 0.82) -> Dialogue {
        Dialogue(text: text, box: CGRect(x: x, y: 0.23, width: 0.05, height: 0.16), vertical: true)
    }

    func testClosedBalloonVersusPageAndTailDirection() throws {
        let x = bubble("どうする", 0.46), y = bubble("明日行こう", 0.5)
        let page = try sample { ctx in
            ctx.strokeEllipse(in: CGRect(x: 190, y: 250, width: 120, height: 175))
        }
        let a = try XCTUnwrap(BalloonOutline.find(in: page, box: x.box))
        let b = try XCTUnwrap(BalloonOutline.find(in: page, box: y.box))
        XCTAssertEqual(a.seed, b.seed)
        XCTAssertEqual(a.tail, 0)
        XCTAssertEqual(SpeakerCue.assess(x, y, previous: a, current: b), .sharedBalloon)
        XCTAssertNil(BalloonOutline.find(in: page, box: bubble("遠い").box))
        let left = BalloonOutline(bounds: a.bounds, seed: 1, tail: -1)
        let right = BalloonOutline(bounds: a.bounds.offsetBy(dx: 130, dy: 0), seed: 2, tail: 1)
        XCTAssertEqual(SpeakerCue.assess(x, y, previous: left, current: right), .opposingTails)
    }

    func testVoiceChangeAndAbstention() {
        func cue(_ a: String, _ b: String) -> SpeakerCue {
            SpeakerCue.assess(bubble(a), bubble(b, 0.72), previous: nil, current: nil)
        }
        XCTAssertEqual(cue("ぼくの本", "僕も行こう"), .sameVoice)
        XCTAssertEqual(cue("俺は行く", "私は残る"), .differentVoice)
        XCTAssertEqual(cue("行く？", "はい！"), .reply)
        XCTAssertEqual(cue("これは何？", "それは何？"), .unknown)
        XCTAssertEqual(cue("「僕は行く」", "俺が残る"), .unknown)
        var reply = bubble("教えてくれ", 0.72)
        reply.speakerCue = .reply
        XCTAssertFalse(SentenceContext.continues(bubble("名前を"), reply))
        XCTAssertEqual(reply.translated("告訴我").speakerCue, .reply)
    }

    func testQuestionSourceAndReplyStayInTheirOwnBoxes() async throws {
        var g = [bubble("私について何を聞いた？"), bubble("先生から…", 0.74),
                 bubble("えっ？", 0.66), bubble("卒業生とだけ…", 0.59)]
        var noAnswer = g
        SpeechExchange.annotate(&noAnswer)
        XCTAssertEqual(noAnswer[2].speakerCue, .unknown)
        g[2] = bubble("…！？", 0.66)
        SpeechExchange.annotate(&g)
        XCTAssertEqual(g.map(\.speakerCue), [.unknown, .continuation, .reply, .unknown])
        var calls = 0
        let out = try await PageTranslation.translateContextual(g, names: ReadingNames()) { lines, links, breaks in
            XCTAssertEqual(breaks, [2])
            XCTAssertFalse(links.contains(2))
            calls += 1
            if calls == 1 { return ["問題","從老師那裡…","…！？","回答"] }
            XCTAssertTrue(lines[0].hasPrefix("あなたは私について"))
            XCTAssertTrue(lines[3].contains("聞きました"))
            return ["你聽說我什麼了？", "錯誤覆蓋", "不應改", "只聽說是畢業生…"]
        }
        XCTAssertEqual(out.map(\.text), ["你聽說我什麼了？", "從老師那裡…", "…！？", "只聽說是畢業生…"])
        XCTAssertEqual(g.map(\.box), out.map(\.box))
        g[1] = bubble("昨日から晴れた", 0.7)
        var input = g.map(\.text)
        SpeechExchange.prepare(g, inputs: &input)
        XCTAssertEqual(input, g.map(\.text))
    }

    func testNeighborRetryCannotCrossSpeaker() async throws {
        var calls = [String]()
        let result = try await Ollama.translatePage(["待って", "歩いて行こう", "駅まで"], breaks: [1]) { query in
            calls.append(query)
            if calls.count == 1 { return "[1] 等等\n[2] 歩いて行こう\n[3] 去車站" }
            return "[1] 走路吧\n[2] 到車站"
        }
        XCTAssertEqual(calls.last, "[1] 歩いて行こう\n[2] 駅まで")
        XCTAssertEqual(result, ["等等","走路吧","去車站"])
    }
}
