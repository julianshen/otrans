import XCTest
@testable import OTransCore

final class SentenceContextTests: XCTestCase {
    private func bubble(_ text: String, _ x: CGFloat = 0.82, vertical: Bool = true) -> Dialogue {
        Dialogue(text: text, box: CGRect(x: x, y: 0.23, width: 0.05, height: 0.16), vertical: vertical)
    }

    func testContextRequiresGeometryAndSyntax() {
        let first = bubble("あの約束を")
        let next = bubble("忘れないで", 0.69)
        XCTAssertTrue(SentenceContext.continues(first, next))
        var sound = next
        sound.isSoundEffect = true
        for other in [sound, bubble("僕は行く", 0.68), bubble("「できる」", 0.68),
                      bubble("続ける", 0.04), bubble("続ける", 0.67, vertical: false), first] {
            XCTAssertFalse(SentenceContext.continues(first, other))
        }
        XCTAssertFalse(SentenceContext.continues(bubble("決めた！"), next))
        XCTAssertFalse(SentenceContext.continues(bubble("戻ってください"), bubble("本気ならね", 0.7)))
        XCTAssertTrue(SentenceContext.links([first, sound, next], pending: [0,2]).isEmpty)
    }

    func testCaseEchoNeedsSharedAnchor() async throws {
        let previous = bubble("遠い街の景色を覚えている")
        let fragment = bubble("雪に包まれた街の景色を…！", 0.69)
        XCTAssertEqual(SentenceContext.completion(previous, fragment), "覚えている")
        for other in [bubble("雪に包まれた街の景色を…？", 0.69), bubble("遠い街の景色を…！", 0.1),
                      bubble("晴れた日の空を…！", 0.69), bubble("君が見た街の景色を…！", 0.69)] {
            XCTAssertNil(SentenceContext.completion(previous, other))
        }
        let result = try await PageTranslation.translate([previous, fragment], names: ReadingNames()) {
            XCTAssertEqual($0.last, "雪に包まれた街の景色を覚えている…！")
            return ["記得遠方的街景", "記得那白雪覆蓋的街景…！"]
        }
        XCTAssertEqual(result.map(\.box), [previous.box, fragment.box])
        XCTAssertEqual(fragment.text, "雪に包まれた街の景色を…！")
    }

    func testInlineIDsAndFallback() async throws {
        let lines = ["写真を", "見せて"]
        let ok = try await Ollama.translatePage(lines, links: [1]) {
            XCTAssertEqual($0, "[1] 写真を [2] 見せて")
            return "[1] 照片 [2] 給我看看"
        }
        XCTAssertEqual(ok, ["照片", "給我看看"])
        var calls = 0
        let recovered = try await Ollama.translatePage(lines, links: [1]) { _ in
            calls += 1
            return calls == 1 ? "[1] 讓我看照片" : "[1] 照片\n[2] 給我看看"
        }
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(recovered, ok)
    }

    func testLocalRetryCannotOverwriteNeighbor() async throws {
        var calls = 0
        let output = try await Ollama.translatePage(["…間に合った…", "危ない", "帰ろう"]) { prompt in
            calls += 1
            if calls == 1 { return "[1] …間に合った…\n[2] 好險\n[3] 回家吧" }
            XCTAssertEqual(prompt, "[1] 間に合った\n[2] 危ない")
            return "[1] 趕上了\n[2] 不該覆蓋"
        }
        XCTAssertEqual(output, ["趕上了", "好險", "回家吧"])
    }

    func testMalformedLargeBatchRetainsSubgroups() async throws {
        let outputs = try await Ollama.translatePage(["春", "夏", "秋", "冬"]) { input in
            switch input {
            case "[1] 春\n[2] 夏": return "[1] 春天\n[2] 夏天"
            case "[1] 秋\n[2] 冬": return "[1] 秋天\n[2] 冬天"
            default: return "[1] 四季"
            }
        }
        XCTAssertEqual(outputs, ["春天", "夏天", "秋天", "冬天"])
    }

    func testWindowEdgesDoNotRescaleDetector() throws {
        func band(_ line: Int) throws -> MangaRect {
            let c = try XCTUnwrap(CGContext(data: nil, width: 820, height: 480, bitsPerComponent: 8,
                bytesPerRow: 820, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
            c.setFillColor(gray: 1, alpha: 1)
            c.fill(CGRect(x: 0, y: 0, width: 820, height: 480))
            c.setFillColor(gray: 0, alpha: 1)
            c.fill(CGRect(x: 200, y: 140, width: 400, height: 160))
            c.fill(CGRect(x: 12, y: 120, width: line, height: 90))
            return try MangaImage(XCTUnwrap(c.makeImage())).band()
        }
        XCTAssertEqual(try band(0), try band(1))
        XCTAssertEqual(try band(0), try band(3))
        XCTAssertEqual(try band(8).x, 0)
    }
}
