import Foundation

/// References are to numbered translation slots, never to detector IDs.
/// Two characters from different panels may be drawings of the same person.
enum HyContext {
    struct Plan {
        let slots: [Int]
        let background: String
    }

    /// Use one bounded second request, leaving unrelated translations untouched.
    static func plan(_ groups: [Dialogue], pending: [Int], links: Set<Int>, targets: Set<Int>? = nil, hints: [Int: String] = [:]) -> Plan? {
        guard pending.count >= 2 || !hints.isEmpty else { return nil }
        struct Edge {
            let start, end: Int
            let note: String
            let priority: Int
            var joins = false
        }
        var edges = [Edge]()
        func valid(_ g: Dialogue) -> Bool {
            !g.isSoundEffect && !g.text.contains(where: { "「」『』".contains($0) })
        }
        for slot in pending.indices.dropFirst() {
            let a = pending[slot - 1]
            let b = pending[slot]
            let first = groups[a]
            let next = groups[b]
            guard a + 1 == b, valid(first), valid(next), first.vertical == next.vertical,
                next.speakerCue != .conflicting
            else { continue }
            if let p = first.panelID, let q = next.panelID, p != q { continue }
            let samePanel = first.panelID != nil && first.panelID == next.panelID
            func add(_ note: String, priority: Int = 0, joins: Bool = false) {
                edges.append(Edge(start: slot - 1, end: slot, note: note, priority: priority, joins: joins))
            }
            switch next.speakerCue {
            case .reply: add("是一问一答，后一句由对方回答")
            case .differentVoice, .opposingTails: add("换了说话人，不能沿用前一句的第一人称")
            case .sharedBalloon, .sameVoice, .continuation:
                let connected = links.contains(slot) || next.speakerCue == .continuation
                add("由同一人说" + (connected ? "，语意相连" : ""), joins: connected)
            case .unknown:
                if samePanel && first.text.range(of: #"[うくすつぬぶむるい]ほど$"#, options: .regularExpression) != nil {
                    add("是一句话，越…越…", priority: 1, joins: true)
                } else if links.contains(slot) {
                    add("语意相连", priority: 1, joins: true)
                } else if samePanel && first.text.hasSuffix("？") && !next.text.contains("？")
                    && next.text.count >= 4
                {
                    add("在同一画格，后一句可能在回答前一句，请结合回答理解问题", priority: 2)
                } else if samePanel && (first.text.hasSuffix("…") || next.text.hasPrefix("…"))
                    && first.text.count + next.text.count >= 12
                {
                    add("在同一画格，结合前后文理解省略部分，不能确定说话人时不要补出人称", priority: 3)
                }
            case .conflicting: break
            }
        }
        // Compare distant instances only inside the same uninterrupted panel.
        for i in pending.indices where i >= 2 {
            let b = pending[i]
            let g = groups[b]
            guard let person = g.characterID, let panel = g.panelID,
                let j = (max(0, i - 5)..<(i - 1)).last(where: { groups[pending[$0]].characterID == person }),
                b - pending[j] == i - j,
                (j...i).allSatisfy({ k in
                    let v = groups[pending[k]]
                    return valid(v) && v.panelID == panel && v.speakerCue != .conflicting
                })
            else { continue }
            edges.append(Edge(start: j, end: i, note: "来自同一人", priority: 0))
        }
        // Isolated bubbles may have strong grammatical evidence without
        // a speaker link. Keep them inside the same bounded second request.
        var selected = Set(hints.keys.filter { pending.indices.contains($0) }.sorted().prefix(8))
        var chosen = [Edge]()
        for edge in edges.sorted(by: { $0.priority < $1.priority }) {
            if let targets, !targets.contains(edge.start), !targets.contains(edge.end) { continue }
            let expanded = selected.union(edge.start...edge.end)
            if expanded.count <= 8 {
                chosen.append(edge)
                selected = expanded
            }
        }
        guard !selected.isEmpty else { return nil }
        let slots = selected.sorted()
        let numbers = Dictionary(uniqueKeysWithValues: slots.enumerated().map { ($0.element, $0.offset + 1) })
        var notes = chosen.map { edge in
            let hint = "第\(numbers[edge.start]!)、\(numbers[edge.end]!)句" + edge.note
            guard edge.joins else { return hint }
            let a = groups[pending[edge.start]].text
            let b = groups[pending[edge.end]].text
            return hint + "。原句：" + String((a + b).prefix(100))
        }
        for (i, slot) in slots.enumerated() {
            if let hint = hints[slot] { notes.append("第\(i + 1)句" + hint) }
        }
        let background = """
            日本漫画对白。\(notes.joined(separator: "；"))。
            没有关联的句子彼此独立。注意省略的主语、称呼和反问。保留每行原编号，逐行翻译，不合并，不添加角色标签或解释。
            """
        return Plan(slots: slots, background: background)
    }
    static func translate(
        lines: [String], background: String,
        ask: (String, String) async throws -> String
    ) async throws -> [String]? {
        guard !background.contains("<｜"), !lines.contains(where: { $0.contains("<｜") || $0.contains("〖") }) else {
            return nil
        }
        let page = lines.enumerated().map { "[\($0.offset + 1)] " + $0.element }.joined(separator: "\n")
        try Task.checkCancellation()
        do {
            let reply = try await ask(page, background)
            try Task.checkCancellation()
            guard let parts = Ollama.parse(reply, count: lines.count),
                parts.allSatisfy({
                    $0.range(
                        of: #"([ぁ-ヺ]|〖|〗|<｜|^\s*(?:角色|人物|說話人|说话人|[A-Z甲乙丙])\s*[:：])"#,
                        options: .regularExpression) == nil
                })
            else { return nil }
            return parts
        } catch is TranslationError {
            // An optional retry must not discard an already usable page.
            try Task.checkCancellation()
            return nil
        }
    }
}
