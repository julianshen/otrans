import Foundation
import NaturalLanguage

/// Recover a postposed argument only when a predicate boundary is visible.
/// Apply to the model input, never to the transcript or overlay geometry.
enum JapaneseInversion {
    private static let conditional = try! NSRegularExpression(
        pattern:
            #"(^|[。！？…])([^。、！？…]{2,36}(?:だろうか|のだろう|んだろう|のかな|できるか|だろう|でしょうか))[、,]?((?:もし|これ|それ|あれ|あの|この|その)[^。、！？…]{1,22}(?:ならば?|だったら|なければ|ければ|たら))([！？。…]*)$"#
    )

    static func normalize(_ text: String) -> String {
        guard text.count <= 128, !text.contains(where: { "「」『』“”".contains($0) }) else { return text }
        let span = NSRange(text.startIndex..., in: text)
        if let match = conditional.firstMatch(in: text, range: span) {
            let ending = String(text.reversed().prefix { "。！？…".contains($0) })
            let question = ending.contains("？") || ending.contains("。") ? "" : "？"
            return conditional.stringByReplacingMatches(
                in: text, range: match.range, withTemplate: "$1$3、$2$4" + question)
        }
        let body = text.dropLast(text.reversed().prefix { "。！？…".contains($0) }.count)
        let start =
            body.lastIndex(where: { "。！？…".contains($0) }).map { body.index(after: $0) } ?? body.startIndex
        let clause = String(body[start...])
        guard clause.count >= 5, clause.count <= 56 else { return text }
        let suffix = text[body.endIndex...]
        let prefix = text[..<start]
        if clause.range(
            of: #"^[一-龯ぁ-ん]+しい(?:そんな|こんな|あんな)(?:こと|もの|話|事)$"#,
            options: .regularExpression) != nil
        {
            return String(prefix)
                + clause.replacingOccurrences(
                    of: #"^(.+しい)((?:そんな|こんな|あんな).+)$"#, with: "$2は$1", options: .regularExpression) + suffix
        }

        // A noun ending in a copula cannot normally modify a following
        // demonstrative. Keep an existing subject or contrast intact.
        if clause.hasSuffix("は"), !clause.dropLast().contains("は") {
            let topic = clause.replacingOccurrences(
                of:
                    #"^([^、。]+?(?:です|だよ|だな|なんだ|んだ|だ|だった|じゃない|ないよ|のか))[、,]?((?:あんな|そんな|こんな|この|その|あの)[一-龯ァ-ヺー]{1,8}|私|僕|俺|お前|君|彼女|彼|あなた|あいつ|こいつ|そいつ)は$"#,
                with: "$2は$1", options: .regularExpression)
            if topic != clause { return String(prefix) + topic + suffix }
        }
        guard body.hasSuffix("を"), clause.filter({ $0 == "を" }).count == 1 else { return text }
        // A comma following a request or finite question marks a stronger
        // boundary than a plain attributive verb, e.g. 読んだ本を.
        if let comma = clause.lastIndex(where: { "、,".contains($0) }) {
            let predicate = String(clause[..<comma])
            let object = String(clause[clause.index(after: comma)...])
            guard object.count >= 2, object.count <= 22,
                object.range(of: #"[、,。…はがも]|から|ので|けど"#, options: .regularExpression) == nil,
                predicate.range(
                    of: #"(?:[てで](?:くれ|ください|ほしい|下さい|くれるか)|[うくぐすつぬぶむる]な|なさい|ろよ|ますか|るか|たか|のか|んだ|たいんだ|てみせる)$"#,
                    options: .regularExpression) != nil
            else { return text }
            return String(prefix) + object + predicate + suffix
        }
        // In unpunctuated OCR require a complete tool phrase, an explicit
        // determiner and a separate direct object. Token boundaries keep
        // trailing verb kana attached to the stem, even in compounds.
        guard clause.contains("で") else { return text }
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.setLanguage(.japanese)
        tokenizer.string = clause
        let tokens = tokenizer.tokens(for: clause.startIndex..<clause.endIndex)
        var options = [String]()
        for token in tokens {
            let verb = String(clause[token])
            guard verb.range(of: #"^[一-龯][一-龯ぁ-ん]*[うくぐすつぬぶむる]$"#, options: .regularExpression) != nil else {
                continue
            }
            let lead = clause[..<token.lowerBound]
            guard lead.isEmpty || lead.hasSuffix("て") || lead.hasSuffix("で") else { continue }
            let tail = String(clause[token.upperBound...])
            guard
                let tool = tail.range(
                    of: #"^(?:(?:この|その|あの|自分の)[一-龯ァ-ヺー]{1,8}|[^。、！？…を]{1,14}[れったい][一-龯]{1,3})で"#,
                    options: .regularExpression)
            else { continue }
            let object = tail[tool.upperBound...]
            guard
                object.range(
                    of: #"^(?:[一-龯ァ-ヺー]{1,6}の|この|あの|その)?[一-龯ァ-ヺー]{1,10}を$"#, options: .regularExpression)
                    != nil
            else { continue }
            options.append(String(lead) + (lead.isEmpty ? "" : "、") + tail + verb)
        }
        guard options.count == 1 else { return text }
        return String(prefix) + options[0] + suffix
    }
}
