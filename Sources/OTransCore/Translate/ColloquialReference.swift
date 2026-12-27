import Foundation

/// Resolve role markers in speech before names lose honorifics in model
/// input. Never infer an identity from the previous balloon alone.
enum ColloquialReference {
    static func prepare(_ source: String) -> String {
        var s = source
        func replace(_ pattern: String, _ replacement: String) {
            s = s.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        // お預かり is custodial for a person, not for their possessions.
        replace("(君|さん|ちゃん|様|子供|子ども)のこと(?:は|を)(責任を?持って)?お預かり(?:します|いたします)", "$1を$2保護して世話します")
        guard !source.contains(where: { "「『」』".contains($0) }) else { return s }
        // A postposed plural topic can be the experiencer of attraction
        // even when the stimulus is marked by が.
        replace(
            #"^([^、。！？]{2,26})が(?:グ|ぐ)[っッ]と(?:くる|くん|来る|来ん)(?:の)?(?:かしら|かな|だろうか)[、,]?([ァ-ヺ一-龯ー]{2,9}(?:ども|たち|達|ら))は[？…！]*$"#,
            "$2は、$1が好きなのかな？")
        replace("(あなた|あんた|君|お前)みたいな([^。、！？]{1,8}しい)の(?=が|に|を)", "$1のような$2人")
        replace("しおらしい(?=人|女性|男性|子|女|男)", "おとなしくて控えめな")
        replace("オヤジ(?:ども|たち|達|連中)", "中年男性たち")
        replace("([あこそ]の)([ァ-ヺー]{2,10})という(女|男)(?=[はがも…。！？]|$)", "$2という名前の$3性")
        // A demonstrative referring to the listener's face or visible
        // injury has a different role than a third-person possessive.
        replace("^(どうした|どうなってる)(?:の|んだ)?[、,]?その(顔|傷|手|足|格好|服|髪|目)([？！…]*)$", "その$2は$1の$3")
        replace("^(?:ご)?指名(?:だよ|です|よ|だぞ|だ)(?=[！。…]|$)", "あなたを指名する人がいる")
        replace("(自宅|事務所|部屋|現場|店)を張っ(?=た|て)", "$1を見張っ")
        replace("愚にもつかない", "くだらない")
        replace("売女(?=なん|だ|じゃ|か|[！。？])", "娼婦")
        return s
    }

    static func render(_ chinese: String, source: String) -> String {
        guard !source.contains(where: { "「」『』".contains($0) }) else { return chinese }
        if source.range(of: #"([あこそ]あ?いう|[こそあ]んな)(人間|人|連中|奴|やつ)"#, options: .regularExpression) != nil,
            source.range(of: "彼|彼女|男|女|私|僕|俺|君|お前|さん|あいつ|その子|あの子|[一-龯ァ-ヺ]が", options: .regularExpression)
                == nil
        {
            return chinese.replacingOccurrences(
                of: #"^(?:他|她)(?=(?:竟|居然|明明|總是|老是|只會|總能|從不|根本))"#, with: "", options: .regularExpression)
        }
        return chinese
    }
}
