import AppKit
import XCTest

@testable import OTransCore

final class CoreTests: XCTestCase {
    func testAddressAndModel() throws {
        let local = try LocalModel(address: "http://localhost:11434/", model: "translategemma:12b")
        XCTAssertEqual(local.baseURL.host, "127.0.0.1")
        for address in [
            "http://localhost.example.org", "http://localhost@bad.test", "http://192.168.1.1",
            "https://ollama.com", "http://127.0.0.1:11434/?x=y", "http://localhost:99999",
        ] {
            XCTAssertThrowsError(try LocalModel(address: address, model: "test"))
        }
        for model in ["test:cloud", "example:12B-CLOUD", "a; echo bad", ""] {
            XCTAssertThrowsError(try LocalModel(address: "http://localhost", model: model))
        }
    }

    func testGroupingAndReadingOrder() {
        func line(_ text: String, _ x: Int, _ y: Int, _ v: Bool) -> TextLine {
            TextLine(text: text, box: CGRect(x: x, y: y, width: v ? 20 : 80, height: v ? 80 : 20), vertical: v)
        }
        let result = Layout.group(
            [
                line("左", 210, 10, true), line("下", 20, 252, false),
                line("右", 240, 10, true), line("上", 20, 220, false),
                line("別", 110, 10, true),
            ], size: CGSize(width: 400, height: 400))
        XCTAssertEqual(result.map(\.text), ["右左", "別", "上下"])
        XCTAssertEqual(result[0].box.width, 0.125, accuracy: 0.001)
        XCTAssertEqual(result[0].box.minY, 0.025, accuracy: 0.001)
    }

    func testScreenCoordinates() {
        XCTAssertEqual(
            Overlay.appKitFrame(CGRect(x: -800, y: -200, width: 700, height: 500), primaryHeight: 900),
            CGRect(x: -800, y: 600, width: 700, height: 500))
    }

    func testBlackImageAndHash() throws {
        let ctx = try XCTUnwrap(
            CGContext(
                data: nil, width: 500, height: 400, bitsPerComponent: 8,
                bytesPerRow: 2000, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        func page() throws -> Page { try Page(XCTUnwrap(ctx.makeImage())) }
        XCTAssertThrowsError(try page().checkVisibility())
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 500, height: 400))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 360, width: 500, height: 40))
        let black = try page()
        XCTAssertThrowsError(try black.checkVisibility())
        XCTAssertEqual(black.hash, try page().hash)
        ctx.fill(CGRect(x: 150, y: 110, width: 70, height: 60))
        try page().checkVisibility()
        XCTAssertNotEqual(black.hash, try page().hash)
    }

    func testCacheEviction() {
        var cache = PageCache(capacity: 2)
        cache.save([], for: "1")
        cache.save([], for: "2")
        XCTAssertNotNil(cache.lookup("1"))
        cache.save([], for: "3")
        XCTAssertNil(cache.lookup("2"))
        XCTAssertNotNil(cache.lookup("1"))
    }

    func testBatchAndFallback() async throws {
        let inputs = ["おはよう", "また明日"]
        let good = try await Ollama.translatePage(inputs) { text in
            XCTAssertEqual(text, "[1] おはよう\n[2] また明日")
            XCTAssertTrue(Ollama.prompt(text).hasSuffix("Traditional Chinese:\n\n" + text))
            return "[1] 早安\n[2] 明天見"
        }
        XCTAssertEqual(good, ["早安", "明天見"])
        var calls = [String]()
        let fallback = try await Ollama.translatePage(inputs) { text in
            calls.append(text)
            return calls.count == 1 ? "[1] 早安" : "譯" + text
        }
        XCTAssertEqual(calls.count, 3)
        XCTAssertEqual(fallback, inputs.map { "譯" + $0 })
        XCTAssertNil(Ollama.parse("[2] 甲\n[1] 乙", count: 2))
        XCTAssertNil(Ollama.parse("[1] 甲\n[2] ", count: 2))
        XCTAssertNil(Ollama.parse("[1] 甲[2] 乙\n[2] 乙", count: 2))
    }
}
