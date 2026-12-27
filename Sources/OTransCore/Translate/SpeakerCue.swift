import Foundation

/// Relative to the preceding bubble in reading order. This does not assign
/// names or genders, or assume that every conversation has two participants.
public enum SpeakerCue: String, Codable {
    case unknown, continuation, sharedBalloon, sameVoice, differentVoice, opposingTails, reply, conflicting

    var breaksContext: Bool {
        switch self {
        case .differentVoice, .opposingTails, .reply, .conflicting: return true
        default: return false
        }
    }

    static func assess(
        _ a: Dialogue, _ b: Dialogue, previous: BalloonOutline?, current: BalloonOutline?
    ) -> Self {
        guard !a.isSoundEffect, !b.isSoundEffect, a.vertical == b.vertical,
            !a.box.isEmpty, !b.box.isEmpty,
            abs(a.box.midX - b.box.midX) < 0.36, abs(a.box.midY - b.box.midY) < 0.36,
            !a.text.contains(where: { "「」『』".contains($0) }),
            !b.text.contains(where: { "「」『』".contains($0) })
        else { return .unknown }
        let shared = previous != nil && previous?.seed == current?.seed
        var opposed = false
        if let previous, let current, !shared, previous.tail * current.tail == -1 {
            let overlap = min(previous.bounds.maxY, current.bounds.maxY) - max(previous.bounds.minY, current.bounds.minY)
            opposed = overlap > min(previous.bounds.height, current.bounds.height) / 3
        }
        // Only compare marked self references, never the addressee or
        // a pronoun inside an attributed quotation.
        func voice(_ text: String) -> String? {
            guard let r = text.range(of: #"(俺|おれ|オレ|僕|ぼく|ボク|私|わたし|あたし|わし)(?=は|が|も|の|だ|です)"#, options: .regularExpression),
                text.range(of: "って言|と言っ|って聞", options: .regularExpression) == nil
            else { return nil }
            switch String(text[r]) {
            case "俺", "おれ", "オレ": return "俺"
            case "僕", "ぼく", "ボク": return "僕"
            case "私", "わたし": return "私"
            default: return String(text[r])
            }
        }
        let x = voice(a.text), y = voice(b.text)
        let distinct = x != nil && y != nil && x != y
        let directAnswer = a.text.hasSuffix("？")
            && b.text.range(of: #"^[…―ー]*(?:はい|いいえ|うん|いや|違う|そうだ|そうです)(?:[、。！？…]|$)"#, options: .regularExpression) != nil
        if (shared && (distinct || directAnswer)) || (opposed && x != nil && x == y) { return .conflicting }
        if shared { return .sharedBalloon }
        if opposed { return .opposingTails }
        if distinct { return .differentVoice }
        if directAnswer { return .reply }
        if x != nil, x == y, !a.text.hasSuffix("？") { return .sameVoice }
        if x != nil, a.text.hasSuffix("は"), y == nil,
            !b.text.contains("？"), abs(a.box.midY - b.box.midY) < 0.26,
            b.text.range(of: #"^(君|あなた|お前|あんた|彼|[一-龯ァ-ヺ]{2,}は)"#, options: .regularExpression) == nil {
            return .continuation
        }
        return .unknown
    }

    static func annotate(_ groups: [Dialogue], page: MangaImage) throws -> [Dialogue] {
        guard groups.count > 1 else { return groups }
        var output = groups
        var last: BalloonOutline?
        for i in groups.indices {
            try Task.checkCancellation()
            let current = groups[i].isSoundEffect ? nil : BalloonOutline.find(in: page, box: groups[i].box)
            if i > 0 {
                output[i].speakerCue = assess(groups[i - 1], groups[i], previous: last, current: current)
            }
            last = current
        }
        SpeechExchange.annotate(&output)
        return output
    }
}
