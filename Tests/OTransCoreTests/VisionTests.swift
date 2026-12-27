import AppKit
import Translation
import Vision
import XCTest

@testable import OTransCore

final class VisionTests: XCTestCase {
    private func fixture() -> NSImage {
        let image = NSImage(size: .init(width: 700, height: 480))
        image.lockFocus()
        NSColor.white.setFill()
        NSRect(origin: .zero, size: image.size).fill()
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 30),
            .foregroundColor: NSColor.black,
        ]
        for (column, line) in ["今日は本当に", "ありがとう"].enumerated() {
            for (index, char) in line.enumerated() {
                String(char).draw(at: CGPoint(x: 590 - column * 46, y: 380 - index * 34), withAttributes: attrs)
            }
        }
        "明日も会おうね".draw(at: CGPoint(x: 60, y: 60), withAttributes: attrs)
        image.unlockFocus()
        return image
    }

    func testJapanesePage() throws {
        let image = fixture()
        let page = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        XCTAssertEqual(try VerticalText.columns(in: page).map { $0.cells.count }.sorted(), [5, 6])
        let result = try JapaneseOCR.recognize(page)
        print("Vision fixture", result.map(\.text))
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result.first?.text, "今日は本当にありがとう")
        XCTAssertTrue(result.last?.text.contains("明日") == true)
    }

    // Only a generated test window is captured. Never pass actual reader content to this test.
    @MainActor func testWindowToOverlay() async throws {
        guard let model = ProcessInfo.processInfo.environment["OTRANS_E2E"] else {
            throw XCTSkip("Set OTRANS_E2E to an installed local model to enable")
        }
        let settings = try LocalModel(address: "http://localhost:11434", model: model)
        try await verifyWindow { try await Ollama(settings: settings).translate($0) }
    }

    @MainActor func testAppleWindowToOverlay() async throws {
        #if compiler(>=6.2)
            guard #available(macOS 26, *), ProcessInfo.processInfo.environment["OTRANS_APPLE_E2E"] == "1" else {
                throw XCTSkip("Requires installed Japanese and Traditional Chinese and macOS 26")
            }
            let session = try await AppleTranslation.installedSession()
            try await verifyWindow { try await AppleTranslation.translate($0, session: session) }
        #else
            throw XCTSkip("Requires Xcode 26")
        #endif
    }

    @MainActor func testMangaWindowToOverlay() async throws {
        guard ProcessInfo.processInfo.environment["OTRANS_MANGA_E2E"] == "1" else {
            throw XCTSkip("Requires local Manga OCR and Hy-MT3")
        }
        try await MangaOCR.shared.verify()
        let model = try LocalModel(address: "http://localhost:11434", model: ModelPreset.hyMT.rawValue)
        try await verifyWindow(ocr: .manga) { try await Ollama(settings: model).translate($0) }
        try await MangaOCR.shared.verify(scene: true)
        try await verifyWindow(ocr: .mangaScene) { try await Ollama(settings: model).translate($0) }
        await MangaOCR.shared.stop()
    }

    @MainActor private func verifyWindow(
        ocr: OCREngine = .vision, translate: ([Dialogue]) async throws -> [Dialogue]
    ) async throws {
        _ = NSApplication.shared
        let image = fixture()
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: image.size), styleMask: .borderless,
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSImageView(image: image)
        window.center()
        window.orderFrontRegardless()
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(500))
        let target = try XCTUnwrap(WindowTarget.first(for: ProcessInfo.processInfo.processIdentifier))
        guard target.id == CGWindowID(window.windowNumber) else { return XCTFail("Unexpected test window") }
        let page = try Page(await target.capture())
        try page.checkVisibility()
        let second = try Page(await target.capture())
        XCTAssertEqual(page.hash, second.hash)
        let groups = try await ocr.recognize(page.image)
        print("Window fixture", groups.map(\.text))
        XCTAssertEqual(groups.map(\.text), ["今日は本当にありがとう", "明日も会おうね"])
        let results = try await translate(groups)
        print("Fixture output", results.map(\.text))
        XCTAssertEqual(results.map(\.vertical), groups.map(\.vertical))
        XCTAssertTrue(results.first?.text.contains("謝") == true)
        XCTAssertEqual(results.map(\.box), groups.map(\.box))
        let overlay = Overlay()
        overlay.display(results, at: target.frame)
        defer { overlay.hide() }
        let panel = try XCTUnwrap(NSApp.windows.first { $0.contentView is BubbleView })
        XCTAssertTrue(panel.ignoresMouseEvents)
        XCTAssertEqual(panel.frame, window.frame)
        XCTAssertTrue(overlay.isVisible)
        let view = try XCTUnwrap(panel.contentView)
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        for group in results {
            let x = Int(group.box.midX * CGFloat(bitmap.pixelsWide))
            let y = Int(group.box.midY * CGFloat(bitmap.pixelsHigh))
            XCTAssertGreaterThan(try XCTUnwrap(bitmap.colorAt(x: x, y: y)).alphaComponent, 0.85)
            let region = group.box.applying(
                .init(scaleX: CGFloat(bitmap.pixelsWide), y: CGFloat(bitmap.pixelsHigh)))
            let hasGlyph = (Int(region.minY)..<Int(region.maxY)).contains { py in
                (Int(region.minX)..<Int(region.maxX)).contains { px in
                    guard let color = bitmap.colorAt(x: px, y: py)?.usingColorSpace(.deviceRGB) else {
                        return false
                    }
                    return color.alphaComponent > 0.9 && color.redComponent < 0.3
                }
            }
            XCTAssertTrue(hasGlyph, "Missing translated text")
        }
        XCTAssertEqual(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)?.alphaComponent, 0)
        overlay.hide()
        XCTAssertFalse(overlay.isVisible)
    }
}
