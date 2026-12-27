import CoreGraphics
import XCTest

@testable import OTransCore

final class DenseColumnsTests: XCTestCase {
    func testColumnRetryNeedsCorroboration() {
        func recognition(_ s: String, _ p: Float = 0.94) -> MangaReading { MangaReading(text: s, confidence: [p]) }
        let a = recognition("交通の>安全を守る")
        XCTAssertTrue(DenseColumns.suspicious(a.text))
        XCTAssertTrue(DenseColumns.preferAlternate(recognition("交通の安全を守る"), over: a, cells: 8))
        XCTAssertFalse(DenseColumns.preferAlternate(recognition("交通の安全を守る", 0.6), over: a, cells: 8))
        XCTAssertFalse(DenseColumns.preferAlternate(recognition("他人の安全を守る"), over: a, cells: 8))
        XCTAssertFalse(DenseColumns.preferAlternate(recognition("交通の安全を守る"), over: a, cells: 9))
    }
    let box = MangaRect(x: 8, y: 5, w: 240, h: 210)

    // Simulate twelve columns of fourteen glyphs and thin annotation strokes.
    private func sample(columns: Int = 12, gridOnly: Bool = false) throws -> MangaImage {
        let w = 256
        let h = 224
        let ctx = try XCTUnwrap(
            CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(gray: 0, alpha: 1)
        for i in 0..<columns {
            let x = box.x + 20 * i + 4
            if gridOnly { ctx.fill(CGRect(x: x, y: 0, width: 2, height: h)) }
            for j in 0..<14 {
                let y = h - 5 - 15 * j - 12
                if gridOnly {
                    ctx.fill(CGRect(x: 0, y: y, width: w, height: 2))
                } else {
                    ctx.fill(CGRect(x: x, y: y, width: 11, height: 9))
                    if j % 3 == 0 { ctx.fill(CGRect(x: x + 13, y: y, width: 2, height: 5)) }
                }
            }
        }
        return try MangaImage(XCTUnwrap(ctx.makeImage()))
    }

    func testSparseDetectionsRequireContinuousInkAndNoOverlap() throws {
        let page = try sample()
        let blocks = [8, 68, 128, 208].map {
            MangaDetector.Block(box: MangaRect(x: $0, y: 5, w: 22, h: 210), vertical: true)
        }
        let proposal = try XCTUnwrap(FragmentedColumns.find(blocks, page: page))
        XCTAssertEqual(proposal.grid.centers.count, 12)
        XCTAssertNil(FragmentedColumns.find(blocks, page: try sample(columns: 4)))
        XCTAssertNil(FragmentedColumns.find(blocks + [.init(box: box, vertical: false)], page: page))
    }

    func testGridAndReflow() throws {
        let page = try sample()
        let g = try XCTUnwrap(DenseColumns.grid(in: box, page: page))
        XCTAssertEqual(g.centers.count, 12)
        XCTAssertEqual(g.pitch, 20, accuracy: 0.15)
        XCTAssertEqual(g.row, 15, accuracy: 0.2)
        XCTAssertGreaterThan(g.centers.first!, g.centers.last!)
        let (strip, count) = try XCTUnwrap(DenseColumns.folded(page, box: box, grid: g, index: 1))
        XCTAssertEqual(count, 14)
        XCTAssertLessThan(strip.height, box.h)
        XCTAssertGreaterThan(strip.width, 20)
    }

    func testNoDenseReadForSparseColumnsOrGrid() throws {
        for page in [try sample(columns: 0), try sample(columns: 3), try sample(gridOnly: true)] {
            XCTAssertNil(DenseColumns.grid(in: box, page: page))
        }
        let page = try sample()
        XCTAssertNil(DenseColumns.grid(in: MangaRect(x: 35, y: 10, w: 260, h: 200), page: page))
        XCTAssertNil(DenseColumns.grid(in: MangaRect(x: 8, y: 0, w: 90, h: 120), page: page))
    }

    func testSentenceGroupsCoverOriginalAndKeepOptions() throws {
        let page = try sample()
        let g = try XCTUnwrap(DenseColumns.grid(in: box, page: page))
        let option = GlyphOption(index: 1, glyph: "森", probability: 0.4, original: 0.6, logGap: 0.2)
        var counter = 0
        let parts = try XCTUnwrap(
            DenseColumns.recover(box, page: page, grid: g) { _ in
                counter += 1
                let str = String(repeating: "木", count: 13) + (counter % 6 == 0 ? "。" : "林")
                return MangaReading(text: str, confidence: [0.93], options: [option])
            })
        XCTAssertEqual(parts.count, 2)
        XCTAssertEqual(parts.map { $0.box[2] }.reduce(0, +), box.w)
        XCTAssertEqual(parts.first!.box[0] + parts.first!.box[2], box.right)
        XCTAssertEqual(parts.last!.box[0], box.x)
        XCTAssertEqual(parts[0].box[0], parts[1].box[0] + parts[1].box[2])
        XCTAssertEqual(parts[0].options.map(\.index), [1, 15, 29, 43, 57, 71])
        XCTAssertTrue(parts.allSatisfy { $0.vertical && $0.text.last == "。" })
    }

    func testRejectUnreliableReadAsAWhole() throws {
        let page = try sample()
        let g = try XCTUnwrap(DenseColumns.grid(in: box, page: page))
        var calls = 0
        let parts = try DenseColumns.recover(box, page: page, grid: g) { _ in
            calls += 1
            return MangaReading(text: "何", confidence: [0.1])
        }
        XCTAssertNil(parts)
        XCTAssertEqual(calls, 4)
    }

    func testBoundedGroupsDoNotDropTrailingColumn() {
        let lines = (1...17).map { String(repeating: String($0 % 10), count: 20) }
        let groups = DenseColumns.chunks(lines)
        XCTAssertEqual(groups.flatMap { Array($0) }, Array(lines.indices))
        XCTAssertTrue(groups.allSatisfy { (2...7).contains($0.count) })
    }
}
