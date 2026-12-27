import Foundation

/// A second pass outside the detector boxes, including pages with dialogue.
enum MangaEffects {
    static func uncertain(_ reading: MangaReading) -> Bool {
        (reading.confidence.first ?? 1) < 0.25
            && reading.text.range(of: #"^[ぁ-ヺ][!！ー.]{2,}$"#, options: .regularExpression) != nil
    }

    // Do not discard a short shout merely because the model is uncertain.
    // A continuous vertical stroke spanning multiple cells is additional
    // evidence of stretched lettering, rather than two exclamation points.
    static func stretched(_ r: MangaRect, in page: MangaImage) -> Bool {
        guard r.h > r.w, r.w >= 12 else { return false }
        let ink = (r.y..<r.bottom).flatMap { y in
            page.gray[(y * page.width + r.x)..<(y * page.width + r.right)].map { $0 < 110 ? Float(1) : 0 }
        }
        let parts = MangaDetector.components(
            ink, stride: r.w, in: MangaRect(x: 0, y: 0, w: r.w, h: r.h), threshold: 0.5)
        return parts.contains {
            let b = $0.box
            return b.x > 0 && b.right < r.w && b.h > r.h / 2 && b.h > 5 * b.w && b.w >= 2
        }
    }

    static func repeated(_ reading: MangaReading, among groups: [Dialogue]) -> String? {
        guard reading.text.range(of: #"^[ァ-ヺ][!！ー.]+$"#, options: .regularExpression) != nil,
            let first = reading.text.first
        else { return nil }
        let sound = String(first) + "ー"
        return groups.contains { $0.isSoundEffect && $0.text == sound } ? sound : nil
    }

    struct Candidates {
        var echoes = [DisplayLettering.Echo]()
        var tiny = [MangaRect]()
        var posters = [DisplayLettering.Poster]()
        var rows = [TextLine]()
        var separate = [MangaRect]()
        var joined = [MangaRect]()
    }

    /// A pair of written sounds can share a long connecting stroke. Require
    /// two dense lobes with a sustained thin bridge between them.
    static func linked(_ r: MangaRect, in page: MangaImage) -> Bool {
        guard r.h >= r.w * 2, r.h <= r.w * 4, r.w >= 16 else { return false }
        var widths = [Int]()
        for y in r.y..<r.bottom {
            let start = y * page.width + r.x
            widths.append(page.gray[start..<(start + r.w)].filter { $0 < 110 }.count)
        }
        let dense = max(1, r.w / 4)
        let thin = max(2, r.w / 8)
        let first = widths[..<(r.h * 2 / 5)]
        let last = widths[(r.h * 3 / 5)...]
        guard first.filter({ $0 >= dense }).count >= r.h / 12,
            last.filter({ $0 >= dense }).count >= r.h / 12
        else { return false }
        var run = 0
        for n in widths[(r.h / 3)..<(r.h * 2 / 3)] {
            run = n > 0 && n <= thin ? run + 1 : 0
            if run >= max(4, r.h / 16) { return true }
        }
        return false
    }

    static func joinedSound(_ trials: [MangaReading], among groups: [Dialogue]) -> String? {
        // When the isolated second glyph is abbreviated, require corroboration
        // of both its consonant and its ending. Never infer from shape alone.
        let sounds = Set(
            groups.filter(\.isSoundEffect).map(\.text).filter { $0.count == 2 && $0.last == "ー" })
        let endings = trials.filter { $0.text.hasSuffix("ッ") || $0.text.hasSuffix("っ") }
        guard endings.count >= 2 else { return nil }
        let matches = Set(
            endings.compactMap { read -> String? in
                let core = read.text.drop(while: { $0 == "ー" })
                guard core.count == 2, let first = core.first, read.confidence.count == read.text.count,
                    read.confidence[read.confidence.count - 2] >= 0.3,
                    (read.confidence.last ?? 0) >= 0.5
                else { return nil }
                let base = String(first) + "ー"
                return sounds.contains(base) ? base + String(first) + "ッ" : nil
            })
        return matches.count == 1 ? matches.first : nil
    }

    static func scan(_ page: MangaImage, excluding boxes: [MangaRect]) throws -> Candidates {
        var found = Candidates()
        // Bound work on large displays. The detector's line map often has
        // no activation at all over slanted, disconnected sound effects.
        let w = page.width
        let h = page.height
        guard w * h <= 5_000_000 else { return found }
        try Task.checkCancellation()
        let ink = page.gray.map { $0 < 110 ? Float(1) : 0 }
        let parts = MangaDetector.components(
            ink, stride: w, in: MangaRect(x: 0, y: 0, w: w, h: h), threshold: 0.5)
        let unit = max(16, min(w, h) / 50)
        found.echoes = DisplayLettering.candidates(parts, page: page, unit: unit)
        found.tiny = SmallLettering.trails(parts, page: page, unit: unit, excluding: boxes)
        found.posters = DisplayLettering.posters(parts, unit: unit)
        found.rows = DisplayLettering.rows(parts, unit: unit)
        let strokes = parts.filter {
            let r = $0.box
            return r.y > h / 10 && r.bottom < h - h / 14 && r.x > w / 20 && r.right < w - w / 20
                && (unit...unit * 9).contains(r.h) && r.w <= unit * 5
                && $0.count * 5 >= r.w * r.h && $0.count * 4 <= 3 * r.w * r.h
        }
        guard strokes.count <= 400 else { return found }
        let shapes = strokes.map(\.box)
        func available(_ box: MangaRect) -> Bool {
            let overlap: (MangaRect) -> Bool = {
                box.x < $0.right && box.right > $0.x && box.y < $0.bottom && box.bottom > $0.y
            }
            return !boxes.contains(where: overlap) && !found.separate.contains(where: overlap)
        }
        for a in shapes where a.w >= unit && a.w * 2 >= a.h && a.w <= 2 * a.h {
            for b in shapes where b.y > a.y {
                // A descending pair of large glyphs or a glyph followed
                // by a narrow vertical extension. Exclude regular body type.
                let gap = max(b.x - a.right, a.x - b.right)
                let pair =
                    a.h >= 2 * unit && b.w >= unit && b.w * 2 >= b.h
                    && b.h * 2 >= a.h && b.h <= a.h * 2 && abs(gap) <= a.w / 3
                    && b.y - a.y < a.h && b.y - a.y >= a.h / 4
                let bar =
                    3 * b.w <= b.h && b.w >= 3 && b.h * 2 >= a.h && b.h <= 2 * a.h
                    && b.y >= a.bottom && b.y - a.bottom <= a.h / 2
                    && b.x >= a.x && b.x <= a.right && b.right <= a.right + a.w / 3
                guard pair || bar else { continue }
                let top = bar ? a.h / 3 : 0
                let x = min(a.x, b.x)
                let box = MangaRect(
                    x: x, y: a.y - top, w: max(b.right, a.right) - x,
                    h: max(a.bottom, b.bottom) - a.y + 2 * top
                )
                .clipped(to: w, h, margin: max(2, a.w / 12))
                if found.separate.count < 6 && available(box) { found.separate.append(box) }
            }
        }
        for r in shapes where r.w >= unit && r.h >= unit * 3 && available(r) {
            if linked(r, in: page) { found.joined.append(r) }
            if found.joined.count == 3 { break }
        }
        return found
    }

    // Two short vertical columns are sometimes collapsed into a three
    // syllable string. Require a near-square patch and independent reads.
    static func repetition(_ raw: String, box: MangaRect, read: (MangaRect) throws -> MangaReading) rethrows
        -> String?
    {
        guard box.w >= 16, box.h * 4 >= box.w * 3, box.h * 3 <= box.w * 4,
            raw.range(of: #"^([ァ-ヺ])\1[ァ-ヺ]$"#, options: .regularExpression) != nil
        else { return nil }
        let word = String(raw.suffix(2))
        guard SoundEffect.gloss(word + word) != nil else { return nil }
        for x in [box.x, box.x + box.w / 2] {
            let col = MangaRect(x: x, y: box.y, w: box.w / 2, h: box.h)
            let reading = try read(col)
            guard reading.text == word, reading.confidence.count == 2,
                reading.confidence.allSatisfy({ $0 >= 0.70 })
            else { return nil }
        }
        return word + word
    }

    static func confirmed(_ readings: [MangaReading]) -> String? {
        guard readings.count == 2 else { return nil }
        let words = readings.map { $0.text.trimmingCharacters(in: CharacterSet(charactersIn: ".!")) }
        guard words[0] == words[1],
            words[0].range(of: #"^[ァ-ヺ][ァ-ヺー]{1,3}$"#, options: .regularExpression) != nil,
            readings.allSatisfy({
                $0.confidence.count >= words[0].count
                    && $0.confidence.prefix(words[0].count).allSatisfy { $0 > 0.5 }
            }),
            readings.contains(where: { ($0.confidence.first ?? 0) > 0.6 })
        else { return nil }
        return words[0]
    }
}
