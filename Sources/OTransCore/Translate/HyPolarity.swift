import Foundation

/// Identify the modality of the final predicate. Never insert a Chinese
/// negative mechanically: the same Japanese ending can express an obligation.
enum HyPolarity {
    case obligation, prohibition, optional, negative

    init?(_ source: String) {
        guard !Self.has(source, "[「」『』?？]") else { return nil }
        let end = source.trimmingCharacters(in: CharacterSet(charactersIn: "。！!…っ"))
        let s = String(end.split(whereSeparator: { "。！!".contains($0) }).last ?? "")
        if Self.has(s, "[てで]らん(?:ね[えー]+|ない)…*[よぞなわ]*$") {
            self = .negative
            return
        }
        let tail = "(?:んだ|のだ|んです|んだよ|です|だ|よね|よな|よ|ぞ|ぜ|わ|ね|な)?$"
        let duty = "(?:なければ|なくては|なくちゃ|なきゃ|ないと)(?:ならない|いけない|ならん|いかん|なりません|いけません)"
        if Self.has(s, duty + "(?:[一-龯]{1,5}(?:が(?:ある|いる)|だ)?)?" + tail) {
            self = .obligation
        } else if Self.has(s, "(?:なくても|ないでも)(?:いい|良い|かまわない|構わない)" + tail) {
            self = .optional
        } else if Self.has(s, "(?:ては|では|ちゃ|じゃ)(?:いけない|いけません|ならない|ならん|だめ|ダメ)" + tail) {
            self = .prohibition
        } else if !Self.has(
            s,
            "じゃない|ではない|なくな|ないと|わけ|訳では|しか|(?:なく|ないことも|ないものでも).*(?:ない|ません)$|(?:なら|いけ)ないことはない|なくはない|なくもない|ないわけ|(?:危|少|幼|汚|切|情け|くだら|仕方|しょうが|せわし|つまら)ない"
                + tail),
            Self.has(s, "(?:ない|なかった|ません|ませんでした)" + tail)
        {
            self = .negative
        } else {
            return nil
        }
    }

    var hint: String {
        switch self {
        case .obligation: return "末句表达必须做某事，不是禁止"
        case .prohibition: return "末句禁止做某事，不是要求去做"
        case .optional: return "末句表示不必做，仍可选择，不是禁止"
        case .negative: return "保留末句谓语的否定意义"
        }
    }

    private static func has(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }

    func agrees(with output: String) -> Bool {
        let last = String(output.split(whereSeparator: { "。！？!?".contains($0) }).last ?? "")
        let obligation = Self.has(last, "必須|務必|一定要|不得不|非.+不可|得要|非得|只好|需要|有必要|必得|必需")
        let optional = Self.has(last, "不必|不用|不需要|無需|無須|沒必要|沒有必要|不.+也(?:可以|行|沒關係)")
        let forbidden = Self.has(last, "不可(?!能)|不能|不准|不應|不可以|不許|不得(?!不)|(?<!特)別(?!人|的)|禁止|切勿|不要|不該")
        switch self {
        case .obligation:
            return !optional && (obligation || Self.has(last, "(?:^|[，我你他她們都還就也])(?:要|得)(?!到|求|緊)"))
                && (!forbidden || Self.has(last, "非.+不可"))
                && !Self.has(last, "不(?:是|一定|必須|需要)|沒必要|(?:必須|務必|要|需要|一定得)不|不必|不用")
        case .optional: return optional && !forbidden
        case .prohibition: return forbidden && !optional && !Self.has(last, "不得不|非.+不可|不是不能")
        case .negative:
            return !Self.has(last, "不得不|非.+不可|不是不|沒有不|不能不")
                && Self.has(last, "不|沒|無|未(?!來)|(?<!特)別(?!人|的)|勿|莫(?!名)|休想|拒絕")
        }
    }
}
