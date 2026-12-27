import Foundation

/// Infer the participants of reported speech within a small local exchange.
/// Keep the source, recipient and topic distinct. No character dictionary.
enum SpeechExchange {
    private static func close(_ a: Dialogue, _ b: Dialogue) -> Bool {
        a.vertical == b.vertical && !a.isSoundEffect && !b.isSoundEffect
            && !a.box.isEmpty && !b.box.isEmpty
            && abs(a.box.midX - b.box.midX) < 0.25 && abs(a.box.midY - b.box.midY) < 0.16
            && !(a.box.maxX < 0.49 && b.box.minX > 0.51 || b.box.maxX < 0.49 && a.box.minX > 0.51)
            && !(a.text + b.text).contains(where: { "「」『』".contains($0) })
    }

    // A finite question may be followed by a postposed source or topic.
    // Only attach a fragment with an explicit case marker and no new subject.
    static func annotate(_ groups: inout [Dialogue]) {
        for i in groups.indices.dropFirst() {
            let first = groups[i - 1], next = groups[i]
            guard close(first, next), first.text.hasSuffix("？"), next.speakerCue == .unknown,
                first.text.range(of: "聞|訊|教|伝|言|頼|届|もら|貰|受け", options: .regularExpression) != nil,
                next.text.range(of: #"^[^、はがも！？。…]{2,18}(から|について|のことを|に関して)[…―]*$"#,
                                options: .regularExpression) != nil else { continue }
            groups[i].speakerCue = .continuation
            let j = i + 1
            guard j < groups.count, groups[j].speakerCue == .unknown, close(next, groups[j]) else { continue }
            let response = groups[j].text
            if response.range(of: #"^(?:[…―]*[！？]|[…―]*(?:はい|いいえ|うん|いや|違う|そう)[、。！？…])"#,
                              options: .regularExpression) != nil {
                groups[j].speakerCue = .reply
            }
        }
    }

    static func prepare(_ groups: [Dialogue], inputs: inout [String]) {
        for i in groups.indices.dropFirst() where groups[i].speakerCue == .continuation {
            let q = groups[i - 1].text
            guard q.hasSuffix("？"),
                q.range(of: #"聞(?:いた|いてい?る|きました)(?:のか|か|の|んですか)?？$"#,
                        options: .regularExpression) != nil,
                q.range(of: "君|あなた|お前|あんた|彼|誰が", options: .regularExpression) == nil,
                groups[i].text.range(of: #"から[…―]*$"#, options: .regularExpression) != nil,
                q.range(of: #"^(俺|僕|私|わたし|ぼく|おれ)(のこと|について|に関して)"#,
                        options: .regularExpression) != nil else { continue }
            // A first-person topic is not the agent of the listening verb.
            inputs[i - 1] = "あなたは" + inputs[i - 1].replacingOccurrences(
                of: #"^(.{1,3})のことを?"#, with: "$1について", options: .regularExpression)
            inputs[i - 1] = inputs[i - 1].replacingOccurrences(
                of: #"聞(?:いた|いてい?る|きました)(?=(?:のか|か|の|んですか)?？$)"#,
                with: "耳にした", options: .regularExpression)
            let j = i + 1
            guard j < groups.count, groups[j].speakerCue == .reply else { continue }
            for k in j..<min(j + 2, groups.count) {
                if k > j && (groups[k].speakerCue.breaksContext || !close(groups[j], groups[k])) { break }
                // A quotation complement in the reply reverses the listener.
                if inputs[k].range(of: #"(とだけ|だと|だって)[…―]+$"#, options: .regularExpression) != nil,
                    !inputs[k].contains(where: { "「」『』".contains($0) }) {
                    inputs[k] = inputs[k].replacingOccurrences(
                        of: #"[…―]+$"#, with: "聞きました…", options: .regularExpression)
                    break
                }
            }
        }
    }
}
