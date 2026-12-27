import CoreGraphics
import XCTest

@testable import OTransCore

final class CaptionAndSpeakerTests: XCTestCase {
    private func read(_ s: String, _ score: Float) -> MangaReading {
        .init(text: s, confidence: Array(repeating: score, count: s.count))
    }

    func testInvertedRowsAndFalsePositives() throws {
        XCTAssertEqual(SubtitleInk.bands(width: 240, height: 60, length: 16), 2)
        XCTAssertEqual(SubtitleInk.bands(width: 300, height: 95, length: 28), 3)
        XCTAssertEqual(SubtitleInk.bands(width: 380, height: 60, length: 7), 1)
        XCTAssertTrue(SubtitleInk.sameBaseKana("た", "だ"))
        XCTAssertFalse(SubtitleInk.sameBaseKana("た", "さ"))
        let ctx = try XCTUnwrap(
            CGContext(
                data: nil, width: 240, height: 100, bitsPerComponent: 8, bytesPerRow: 240,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 240, height: 100))
        let box = MangaRect(x: 20, y: 22, w: 200, h: 56)
        XCTAssertNil(
            try SubtitleInk.isolate(MangaImage(XCTUnwrap(ctx.makeImage())), box: box, threshold: 180))
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 24, y: 24, width: 192, height: 52))
        ctx.setFillColor(gray: 1, alpha: 1)
        for i in 0..<8 { ctx.fill(CGRect(x: 31 + i * 23, y: 30, width: 8, height: 40)) }
        let mask = try XCTUnwrap(
            SubtitleInk.isolate(MangaImage(XCTUnwrap(ctx.makeImage())), box: box, threshold: 180))
        XCTAssertEqual(mask.count, 8)
        XCTAssertEqual(mask.image.gray.first, 255)
        XCTAssertTrue(mask.image.gray.contains(0))
        XCTAssertNil(SubtitleInk.select([read("千円", 0.80), read("今年", 0.78)]))
        XCTAssertNotNil(SubtitleInk.select([read("東京駅", 0.93), read("東京駅", 0.86)]))
    }

    func testShortTiltAndTaperedType() {
        let original = read("くウッ", 0.32)
        XCTAssertEqual(
            SmallLettering.consensus([read("ムウッ", 0.9), read("ムウッ", 0.93)], original: original), "ムウッ")
        XCTAssertNil(SmallLettering.consensus([read("ムウッ", 0.9), read("ムッ", 0.9)], original: original))
        XCTAssertNil(
            SmallLettering.consensus([read("ムウッ", 0.9), read("ムウッ", 0.92)], original: read("クウッ", 0.89)))
        XCTAssertEqual(SmallLettering.trusted(read("ガチャ", 0.78), read("ガチャ", 0.86)), "ガチャ")
        XCTAssertNil(SmallLettering.trusted(read("カナダ", 0.99), read("カナダ", 0.96)))
        XCTAssertNil(SmallLettering.trusted(read("ガチャ", 0.38), read("ガチャ", 0.97)))
    }

    func testGroupTopicAndPossession() {
        let s = ColloquialReference.prepare("そんな話がぐっとくるのかしら学生たちは？")
        XCTAssertTrue(s.hasPrefix("学生たちは、そんな話が好き"))
        XCTAssertTrue(ColloquialReference.prepare("花子ちゃんのことをお預かりします").contains("世話"))
        for text in ["子どもが話す", "友人の荷物をお預かりします", "父は元気だ", "「どうしたその手？」", "紙を張っている", "私が指名する"] {
            XCTAssertEqual(ColloquialReference.prepare(text), text)
        }
        XCTAssertEqual(ColloquialReference.render("他總是生氣，這種人真多", source: "いつも怒る…こんな人が多い"), "他總是生氣，這種人真多")
        XCTAssertEqual(ColloquialReference.render("他總是抱怨，那種人很難相處", source: "文句ばかり…ああいう人は苦手"), "總是抱怨，那種人很難相處")
        XCTAssertEqual(ColloquialReference.render("她總是在笑", source: "彼女はそういう人だ"), "她總是在笑")
    }
}
