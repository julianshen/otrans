import AppKit
import XCTest

@testable import OTransCore

final class ReaderTests: XCTestCase {
    private func line(_ s: String, _ x: Int, _ y: Int, _ height: Int, vertical: Bool = true) -> TextLine {
        TextLine(text: s, box: CGRect(x: x, y: y, width: 18, height: height), vertical: vertical)
    }
    private func context() throws -> CGContext {
        let ctx = try XCTUnwrap(
            CGContext(
                data: nil, width: 600, height: 600, bitsPerComponent: 8, bytesPerRow: 600,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 600))
        return ctx
    }

    func testEdgeControls() throws {
        let area = ReadingArea(image: try XCTUnwrap(context().makeImage()), scale: 1)
        XCTAssertFalse(
            area.includes(
                TextLine(text: "圖形", box: CGRect(x: 60, y: 24, width: 55, height: 110), vertical: true)))
        XCTAssertTrue(
            area.includes(
                TextLine(text: "圖形", box: CGRect(x: 60, y: 140, width: 55, height: 110), vertical: true)))
        XCTAssertFalse(area.includes(line("選單", 200, 15, 18, vertical: false)))
        XCTAssertFalse(area.includes(line("進度", 200, 570, 16, vertical: false)))
        XCTAssertTrue(area.includes(line("文章", 200, 220, 20, vertical: false)))
        XCTAssertTrue(area.includes(line("ありがとう", 120, 20, 72)))
    }

    func testDividerAndFragmentReadingOrder() throws {
        let ctx = try context()
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 196, y: 0, width: 2, height: 600))
        let area = ReadingArea(image: try XCTUnwrap(ctx.makeImage()), scale: 1)
        let lines = [
            line("別", 170, 120, 70), line("丙", 204, 114, 70), line("乙", 232, 165, 35), line("甲", 232, 112, 35),
        ]
        let groups = Layout.group(lines, size: area.size, divided: area.hasDivider)
        XCTAssertEqual(groups.map(\.text), ["甲乙丙", "別"])
        XCTAssertTrue(groups[0].translated("測試").vertical)
    }

    func testRecoverLongerColumnWithoutDuplicatingFragments() {
        let lines = [line("今日は", 100, 240, 54), line("今日は晴れ", 101, 239, 94), line("隣です", 123, 250, 54)]
        let result = JapaneseOCR.reconcile(lines)
        XCTAssertEqual(Set(result.map(\.text)), ["今日は晴れ", "隣です"])
        XCTAssertEqual(result.count, 2)
    }

    func testSkewedRowsDoNotSuppressEachOther() {
        let rows = [
            TextLine(text: "明日も会おう", box: CGRect(x: 100, y: 200, width: 150, height: 60), vertical: false),
            TextLine(text: "またここで", box: CGRect(x: 106, y: 226, width: 145, height: 60), vertical: false),
        ]
        let merged = JapaneseOCR.reconcile(rows, horizontalLines: rows)
        XCTAssertEqual(merged.map(\.text), rows.map(\.text))
    }

    func testVerticalTypesetting() throws {
        let rect = CGRect(x: 70, y: 110, width: 40, height: 60)
        let layout = VerticalLayout(text: "甲乙丙丁戊己", bounds: rect)
        XCTAssertEqual(layout.glyphs.map(\.text).joined(), "甲乙丙丁戊己")
        XCTAssertEqual(layout.glyphs.map(\.center.x), [100, 100, 100, 80, 80, 80])
        XCTAssertEqual(layout.glyphs.map(\.center.y), [120, 140, 160, 120, 140, 160])
        XCTAssertEqual(VerticalLayout(text: "「好」", bounds: rect).glyphs.map(\.text), ["﹁", "好", "﹂"])
        XCTAssertFalse(Dialogue(text: "横書き", box: rect).translated("橫排").vertical)
    }

    func testTraditionalConversion() throws {
        XCTAssertEqual(try PageTranslation.traditional("这里没有问题，欢迎回来！"), "這裡沒有問題，歡迎回來！")
    }

    func testRetryOnlyKana() async throws {
        var calls = [String]()
        let result = try await Ollama.translatePage(["おやすみ", "おはよう"]) { input in
            calls.append(input)
            return calls.count == 1 ? "[1] 晚安\n[2] おはよう" : "早安"
        }
        XCTAssertEqual(result, ["晚安", "早安"])
        XCTAssertEqual(calls.count, 2)
        XCTAssertEqual(calls.last, "おはよう")
    }
}

extension ReaderTests {
    /// Explicit opt-in: only capture a Dia window whose current title identifies Kindle.
    @MainActor func testDiaKindlePage() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["OTRANS_DIA_KINDLE"] == "1")
        let app = try XCTUnwrap(
            NSRunningApplication.runningApplications(withBundleIdentifier: "company.thebrowser.dia").first)
        let target = try XCTUnwrap(WindowTarget.first(for: app.processIdentifier))
        let windows = CGWindowListCopyWindowInfo(.optionIncludingWindow, target.id) as? [[String: Any]]
        let title = windows?.first?[kCGWindowName as String] as? String
        guard title?.localizedCaseInsensitiveContains("kindle") == true else {
            return XCTFail("Select the Kindle tab in Dia first")
        }
        let page = try Page(await target.capture())
        try page.checkVisibility()
        let groups = try await OCREngine.defaultEngine.recognize(
            page.image, scale: CGFloat(page.image.width) / target.frame.width)
        let vertical = groups.filter(\.vertical)
        print("Dia Kindle groups", groups.count, "vertical", vertical.count)
        guard !vertical.isEmpty else { return XCTFail("No vertical dialogue on this page") }
        let local = try LocalModel(address: "http://localhost:11434", model: ModelPreset.defaultModel.rawValue)
        let result = try await Ollama(settings: local).translate(groups)
        XCTAssertEqual(result.count, groups.count)
        for (source, translated) in zip(groups, result) {
            XCTAssertEqual(source.vertical, translated.vertical)
            XCTAssertEqual(source.box, translated.box)
            XCTAssertTrue(try PageTranslation.traditional(translated.text) == translated.text)
            XCTAssertFalse(translated.text.isEmpty)
            if translated.vertical {
                let box = translated.box.applying(.init(scaleX: target.frame.width, y: target.frame.height))
                let layout = VerticalLayout(text: translated.text, bounds: box)
                XCTAssertTrue(layout.glyphs.allSatisfy { box.contains($0.center) })
                for (a, b) in zip(layout.glyphs, layout.glyphs.dropFirst()) {
                    XCTAssertTrue(
                        a.center.x > b.center.x || (a.center.x == b.center.x && a.center.y < b.center.y))
                }
            }
        }
        print(
            ModelPreset.defaultModel.title, "translated", result.count, "with kana",
            result.filter { $0.text.range(of: "[ぁ-ヺ]", options: .regularExpression) != nil }.count)
    }
}
