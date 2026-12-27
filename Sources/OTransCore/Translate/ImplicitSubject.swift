import Foundation

/// Japanese frequently leaves the actor implicit. Keep that ambiguity in
/// Chinese when a clause already works without a supplied personal pronoun.
enum ImplicitSubject {
    private static let explicit = try! NSRegularExpression(
        pattern:
            "私|わたし|あたし|俺|おれ|僕|ぼく|自分|うちら|我々|われわれ|彼|あいつ|こいつ|そいつ|あの人|その人|この人|[あこそ]の子|君|あなた|あんた|お前|おまえ|皆|みんな|たち|達|らが|らは|「|『|[“”]"
    )
    private static let optionalActor = try! NSRegularExpression(
        pattern:
            #"(^|[，。！？…]\s*|^(?:因為|所以|不過|反正|其實|原來|看來|如果|要是|只要|也許|可能))([我他她]們?)(?=(?:也?會|應該|好像|似乎|得先|必須|已經|一直|正在|是在|還是得|就會|沒辦法|大概|肯定|到底要|只好|不能|可以|要是|可能|才會|要不要|得去|還得|也得))"#
    )

    // A named person in a temporal clause is not necessarily the actor
    // in the following clause. Do not invent a crowd reacting to them.
    private static func removeUnsupportedAdditions(_ chinese: String, source: String) -> String {
        guard !source.contains(where: { "「」『』".contains($0) }) else { return chinese }
        func mentions(_ pattern: String) -> Bool {
            source.range(of: pattern, options: .regularExpression) != nil
        }
        var text = chinese
        if mentions("(?:時|とき|頃|ころ|たら|あとで).*(?:喜|驚|笑|泣|怒|騒)"),
            !mentions("みんな|皆|全員|一同|人々|誰も|周り|クラス|たち|達|らは|らが|我々|一緒")
        {
            text = text.replacingOccurrences(
                of: #"([，。])(?:大家|所有人|每個人)都(?=很|好|高興|開心|興奮|嚇|笑|哭|生氣|驚)"#,
                with: "$1", options: .regularExpression)
        }
        guard explicit.firstMatch(in: source, range: NSRange(source.startIndex..., in: source)) == nil,
            !mentions("うち|わし|僕ら|キミ|貴様|そちら|こっち|こちら|[一-龯ァ-ヺ]+さん")
        else { return text }
        // Direction is encoded in て行く vs て来る. Avoid supplying a
        // destination person unless meeting or assistance is mentioned.
        if mentions("(上が|登|上|降り|下り|下が|戻|歩|走|渡)(?:って|りて|いて)(?:行く|いく|く)"),
            !mentions("来|くれ|会|逢|訪|探|迎|助|呼|見に|もら|あげ|ため|所|ところ|家|部屋")
        {
            text = text.replacingOccurrences(
                of:
                    #"((?:爬|走|跑|上|下|到|回|過)[上下到回過去來樓層一二三四五六七八九十百0-9]{0,9})(?:來|去)(?:找|看|接|見)[我你他她]們?(?=[很太超真好實簡麻累。！…，]|$)"#,
                with: "$1", options: .regularExpression)
        }
        if mentions("(?:のかしら|なのかな|のだろうか|んだろうか|のかな)ね?[？…！。]*$"),
            !mentions("ですか|でしょうか|[一-龯ァ-ヺ]+(?:が|は)|なさい")
        {
            text = text.replacingOccurrences(
                of: #"^((?:…+)?(?:難道|到底|莫非|該不會|是不是)?)(?:你|他|她|我)們?(?=覺得|認為|以為|真的|還在|已經|想要|打算|會不會)"#,
                with: "$1", options: .regularExpression)
        }
        if mentions("は(?:頂く|いただく)[ぞよ！。…]*$"), !mentions("もら|くれ|[一-龯]が|食べ|飲") {
            text = text.replacingOccurrences(
                of: #"(?:就是|就)?要被(?:我|我們)(?:拿走|拿下|佔領)(?=[！。…]|$)"#,
                with: "一定要拿下", options: .regularExpression)
        }
        return text
    }

    static func render(_ translation: String, source: String) -> String {
        let chinese = removeUnsupportedAdditions(translation, source: source)
        // If the subject is explicit, a generated beneficiary can still
        // change who is involved. Retain giving, receiving and helping verbs.
        if source.range(of: "[一-龯ァ-ヺつ]が", options: .regularExpression) != nil, chinese.contains("會幫我"),
            source.range(
                of: "私|わたし|俺|僕|あたし|おれ|ぼく|うち|我|もら|貰|くれ|くださ|あげ|やる|ため|代わ|手伝|助け|頼|いただ|頂|応援|援助|「|『",
                options: .regularExpression) == nil
        {
            return chinese.replacingOccurrences(
                of: "會幫我(?=處理|整理|打掃|收拾|清理|打理|清掃|解決|完成|善後)", with: "會", options: .regularExpression)
        }
        guard source.range(of: "[ぁ-ヺ]", options: .regularExpression) != nil,
            !chinese.contains("「"), !chinese.contains("『"),
            explicit.firstMatch(in: source, range: NSRange(source.startIndex..., in: source)) == nil,
            source.range(of: "[一-龯ァ-ヺー々]+(?:が|は|も)", options: .regularExpression) == nil
        else { return chinese }
        let span = NSRange(chinese.startIndex..., in: chinese)
        if source.range(of: "^(?:見つけ|捕まえ|捕え|発見し)たら", options: .regularExpression) != nil,
            source.range(of: "キミ|てめえ|おまえ|貴様|君|あなた|あんた|お前", options: .regularExpression) == nil
        {
            return chinese.replacingOccurrences(
                of: "^((?:一旦|如果|要是|只要)?(?:找到|抓到|逮到|發現))你(?=就|便|，)", with: "$1", options: .regularExpression)
        }
        // Preserve contrasts and dialogues with multiple participants.
        guard chinese.range(of: "[我他她你您].*[我他她你您]", options: .regularExpression) == nil else {
            return chinese
        }
        return optionalActor.stringByReplacingMatches(in: chinese, range: span, withTemplate: "$1")
    }
}
