import Foundation
import XCTest

@testable import OTransCore

final class ModelPresetTests: XCTestCase {
    private func client(_ model: String) throws -> Ollama {
        try Ollama(settings: LocalModel(address: "http://localhost:11434", model: model))
    }

    func testExistingTagsAndPresets() {
        XCTAssertEqual(ModelPreset(model: "translategemma:4b"), .translateGemma)
        XCTAssertEqual(ModelPreset(model: "translategemma:12b"), .custom)
        XCTAssertEqual(ModelPreset(model: ModelPreset.hyMT.rawValue.lowercased()), .hyMT)
        XCTAssertEqual(ModelPreset(model: "hf.co/tencent/Hy-MT3-7B-GGUF:Q4_K_M"), .custom)
        XCTAssertEqual(ModelPreset(model: "local/custom:4b"), .custom)
    }

    func testTranslateGemmaAndCustomKeepChatAPI() throws {
        for name in [ModelPreset.translateGemma.rawValue, "custom:test"] {
            let req = try client(name).request(for: "お元気ですか？")
            XCTAssertEqual(req.route, "chat")
            XCTAssertNil(req.body["raw"])
            XCTAssertEqual(req.body["model"] as? String, name)
            let messages = try XCTUnwrap(req.body["messages"] as? [[String: String]])
            XCTAssertEqual(messages, [["role": "user", "content": Ollama.prompt("お元気ですか？")]])
        }
    }

    func testHyUsesRawTemplateForBothBatchAndSingleRetry() async throws {
        let hy = try client(ModelPreset.hyMT.rawValue)
        var calls = [String]()
        let result = try await Ollama.translatePage(["誰？", "私だ"]) { text in
            let req = hy.request(for: text)
            XCTAssertEqual(req.route, "generate")
            XCTAssertNil(req.body["messages"])
            XCTAssertEqual(req.body["raw"] as? Bool, true)
            XCTAssertEqual(req.body["stream"] as? Bool, false)
            XCTAssertEqual(req.body["model"] as? String, ModelPreset.hyMT.rawValue)
            let prompt = try XCTUnwrap(req.body["prompt"] as? String)
            XCTAssertEqual(
                prompt,
                "<｜hy_begin▁of▁sentence｜><｜hy_User｜>将以下文本翻译为繁体中文，注意只需要输出翻译后的结果，不要额外解释：\n\n" + text
                    + "<｜hy_Assistant｜>")
            calls.append(text)
            return calls.count == 1 ? "[1] 誰？\n[2] 私だ" : "是我"
        }
        XCTAssertEqual(calls, ["[1] 誰？\n[2] 私だ", "私だ"])
        XCTAssertEqual(result, ["誰？", "是我"])
    }

    func testBothInstalledModelsWithCorrections() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["OTRANS_COMPARE"] == "1")
        let groups = [
            Dialogue(text: "落ちつけよ！", box: CGRect(x: 0.7, y: 0.1, width: 0.04, height: 0.2), vertical: true),
            Dialogue(text: "明日も会おうね", box: CGRect(x: 0.3, y: 0.5, width: 0.2, height: 0.04)),
        ]
        for model in [ModelPreset.translateGemma, .hyMT] {
            let result = try await client(model.rawValue).translate(groups)
            XCTAssertEqual(result.map(\.box), groups.map(\.box))
            XCTAssertEqual(result.map(\.vertical), groups.map(\.vertical))
            XCTAssertEqual(result[0].text, "冷靜點！")
            XCTAssertTrue(result[1].text.contains("明"), result[1].text)
        }
    }
}
