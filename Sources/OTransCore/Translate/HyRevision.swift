import Foundation

/// A relationship is evidence for the prompt, not a reason to replace text.
/// Compare the actual Chinese that would be drawn, including name restoration.
struct HyRevision {
    private enum Defect: Hashable {
        case untranslated, question, negation, digits, person, name
    }

    private let source: String
    private let baseline: String
    private let speaker: Set<Character>
    private let defects: Set<Defect>
    var needsReview: Bool { !defects.isEmpty }

    private let required: Set<String>
    var hint: String? {
        var parts = [String]()
        if defects.contains(.negation), let polarity = HyPolarity(source) { parts.append(polarity.hint) }
        if defects.contains(.name) { parts.append("保留专名" + required.sorted().joined(separator: "、")) }
        return parts.isEmpty ? nil : parts.joined(separator: "，")
    }

    init(source: String, baseline: String, required: Set<String> = []) {
        self.required = required
        self.source = source
        self.baseline = baseline
        // Require an overt subject, not a name ending in 君 or a possessive.
        var person = Set<Character>()
        if Self.has(source, #"^(?:[…、ー]*)(?:私|わたし|あたし|僕|ぼく|俺|おれ)(?:たち|達|ら)?[はがも]"#) {
            person.insert("我")
        }
        if Self.has(source, #"^(?:[…、ー]*)(?:あなた|あんた|君|お前)(?:たち|達|ら)?[はがも]"#) {
            person.insert("你")
        }
        speaker = person
        var issues = Self.check(source, baseline, person)
        if !required.allSatisfy(baseline.contains) { issues.insert(.name) }
        defects = issues
    }

    private static func has(_ s: String, _ pattern: String) -> Bool {
        s.range(of: pattern, options: .regularExpression) != nil
    }

    private static func persons(_ text: String) -> String {
        text.replacingOccurrences(of: "妳", with: "你").replacingOccurrences(of: "您", with: "你")
            .filter { "我你他她".contains($0) }
    }

    private static func digits(_ text: String) -> [String] {
        text.precomposedStringWithCompatibilityMapping.split { !$0.isASCII || !$0.isNumber }.map(String.init)
    }

    // Normalize a written hour only when the source has a numeric hour too.
    // Don't treat an arbitrary 一 (or part of a larger numeral) as a digit.
    private static func matchesDigits(_ source: String, _ text: String) -> Bool {
        let expected = digits(source)
        if expected == digits(text) { return true }
        guard expected.count == 1,
            expected[0].count <= 2,
            has(source.precomposedStringWithCompatibilityMapping, #"[0-9]時(?!間)"#),
            let n = Int(expected[0]), (0...24).contains(n), digits(text).isEmpty
        else { return false }
        let numerals = Array("零一二三四五六七八九")
        let tens = n >= 20 ? "二十" : n >= 10 ? "十" : ""
        let written = tens + (n > 0 && n % 10 == 0 ? "" : String(numerals[n % 10]))
        let matches = text.matches(of: #/([零〇一二兩三四五六七八九十百千萬億]+)(?:點|時(?!間))/#)
        return matches.count == 1 && matches[0].1.replacingOccurrences(of: "兩", with: "二") == written
    }

    private static func negative(_ text: String) -> Bool {
        has(text, "[不沒無未別莫非勿否]")
    }

    private static func question(_ text: String) -> Bool {
        has(text, "[?？嗎呢]|怎麼|為何|為什麼|何時|哪裡|誰|幾個|多少")
    }

    private static func check(_ source: String, _ output: String, _ speaker: Set<Character>) -> Set<Defect> {
        var result = Set<Defect>()
        if has(output, "[ぁ-ヺ]") { result.insert(.untranslated) }
        if has(source, "[?？]") && !question(output) { result.insert(.question) }
        if HyPolarity(source)?.agrees(with: output) == false { result.insert(.negation) }
        if !digits(source).isEmpty && !matchesDigits(source, output) { result.insert(.digits) }
        if !speaker.isEmpty, persons(output).count == 1, speaker.isDisjoint(with: persons(output)) {
            result.insert(.person)
        }
        return result
    }

    func accepts(_ candidate: String, protectedNames: Set<String>) -> Bool {
        guard needsReview, candidate != baseline, Self.has(candidate, "[一-龯]"),
            Self.check(source, candidate, speaker).isEmpty,
            required.allSatisfy(candidate.contains),
            Self.matchesDigits(source, candidate),
            protectedNames.allSatisfy({ !baseline.contains($0) || candidate.contains($0) }),
            !Self.has(candidate, #"\[\d+\]|〖|〗|<｜|[\r\n]"#)
        else { return false }

        // Do not trade a visible correction for an unrelated change of polarity,
        // participant, or speech act. A neighboring slot cannot justify an edit.
        let oldPeople = Self.persons(baseline)
        let newPeople = Self.persons(candidate)
        if defects.contains(.person) {
            guard newPeople.count == 1, Set(newPeople) == speaker else { return false }
        } else if oldPeople != newPeople {
            return false
        }
        if !defects.contains(.negation), Self.negative(baseline) != Self.negative(candidate) { return false }
        if !defects.contains(.question), Self.question(baseline) != Self.question(candidate) { return false }
        let old = baseline.filter(\.isLetter)
        let new = candidate.filter(\.isLetter)
        guard new.count * 2 >= old.count, new.count <= max(5, old.count * 2) else { return false }
        // For longer lines require some shared vocabulary outside the pronouns.
        let content = Set(old).subtracting(Set("我你妳您他她的是了嗎呢啊"))
        if content.count >= 3, !defects.contains(.untranslated), content.isDisjoint(with: new),
            !(defects.contains(.name) && old.count <= 6) { return false }
        return true
    }
}
