import AppKit
import Vision
import XCTest

@testable import OTransCore

final class LiveTests: XCTestCase {
    func testKindleCapture() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["OTRANS_KINDLE"] == "1")
        let app = try XCTUnwrap(
            NSRunningApplication.runningApplications(withBundleIdentifier: "com.amazon.Lassen").first)
        let target = try XCTUnwrap(WindowTarget.first(for: app.processIdentifier))
        let page = try Page(await target.capture())
        print("Kindle \(page.image.width)x\(page.image.height) central dark fraction \(page.darkFraction)")
        try page.checkVisibility()
        let request = VNRecognizeTextRequest()
        request.recognitionLanguages = ["ja-JP"]
        try VNImageRequestHandler(cgImage: page.image).perform([request])
        let center = (request.results ?? []).filter {
            CGRect(x: 0.2, y: 0.15, width: 0.6, height: 0.7).contains(
                CGPoint(x: $0.boundingBox.midX, y: $0.boundingBox.midY))
        }
        print(
            "Interior lines", center.count, "vertical",
            center.filter { $0.boundingBox.height > 2 * $0.boundingBox.width }.count)
        let strings = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        let kana = strings.filter { $0.range(of: "[ぁ-ヺ]", options: .regularExpression) != nil }
        let library = strings.contains { ["Library", "ライブラリ", "書庫", "圖書館", "書架"].contains($0) }
        print("Vision lines \(strings.count), lines with kana \(kana.count), library label \(library)")
    }

    func testLocalTranslation() async throws {
        let model = ProcessInfo.processInfo.environment["OTRANS_MODEL"] ?? ""
        try XCTSkipIf(model.isEmpty)
        let settings = try LocalModel(address: "http://localhost:11434", model: model)
        let result = try await Ollama(settings: settings).translate([
            Dialogue(text: "今日は本当にありがとう", box: .zero),
            Dialogue(text: "明日も会おうね", box: .zero),
        ])
        print("Test translations", result.map(\.text))
        XCTAssertEqual(result.count, 2)
        XCTAssertTrue(result[0].text.contains("謝"))
        XCTAssertTrue(result[1].text.contains("明"))
    }
}

extension LiveTests {
    // A stale accessibility label once attributed a neighboring page's
    // boxes to this page. Fail closed if the reader hides or changes labels.
    @MainActor func testNumberedKindlePage() async throws {
        guard let value = ProcessInfo.processInfo.environment["OTRANS_KINDLE_PAGE"],
            let expected = Int(value), expected > 0 else { throw XCTSkip("Set OTRANS_KINDLE_PAGE") }
        let app = try XCTUnwrap(
            NSRunningApplication.runningApplications(withBundleIdentifier: "com.amazon.Lassen").first)
        let target = try XCTUnwrap(WindowTarget.first(for: app.processIdentifier))
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        func attribute(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
            var result: CFTypeRef?
            AXUIElementCopyAttributeValue(el, name as CFString, &result)
            return result
        }
        func labels(_ el: AXUIElement, depth: Int) -> [Int] {
            guard depth > 0 else { return [] }
            let role = attribute(el, kAXRoleAttribute) as? String
            if role == kAXButtonRole || role == kAXSliderRole || role == kAXStaticTextRole {
                for key in [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute] {
                    guard let text = attribute(el, key) as? String,
                        let range = text.range(of: #"第 *[0-9]+ *頁"#, options: .regularExpression),
                        let page = Int(text[range].filter(\.isNumber)) else { continue }
                    return [page]
                }
            }
            let children = attribute(el, kAXChildrenAttribute) as? [AXUIElement] ?? []
            return children.flatMap { labels($0, depth: depth - 1) }
        }
        func checkNumber() throws {
            let window = try XCTUnwrap(attribute(ax, kAXFocusedWindowAttribute))
            let numbers = labels(window as! AXUIElement, depth: 18)
            guard numbers.count >= 2, Set(numbers) == [expected] else { throw CaptureError.changed }
        }
        var sample: PageSample?
        var previous: [Dialogue]?
        for _ in 0..<2 {
            try checkNumber()
            try await Task.sleep(for: .milliseconds(550))
            let page = try Page(await target.capture())
            try page.checkVisibility()
            try checkNumber()
            let current = try PageSample(page.image)
            if let sample { XCTAssertFalse(sample.differs(from: current)) }
            sample = current
            let groups = try await OCREngine.manga.recognize(
                page.image, scale: CGFloat(page.image.width) / target.frame.width)
            try checkNumber()
            if let previous {
                XCTAssertTrue(previous.map(\.text) == groups.map(\.text), "OCR text changed")
                XCTAssertTrue(previous.map(\.box) == groups.map(\.box), "OCR boxes changed")
            }
            previous = groups
            print("Kindle page", expected, "groups", groups.count, "effects", groups.filter(\.isSoundEffect).count)
        }
    }
}
