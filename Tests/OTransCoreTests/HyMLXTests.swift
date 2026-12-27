import Foundation
import XCTest
@testable import OTransCore
@testable import OTransMLX

final class HyMLXTests: XCTestCase {
    func testEngineChoicesRoundTrip() throws {
        for e in [TranslationEngine.ollama, .mlx, .apple] {
            XCTAssertEqual(try JSONDecoder().decode(TranslationEngine.self, from: JSONEncoder().encode(e)), e)
        }
    }

    func testNoModelDoesNotAttemptRemoteLookup() {
        XCTAssertThrowsError(try HyMLX.validate(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
    }

    func testNativeAndServerPromptMatchAndEmptyBatchRetries() async throws {
        let server = try Ollama(settings: LocalModel(address: "http://localhost:11434", model: ModelPreset.hyMT.rawValue))
        let inputs = ["図書館に行きます", "駅で待ちます"]
        let source = inputs.enumerated().map {
            Dialogue(text: $0.element, box: CGRect(x: $0.offset, y: 1, width: 12, height: 30), vertical: true)
        }
        var calls = [String]()
        let output = try await Ollama.translateHy(source, names: ReadingNames()) { prompt, limit in
            calls.append(prompt)
            XCTAssertNil(limit)
            if calls.count == 1 { return "" }
            return calls.count == 2 ? "去图书馆" : "在车站等"
        }
        let batch = "[1] " + inputs[0] + "\n[2] " + inputs[1]
        XCTAssertEqual(calls, ([batch] + inputs).map { server.request(for: $0).body["prompt"] as! String })
        XCTAssertEqual(output.map(\.box), source.map(\.box))
        XCTAssertTrue(output.allSatisfy(\.vertical))
        XCTAssertEqual(output.map(\.text), ["去圖書館", "在車站等"])
    }

    func testCancellationDiscardsPendingAnswer() async throws {
        let operation = Task {
            try await Ollama.translateHy([Dialogue(text: "電車です", box: .zero)], names: ReadingNames()) { _, _ in
                withUnsafeCurrentTask { $0?.cancel() }
                return "電車"
            }
        }
        do {
            _ = try await operation.value
            XCTFail("Cancelled result was returned")
        } catch is CancellationError {}
    }

    func testInstalledModel() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["OTRANS_MLX_E2E"] == "1")
        try await HyMLX.shared.verify()
        await HyMLX.shared.unload()
    }
}
