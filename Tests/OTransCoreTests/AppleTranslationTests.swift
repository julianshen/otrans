import Translation
import XCTest

@testable import OTransCore

final class AppleTranslationTests: XCTestCase {
    func testBatchUsesIdentifiersEvenForRepeatedDialogue() throws {
        guard #available(macOS 15, *) else { throw XCTSkip("macOS 15") }
        func response(_ id: String?, _ text: String) -> TranslationSession.Response {
            .init(
                sourceLanguage: AppleTranslation.source, targetLanguage: AppleTranslation.target,
                sourceText: "うん", targetText: text, clientIdentifier: id)
        }
        let a = response("0", "好")
        let b = response("1", " 嗯 ")
        XCTAssertEqual(AppleTranslation.ordered([b, a], count: 2), ["好", "嗯"])
        for bad in [response(nil, "好"), response("1", " "), response("-1", "好"), a, response("2", "好")] {
            XCTAssertNil(AppleTranslation.ordered([a, bad], count: 2))
        }
        XCTAssertNil(AppleTranslation.ordered([a], count: 2))
    }

    func testSharedCorrectionsAndLayout() async throws {
        let groups = [
            Dialogue(text: "落ちつけよ！", box: CGRect(x: 0.1, y: 0.3, width: 0.04, height: 0.2), vertical: true),
            Dialogue(text: "明日また会おう", box: CGRect(x: 0.2, y: 0.1, width: 0.3, height: 0.06)),
        ]
        let output = try await PageTranslation.translate(groups, names: ReadingNames()) { lines in
            XCTAssertEqual(lines.count, 2)
            return ["不要急", "明天见"]
        }
        XCTAssertEqual(output.map(\.text), ["冷靜點！", "明天見"])
        XCTAssertEqual(output.map(\.box), groups.map(\.box))
        XCTAssertEqual(output.map(\.vertical), [true, false])
        do {
            _ = try await PageTranslation.translate(groups, names: ReadingNames()) { _ in ["錯位"] }
            XCTFail("Accepted an incomplete page")
        } catch OTransCore.TranslationError.badResponse {}
    }

    func testCancelledPageIsDiscarded() async throws {
        let task = Task {
            try await PageTranslation.translate([Dialogue(text: "朝です", box: .zero)], names: ReadingNames()) {
                _ in
                withUnsafeCurrentTask { $0?.cancel() }
                return ["早上了"]
            }
        }
        do {
            _ = try await task.value
            XCTFail("Returned a cancelled page")
        } catch is CancellationError {}
    }
}
