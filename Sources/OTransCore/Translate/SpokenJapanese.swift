import Foundation

/// Disambiguate common manga speech on a copy of the OCR result.
/// Leave quoted speech, names and the original positions alone.
enum SpokenJapanese {
    private static let command = try! NSRegularExpression(pattern: #"^([一-龯ぁ-ん]+)けと言ったら\1くんだ！+$"#)

    private static func prepare(_ source: String) -> String {
        if let match = command.firstMatch(in: source, range: NSRange(source.startIndex..., in: source)),
            let range = Range(match.range(at: 1), in: source)
        {
            // The repeated imperative is easily mistaken for a conditional.
            return "命令だ、今すぐ" + source[range] + "け！"
        }
        var s = ColloquialReference.prepare(source)
        func replace(_ pattern: String, _ replacement: String) {
            s = s.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        guard !source.contains("「"), !source.contains("『") else { return s }
        // A verbal noun + する has an unambiguous dictionary ending.
        // Express an obligation positively, without guessing godan stems.
        replace("([一-龯]{2,})し(?:ないと|なければ|なくては)(?:いけない|ならない)(?=[。！…]*$)", "$1する必要がある")
        replace("([一-龯]{2,})し(?:ないと|なければ|なくては)(?:いけません|なりません)(?=[。！…]*$)", "$1する必要があります")
        // Expand contracted predicates only at a clause boundary. In
        // particular, てらんねー negates the speaker's ability to continue.
        replace("([てで])らん(?:ね[えー]+|ない)(?=[…！。]*[よぞなわ]*[！。…]*$)", "$1はいられない")
        // An explicitly marked topic followed by ごめんだ rejects an
        // option. Polite apologies and unmarked ごめん stay untouched.
        replace("((?:僕|ぼく|俺|おれ|私|わたし|あたし|それ|あれ)は)ごめんだ(?=[！。…]|$)", "$1お断りだ")
        // Topic filler before a second, named subject is not part of
        // either name. Do not consume the beginning of させる or される.
        replace("((?:お?[父母兄姉]|[ァ-ヺー]{2,10}|[一-龯]{2,5})さん)さ(?=(?:[ァ-ヺー]{2,10}|[一-龯]{2,5})(?:さん|くん|君|ちゃん)が)", "$1は、")
        if s.contains("移植") {
            replace("心[異屋](?=[をがの])", "心臓")
            // In the passive construction the possessive identifies the
            // donor. Keep the recipient unspecified.
            replace("([一-龯ァ-ヺー]{1,6})の(心臓|肝臓|腎臓|角膜|骨髄)を移植された", "$1からの$2の移植を受けた")
        }
        replace("(?<=[ぁ-ん])＜(?=[一-龯ぁ-ん])", "く")
        // Make ellipsis, quotation and requests explicit before translation.
        replace("^ただいま(?=(?:お?[父母兄姉]さん|お[爺婆]ちゃん)[！…。]*$)", "今帰ってきたよ、")
        replace("手(?:ブラ|ぶら)(?=だ|で|のまま)", "何も持っていない状態")
        replace("向こうから(?=会いに|連絡|電話|誘って|声をかけ)", "相手が自分から")
        replace("こっちから(?=行かず|会いに|連絡|電話|誘って)", "自分から")
        replace("ガツガツして(?:る|いる)(?=と思われ)", "焦って積極的になりすぎている")
        replace("の目を盗んで", "に気づかれないようにこっそり")
        replace("((?:罪|流血|血|犠牲|過ち|損失)を)あがなう(?=だろう|こと|ため|[。！？…]|$)", "$1償う")
        replace("(?<![ァ-ヺ])ペンピ(?=か|だ|で|に|[。！？…]|$)", "便秘")
        replace("燃える(?:ゴミ|ごみ)(?=の日|を|は)", "可燃ごみ")
        replace("(?<![ァ-ヺー])ニート(?=だ|の|に|です)", "【尼特族】")
        // にでも before a verb or following a pronoun is not a suggestion.
        replace("([一-龯ァ-ヺー]{1,8}(?:屋|店)|病院|学校|図書館)にでも(?=…+$)", "$1に行ってみたらどうかな")
        replace("([てで])くれる[？]$", "$1くれませんか？")
        replace("([ァ-ヺー]{3,})って(?=[ァ-ヺ]{3,}|会社|店|企業|団体)", "「$1」という")
        replace("(?<=[一-龯ぁ-ん])(来る|行く|帰る|会う|出る|休む)って$", "$1と言っていた")
        replace("(ネジ|ねじ|螺子)巻き式", "【手動上發條式】")
        // A labelled production agency and an excited request for an
        // autograph have different senses from a professional and paper.
        replace("([ァ-ヺー]{2,})(?:プロ|ブロ)(?=」というプロダクション)", "$1")
        replace("」というプロダクション", "」という芸能事務所")
        replace("([ァ-ヺー]{3,})[プブ]ロの(?=[一-龯・]{1,6}社長)", "「$1」という芸能事務所の")
        if s.contains("色紙"), s.range(of: "ヤバ|サイン|俳優|女優|アイドル", options: .regularExpression) != nil {
            replace("色紙", "サイン用の色紙")
            replace("ヤバイ(?=ヤバ)", "すごい！")
            replace("ヤバすぎ", "すごすぎる")
        }
        replace("写メを(?=[！？…])", "写真を撮ろう")
        replace("大女優", "大物の女優")
        // Expand a contracted conditional and separate its consequence.
        replace("^([一-龯]+)けりゃ(?=[一-龯ぁ-ん])", "もし$1いのなら、")
        replace("^([一-龯ぁ-ん]+)けりゃ(?=[一-龯ぁ-ん])", "$1ければ、")
        // Sentence-final だと after an imperative echoes another speaker.
        // Exclude noun copulas and conditional だと followed by a predicate.
        replace("^(.*(?:しろ|せよ|やれ|行け|来い|死ね|待て|止まれ|帰れ|やめろ|出ていけ|黙れ))だと[！？]*$", "「$1」と言ったのか！？")
        replace(#"([一-龯ァ-ヺー]{1,8})？\1だと[！？]*$"#, "$1？$1と言ったのか！？")
        // In a drawing context マジック is a marker, not a trick.
        replace("マ[ジン]ックで([^！？。]{0,9})かいた", "油性ペンで$1描いた")
        // Rough speech lengthens the vowel in みたいな. Vertical OCR
        // sometimes interprets the bar as punctuation after a pronoun.
        replace("(?<=[ァ-ヺー俺僕君前])みて[！ー]な(?=[一-龯ぁ-んァ-ヺ])", "みたいな")
        replace("ぶつ(?=飛ば[さしすせそ])", "ぶっ")
        replace("^おい[がガ]キ(?=[！…]|$)", "おい、小僧")
        replace("変態を起こし(?=た|て)", "姿が変わっ")
        replace("この(俺|私|僕)(?=[ァ-ヺー]{3,10}様)", "この$1、")
        replace("を前にして([^。！？…]{1,12}ない)とは(?=[…！]*$)", "を目の前にしても、まさか$1なんて！")
        replace("会社疲れの", "会社の仕事に疲れた")
        replace("無職(?=[。！…]|$)", "仕事がない")
        replace("([ただ])ところで(?=[^。！？]*じゃねー)", "$1としても、")
        replace("気分じゃねーや", "気にはなれない")
        replace("目・?が死んでい(?:る|(?=$))", "目に生気がない")
        replace("死んだ目", "うつろな目")
        replace("^(うつろな目|同郷|同級生|同期)のよしみだ", "お互いに$1だから、")
        replace("見逃して(?:あげましょう|やろう|あげる)(?=[！。]|$)", "今回は大目に見てやる")
        replace("のよしみだ(?=特別|だから|[。！])", "という共通点があるから、")
        replace("(アゴ|あご|顎)の割れた(?=ガキ|子供|少年|男|人)", "あごに溝のある")
        replace("八つ裂きの刑", "体を引き裂く刑")
        replace("(?<=[てで])いいる(?=の|ん|[。！]|$)", "いる")
        replace("^([^。！？「」はが]+)を(?:やって|して)いる者だ[。！]?$", "私は$1をしています")
        replace("^(私は)?趣味で(?=.+を(?:やって|して|する))", "$1趣味として")
        replace("ワンパン(?=で|を|だ|！|$)", "一発のパンチ")
        // Disambiguate idioms before translation. Keep literal hand-holding
        // and the proverb about money in hell out of these substitutions.
        // Expand the colloquial double negative as an affirmative. A
        // single negative (とまんねえ) must keep its original polarity.
        replace("の目に(?:とま|留ま)んねえわけねえだろ", "の目に必ず留まるに決まっている")
        replace("後ろについてる(?=怖い人)", "裏で支えている")
        replace("助け(?:舟)?なんか出したら", "助けようとしたら")
        replace("なきゃなんね(?:え|ん)(?=だ)", "なければならないの")
        replace("放っといた方が", "干渉しない方が")
        replace("おいバカ止めろって", "おい、バカ、やめろと言っている")
        replace("出来ね！のか", "できないのか")
        replace("じやなスか", "じゃないですか")
        replace("ありや(?=イジメ)", "あれは")
        replace("遊び半分で", "面白半分で")
        replace("見ました先輩？", "先輩、見ましたか？")
        replace("苛める", "いじめる")
        replace("(?<=[ぁ-んァ-ヺ])の奴(?=言いつけた)", "は、")
        replace("体が貸本", "体が資本")
        replace("体が資本て奴", "体が資本だということ")
        replace("厳しくね(?=？)", "厳しすぎないか")
        replace("おせー(?=！)", "遅い")
        replace("持ち切れない", "全部を手に持てない")
        replace("ノルマ[•・]一なせ", "ノルマをこなせ")
        replace("もみ消してくれん", "隠蔽してくれる")
        replace("^いつつも", "いつも")
        replace("いつそ(?=せいせい)", "いっそ")
        replace("てゆーか", "というか")
        replace("じやな(?=い|$)", "じゃな")
        replace("じゃねーの", "じゃないの")
        replace("バッカ(?=じゃ)", "バカ")
        replace("笑えねーよ", "全然面白くないよ")
        replace("でしよ(?=[！？]|$)", "でしょ")
        replace("正義の味方気取り", "正義のヒーローのつもり")
        replace("赤の他人", "全く知らない人")
        replace("美人局(?=か|だ|です|に|の|[！？。…]|$)", "美人を使う恐喝詐欺")
        replace("まとまった金(?!額)", "かなりの大金")
        replace("突っ立ってんだよ", "ぼんやり立っているんだよ")
        replace("一度に言われても(?=…|$)", "一度にたくさん言われても困る")
        replace("(?<!チキン)ナゲット(?=と|を|[！？…]|$)", "チキンナゲット")
        replace("(?<!お)見合いだって", "お見合いだって")
        replace("立て替えといて[1ー]?", "代金を先に払っておいて、")
        replace("登らせんなよ([^。！？]+)よ", "$1を登らせるなよ")
        replace("だっつってんだろ", "だと言っているだろ")
        replace("生っちろい", "青白い")
        replace("(?<=大人|悪人|犯人|殺人鬼|暴漢)の手にかかる", "の被害者になる")
        replace("見て見ぬふりをしてれば", "見ていながら気づかないふりをしていれば")
        replace("地獄の沙汰(?=さ|だ|です|[！。…]|$)", "地獄でしか起きないようなこと")
        replace("ひでえツラ", "ひどい顔")
        replace("見て見ぬふりと当りなら", "見て見ぬふりと言うなら")
        replace("よかりた(?=のか|んだ)", "よかった")
        replace("酷え(?=こと|事)", "ひどい")
        replace("しやがる(?=[！…。]|$)", "するなんて")
        replace("^(まさか[^！？。「」]+?)はしないだろう[！？…。]*$", "$1するのか？")
        replace("^じゃあ(俺|私|僕|君|お前)は本気なのか", "つまり、$1は本気なんだろうか")
        replace("^(夢|悪夢|冗談|勘違い|誤解|作り話)で[良よ]かった…", "幸い、ただの$1だった。")
        // The first finite verb in an emphatic repetition ends a sentence.
        replace(#"^([一-龯]{1,3})す\1して"#, "$1す。$1して")
        s = JapaneseInversion.normalize(s)
        // Recovering one's own abstract future differs from taking an
        // object away from another person. Preserve explicit victims.
        if !s.contains("から"), !s.contains("人の"), !s.contains("が"), !s.contains("は") {
            replace("((?:俺|私|僕|自分)の(?:自由|未来|権利|人生)を)奪い取る", "$1勝ち取る")
        }
        replace("縁談が来た(?=相手は)", "縁談が来た。")
        replace("^(?:もし)?([一-龯]{1,4})が\\1でなかったら", "もしその$1が、本当は$1ではなかったら")
        replace("同郷の", "同じ故郷出身の")
        // A standalone noun followed by だって…？ echoes what was just said.
        replace("^([一-龯ァ-ヺー]{1,6})だって…+？$", "$1と言ったのか…？")
        replace("(何で|なぜ)(こんな|そんな|あんな)(酷い|ひどい|残酷な)ことを(?=…|$)", "なぜ$2残酷なことをするのか")
        replace("んじまった(?=[…！？。]|$)", "んでしまった")
        replace("^([一-龯]{1,4})に帰ろう(?=[一-龯ァ-ヺ]{1,5}[！？…]*$)", "一緒に$1に帰ろう、")

        replace("だろうか(?=これ|それ|あれ)", "だろうか？")
        replace("んじまうぜ[？！]?$", "んでしまうぞ！")
        replace("んじゃうよ(?=！|$)", "んでしまうよ")
        replace("ってもんはねえのかよ[！？]*$", "がないのか？")
        replace("^意地でも", "何が何でも")
        replace("([らわかがさたなばま])せてやるぞ(?=！|$)", "$1せるぞ")
        replace("駄馬めが！+$", "役立たずの馬め！")
        // Past clause + quotative + named source + 聞く. The source
        // supplies the news, and is not necessarily the actor in the quote.
        replace("^([^「」。！？]{1,32}[ただ])って([ァ-ヺー]{2,10}(?:さん|君|くん|ちゃん)?)に聞い([たて])", "「$1」と$2から聞い$3")
        return s
    }

    /// Only match whole calls. An embedded expression can have a different sense.
    private static let calls: [String: String] = [
        "お父さん": "爸爸", "お母さん": "媽媽", "お兄さん": "哥哥", "お姉さん": "姊姊",
        "おいおい": "喂喂", "やめて": "住手", "やめろ": "住手", "やめろよ": "快住手",
        "放して": "放開我", "離して": "放開我", "この野郎": "你這混蛋",
        "無理だ": "不可能", "行け": "快走", "死んじゃうよ": "會死的", "死んじまうぜ": "會死的啊",
        "俺の勝手だ": "我愛怎樣就怎樣", "助けて": "救命", "待て": "站住",
        "逃げろ": "快逃", "危ない": "小心", "静かに": "安靜", "落ち着け": "冷靜點",
    ]
    private static let people = [
        "みんな": "大家", "皆": "大家", "彼ら": "他們", "あいつら": "那些傢伙", "彼": "他", "彼女": "她",
    ]

    private static func local(_ utterance: String) -> String? {
        let suffix = String(utterance.reversed().prefix { "！…？。".contains($0) }.reversed())
        let stem = String(utterance.dropLast(suffix.count))
        // Isolated kana followed by several sokuon and exclamation
        // marks signal an effort sound rather than a lexical assertion.
        if stem.range(of: #"^[だダたタやヤあア][ッっ]{2,}$"#,options:.regularExpression) != nil,
           suffix.hasPrefix("！") {return "啊"+suffix}
        if stem.range(of: #"^[ぶブぷプ][っッ][はハあア][ぁァー]*[っッ]?$"#,options:.regularExpression) != nil {
            return "噗哈"+suffix
        }
        if stem.range(of: #"^[オお][エえぇェ]+[ッっ]?$"#, options:.regularExpression) != nil { return "嘔"+suffix }
        if stem.range(of: "^う?え[ー〜～]+ん+$", options: .regularExpression) != nil { return "嗚嗚……" + suffix }
        if let r = stem.range(of: "^(?:パパ|ママ)[ー〜～]+$", options: .regularExpression) {
            return (stem[r].first == "パ" ? "爸爸" : "媽媽") + "——" + suffix
        }
        if stem.range(of: "^ひ[いぃ]{2,}[っつ]?$", options: .regularExpression) != nil {
            return "咿" + String(repeating: "呀", count: min(4, stem.count - 1)) + suffix
        }
        if stem.range(of: "^ひ[っつ]$", options: .regularExpression) != nil { return "咿！" + suffix }
        let pause = stem.prefix { $0 == "…" }
        let reply = String(stem.dropFirst(pause.count))
        if let gloss = ["うん": "嗯", "私": "我", "僕": "我", "俺": "我", "あなた": "你"][reply], !suffix.contains("？") {
            return pause + gloss + suffix
        }
        if stem.range(of: "^あの[ぉお]?[〜～ー]+$", options: .regularExpression) != nil { return "那個" + suffix }
        if ["バッカじゃねーの", "バカじゃねえの", "バカじゃないの"].contains(stem), suffix.contains("！") {
            return "是白痴嗎" + suffix
        }
        if ["マジ受ける", "マジウケる", "マジうける"].contains(stem) { return "笑死我了" + suffix }
        if ["何それ", "なにそれ"].contains(stem), suffix.contains("？") { return "那是什麼" + suffix }
        if ["いっそせいせいするわ", "いつそせいせいするわ", "いっそせいせいする"].contains(stem) { return "那樣倒還痛快" + suffix }
        if ["放っとけ", "放っとけよ", "ほっとけよ", "放っておけ"].contains(stem) { return "別管了" + suffix }
        if ["笑えねーよ", "笑えないよ", "笑えねえよ"].contains(stem) { return "一點都不好笑" + suffix }
        if ["どこがだよ", "どこがだ"].contains(stem) { return "哪裡啊" + suffix }
        if ["美人局か", "美人局かよ", "美人局なのか"].contains(stem) {
            return "是仙人跳啊" + suffix
        }
        if stem == "美人局" { return "仙人跳" + suffix }
        if ["おい", "おいっ", "おーい"].contains(stem) { return "喂" + suffix }
        if ["お…おい", "お…おいっ"].contains(stem) { return "喂…喂" + suffix }
        if ["目を背けるな", "目をそらすな", "目を逸らすな"].contains(stem) { return "別移開視線" + suffix }
        // Plain 結構です can also express approval. Only resolve an emphatic refusal.
        if !suffix.contains("？"), ["結構ですっ", "いえ結構です", "いえ、結構です", "いいえ結構です", "いいえ、結構です"].contains(stem) {
            return "不用了" + suffix
        }
        if stem.range(of: "^落ち(?:着|つ)け(?:よ|って)?$", options: .regularExpression) != nil {
            return "冷靜點" + suffix
        }
        if stem == "生々しい" && suffix.contains("…") { return "好真實" + suffix }
        if stem == "夢だ" { return "是夢" + suffix }
        if stem == "死んじまった" || stem == "死んでしまった" { return "死了" + suffix }
        if stem == "死んじまうぜ" && suffix == "？" { return "會死的啊！" }
        if let match = command.firstMatch(
            in: utterance, range: NSRange(utterance.startIndex..., in: utterance)),
            let range = Range(match.range(at: 1), in: utterance),
            let verb = ["行": "走", "聞": "聽", "書": "寫", "動": "動", "働": "工作"][String(utterance[range])]
        {
            return "叫你" + verb + "就" + verb + suffix
        }
        if stem == "やめ" && suffix.hasPrefix("…") { return "住手" + suffix }
        if suffix.hasPrefix("！") && !suffix.contains("？") {
            if stem == "行かねえか" { return "還不快走" + suffix }
            if ["うるせえ", "うるせぇ"].contains(stem) { return "閉嘴" + suffix }
        }
        // Keep the addressee distinct from the person being asked to stop.
        let causative = "をやめさせて"
        if stem.hasSuffix(causative), let object = people[String(stem.dropLast(causative.count))] {
            return "快阻止" + object + suffix
        }
        if stem.range(of: "^ブヒ{2,}[ンッ]+$", options: .regularExpression) != nil { return "嘶——" + suffix }
        if stem.range(of: "^ア?ー?(?:ハッ?){3,}$", options: .regularExpression) != nil {
            return String(repeating: "哈", count: stem.filter { $0 == "ハ" }.count) + suffix
        }
        if let term = calls[stem] { return term + suffix }
        if stem.count % 2 == 0 && stem.count >= 4 {
            let head = String(stem.prefix(stem.count / 2))
            if stem == head + head, let value = calls[head] { return value + "，" + value + suffix }
        }
        return nil
    }

    struct Plan {
        private var continuedQuestion = false
        private var repetitions = 0
        private var trailingSound = ""
        private let prefix: String
        private let source: String
        let input: String
        init(_ source: String, previous: String? = nil, afterEffect: Bool = false) {
            self.source = source
            var text = source.replacingOccurrences(
                of: "[・.]{2,}|・(?=[！？]*$)", with: "…", options: .regularExpression)
            // Supply a broken-off question word as context only. Its
            // translation already appears in the previous rectangle.
            if let previous, previous.range(of: #"(何故|なぜ|どうして)[―—…]+$"#, options: .regularExpression) != nil,
                text.range(of: #"だろう[？…]*$"#, options: .regularExpression) != nil,
                text.range(of: #"何故|なぜ|どうして|[「『]"#, options: .regularExpression) == nil {
                continuedQuestion = true
                text = "なぜ" + text
            }
            // A short unpunctuated action following a sound is often a
            // self-directed decision. Leave explicit questions untouched.
            if afterEffect {
                text = text.replacingOccurrences(
                    of: #"^(行|動|歩|働|急いで行)くか$"#, with: "さあ、$1こう", options: .regularExpression)
                    .replacingOccurrences(
                        of: #"^(帰|走|乗|戻|や)るか$"#, with: "さあ、$1ろう", options: .regularExpression)
            }
            text = text.replacingOccurrences(
                of: "^やめろよ(?=死ん)", with: "やめろよ！", options: .regularExpression)
            text = text.replacingOccurrences(
                of: "^お[：:](?=おいっ?[！？…]*$)", with: "お…", options: .regularExpression)
            // Treat a near-homograph as a repeated agency name only
            // when the previous bubble explicitly defines that name.
            if let previous, let end = text.firstIndex(where: { "！？…".contains($0) }) {
                let word = String(text[..<end])
                if word.hasSuffix("ブロ"), word.count >= 5 {
                    let name = String(word.dropLast(2))
                    if previous.contains(name + "プロってプロダクション") {
                        text = "「" + name + "」芸能事務所" + text[end...]
                    }
                }
            }
            // A quoted echo may have damaged vertical corner brackets.
            // Require an explicit refusal in the preceding bubble.
            if let previous, local(previous)?.hasPrefix("不用了") == true,
                text.range(of: "^[一「]結構です[「」][…？っ]+$", options: .regularExpression) != nil
            {
                prefix = "「不用了」…？"
                input = ""
                return
            }
            // A broken-off sound has no predicate to translate. Retain its
            // phonetic reading, including OCR confusion between っ and つ.
            if let fragment = Hesitation.fragment(text) {
                prefix = fragment
                input = ""
                return
            }
            if let laugh = text.range(of: "(?:プ[トー]?ッ?)?(?:クッ){3,}ク[ッツ]?[！…]*$", options: .regularExpression) {
                trailingSound = String(repeating: "呵", count: text[laugh].filter { $0 == "ク" }.count) + "…"
                text.removeSubrange(laugh)
            }
            if let sound = text.range(of: "(?<=…)(?:[ブプ]ク){2,}$", options: .regularExpression) {
                trailingSound = String(repeating: "咕嚕", count: text[sound].count / 2)
                text.removeSubrange(sound)
            }
            repetitions = Hesitation.consume(&text)
            var before = ""
            // Separate repeated gurgling from a following noun so the
            // model does not turn sound effects into a company or name.
            if let sound = text.range(of: "^(?:[ブプ]ク){2,}[ブプ]?(?=[一-龯]|[ァ-ヺ]{2}は)", options: .regularExpression)
            {
                before = String(repeating: "咕嚕", count: text[sound].count / 2) + "…"
                text.removeSubrange(sound)
            }
            // Only consume a call before a pause when the following text can
            // stand alone. An ellipsis may also be internal to a noun phrase.
            if let pause = text.firstIndex(of: "…"), pause != text.startIndex,
                text.index(after: pause) < text.endIndex,
                let value = local(String(text[...pause])),
                let next = local(String(text[text.index(after: pause)...]))
            {
                before = value + next
                text = ""
            }
            while !text.isEmpty {
                var end = text.firstIndex(where: { "！？。".contains($0) }) ?? text.endIndex
                while end < text.endIndex && "！？。".contains(text[end]) { end = text.index(after: end) }
                guard let value = local(String(text[..<end])) else { break }
                before += value
                text = String(text[end...]).trimmingCharacters(in: .whitespaces)
            }
            prefix = before
            input = prepare(CharacterNames.prepare(text))
        }
        func render(_ translation: String) -> String {
            let result = fluent(translation) + trailingSound
            guard repetitions > 0, let first = result.first, ("一"..."龯").contains(first),
                !result.hasPrefix(String(first) + "、" + String(first))
            else { return result }
            return String(repeating: String(first) + "、", count: repetitions) + result
        }
        private func fluent(_ translation: String) -> String {
            guard !input.isEmpty else { return prefix }
            var output = CharacterNames.restore(translation, for: source)
            if source.range(of: #"手(?:ぶら|ブラ)"#, options: .regularExpression) != nil,
                source.range(of: #"俺|僕|私|あたし|お前|君|あなた|彼|[一-龯]が"#, options: .regularExpression) == nil {
                output = output.replacingOccurrences(
                    of: #"(?<=因為)[我他她](?=什麼都沒帶|兩手空空)"#, with: "", options: .regularExpression)
            }
            if continuedQuestion {
                output = output.replacingOccurrences(
                    of: #"^(?:為什麼|怎麼會|為何)[，、 ]*"#, with: "", options: .regularExpression)
            }
            if input.contains("【尼特族】") {
                output = output.replacingOccurrences(of: "【尼特族】", with: "尼特族")
            }
            if input.hasPrefix("さあ、"), !source.hasPrefix("さあ"), input.hasSuffix("う") {
                output = output.replacingOccurrences(
                    of: #"^(?:來吧，|好吧，)?(?:我們|咱們)(?=.{1,6}吧[！。…]*$)"#, with: "", options: .regularExpression)
            }
            if source.range(of: #"^[一-龯ァ-ヺー]{1,6}だって…+？$"#, options: .regularExpression) != nil {
                output = output.replacingOccurrences(
                    of: #"^你說(.+?)了嗎…*？$"#, with: "你說$1…？", options: .regularExpression)
            }
            if source.range(of: "(?<!に)見合い(?![まそ])", options: .regularExpression) != nil,
                !source.contains("デート")
            {
                output = output.replacingOccurrences(
                    of: "約會|婚事介紹|見合", with: "相親", options: .regularExpression)
            }
            if source.contains("時計") {
                output = output.replacingOccurrences(of: "時計屋", with: "鐘錶店")
                    .replacingOccurrences(of: "時計", with: "鐘錶")
            }
            if source.range(of: "(?:ネジ|ねじ|螺子)巻き式", options: .regularExpression) != nil {
                output = output.replacingOccurrences(of: "【手動上發條式】", with: "手動上發條式")
            }
            if source.contains("先輩") { output = output.replacingOccurrences(of: "先輩", with: "前輩") }
            if source.range(of: "(?:^|[！？…])おい(?!し)", options: .regularExpression) != nil {
                output = output.replacingOccurrences(
                    of: "(^|[，。！？…])餵(?=[，。！？…])", with: "$1喂", options: .regularExpression)
            }
            if source.contains("ナゲット"), !source.contains("点心") {
                output = output.replacingOccurrences(
                    of: "雞肉塊|炸雞塊|炸肉排|點心|雞塊", with: "雞塊", options: .regularExpression)
            }
            // A change in another bubble can flip kinship terms in a batch.
            // Do not rewrite when both siblings occur, or inside quotations.
            guard !source.contains("「"), !source.contains("『") else { return prefix + output }
            if source.contains("姉さん") && !source.contains("妹") {
                output = output.replacingOccurrences(of: "妹妹", with: "姊姊").replacingOccurrences(
                    of: "姐姐", with: "姊姊")
            }
            if source.contains("兄さん") && !source.contains("弟") {
                output = output.replacingOccurrences(of: "弟弟", with: "哥哥")
            }
            if source.contains("成金") && !source.contains("金持ち") && !source.contains("富豪") {
                output = output.replacingOccurrences(
                    of: "富豪|有錢人|成金", with: "暴發戶", options: .regularExpression)
                if source.contains("感じの悪い成金") {
                    output = output.replacingOccurrences(of: "有錢的惡人", with: "令人討厭的暴發戶")
                }
            }
            if source.contains("同郷") {
                output = output.replacingOccurrences(
                    of: "出身地相似|來自同一故鄉|來自同一個地方|同樣出身於故鄉", with: "同鄉", options: .regularExpression)
            }
            if source.range(of: "^第[0-9０-９一二三四五六七八九十]+話", options: .regularExpression) != nil {
                output = output.replacingOccurrences(
                    of: "^第([0-9０-９一二三四五六七八九十]+)集", with: "第$1話", options: .regularExpression)
                if source.range(of: "話[ ◎・：]*ニート(?:と|の|$)", options: .regularExpression) != nil,
                    !source.contains("ニック")
                {
                    output = output.replacingOccurrences(
                        of: "尼克|尼特(?!族)|NEET|無業遊民", with: "尼特族", options: .regularExpression)
                }
            }
            if input.hasPrefix("どうせ") {
                output = output.replacingOccurrences(
                    of: "^(說不定|果然)", with: "反正", options: .regularExpression)
            }
            if source.contains("老いぼれ"), !source.contains("爺") {
                output = output.replacingOccurrences(of: "老頭", with: "老傢伙")
            }
            if input.contains("馬") {
                output = output.replacingOccurrences(
                    of: "([這那一])[只隻](?=(?:[^，。！？、\\s]{1,8}的)?[老小瘦白黑]?馬(?!車|路|上))", with: "$1匹",
                    options: .regularExpression)
            }
            return prefix + ImplicitSubject.render(ColloquialReference.render(output, source:source), source: source)
        }
    }
}
