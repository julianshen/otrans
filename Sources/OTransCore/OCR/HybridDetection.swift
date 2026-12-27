import Foundation

/// CTD owns the layout. The second detector can only propose local edits.
enum HybridDetection {
    typealias Hit = OgkaluDetector.Hit
    typealias Region = MangaOCR.Region
    struct Report {
        var triggered = false
        var failed = false
        var splits = 0
        var additions = 0
        var seconds = 0.0
    }

    static func staggered(_ lines: [MangaDetector.Component], in box: MangaRect) -> Bool {
        guard box.w * 3 >= box.h, lines.count >= 2 else { return false }
        let columns = lines.map(\.box).filter { $0.h >= box.h / 3 && $0.h > $0.w }
        guard let first = columns.map(\.y).min(), let last = columns.map(\.y).max() else { return false }
        return last - first >= max(5, box.h / 6)
    }

    static func confident(_ reading: MangaReading, minimum: Float) -> Bool {
        !reading.confidence.isEmpty &&
            reading.confidence.reduce(0, +) >= Float(reading.confidence.count) * minimum
    }

    // Adjacent balloons can have aligned tops and a high CTD score.
    // A wide empty gutter is a reason to ask for a second opinion only.
    static func hasGutter(_ b: MangaRect, page: MangaImage) -> Bool {
        guard b.w >= 52, b.w * 2 >= b.h else { return false }
        var start: Int?
        for x in b.x..<b.right {
            var ink = 0
            for y in b.y..<b.bottom where page.gray[y * page.width + x] < 170 {
                ink += 1
                if ink > b.h / 50 { break }
            }
            if ink > b.h / 50 {
                if let start, start - b.x >= b.w / 5, b.right - x >= b.w / 5,
                   x - start >= max(9, b.w / 7) { return true }
                start = x + 1
            }
        }
        return false
    }

    static func suspect(_ block: MangaDetector.Block, reading: MangaReading, page: MangaImage) -> Bool {
        let b = block.box
        guard block.vertical, min(b.w, b.h) >= 14, b.h >= 42, b.w*b.h < 300_000 else { return false }
        return block.staggered || (block.score ?? 0) < 0.60 ||
            (reading.text.count >= 3 && !confident(reading, minimum: 0.68)) || hasGutter(b, page: page)
    }

    struct Proposal {
        let text: CGRect
        let bubble: CGRect
    }

    static func proposals(_ hits: [Hit]) -> [Proposal] {
        let outlines = hits.filter { $0.label == 0 && $0.score >= 0.65 }
        return hits.compactMap { hit in
            let r = hit.box
            guard hit.label == 1, hit.score >= 0.70, min(r.width, r.height) >= 14,
                r.height >= 36, r.height >= r.width * 0.75, r.sceneArea < 250_000,
                let bubble = outlines.filter({
                    $0.box.intersection(r).sceneArea >= 0.84 * r.sceneArea
                }).min(by: { $0.box.sceneArea < $1.box.sceneArea })
            else { return nil }
            return Proposal(text: r, bubble: bubble.box)
        }
    }

    // A pair of text predictions alone can be furigana or a wrapped line.
    // Require distinct supporting balloons and coverage of the original block.
    static func split(_ parent: CGRect, candidates: [Proposal]) -> [CGRect]? {
        let pair = candidates.filter {
            parent.contains(CGPoint(x: $0.text.midX, y: $0.text.midY)) &&
                parent.intersection($0.text).sceneArea >= 0.45 * $0.text.sceneArea
        }
        guard pair.count == 2, pair[0].bubble.overlap(pair[1].bubble) < 0.35 else { return nil }
        let a = pair[0].text.intersection(parent), b = pair[1].text.intersection(parent)
        guard a.union(b).sceneArea >= parent.sceneArea * 0.72,
            min(a.sceneArea, b.sceneArea) >= parent.sceneArea * 0.14,
            a.intersection(b).sceneArea <= 0.06 * min(a.sceneArea, b.sceneArea)
        else { return nil }
        if abs(a.midX - b.midX) > 0.38 * parent.width {
            return a.midX > b.midX ? [a,b] : [b,a]
        }
        guard abs(a.midY - b.midY) > 0.38 * parent.height else { return nil }
        return a.midY < b.midY ? [a,b] : [b,a]
    }

    static func preserves(_ original: String, _ children: [String]) -> Bool {
        let old = original.filter(\.isLetter)
        let new = children.joined().filter(\.isLetter)
        guard old.count >= 3, new.count >= old.count, new.count <= old.count * 2 else { return false }
        // Longest common subsequence allows for a few repaired characters.
        var lengths = Array(repeating: 0, count: new.count + 1)
        for c in old {
            var prior = 0
            for (i, d) in new.enumerated() {
                let value = lengths[i + 1]
                lengths[i + 1] = c == d ? prior + 1 : max(value, lengths[i])
                prior = value
            }
        }
        return lengths[new.count] * 4 >= old.count * 3
    }

    static func review(
        regions: inout [Region], suspects: [MangaRect], blocks: [MangaDetector.Block],
        page: MangaImage, scale: CGFloat, predict: () throws -> [Hit],
        read: (MangaRect, Int) throws -> MangaReading
    ) throws -> Report {
        var report = Report()
        guard blocks.isEmpty || !suspects.isEmpty else { return report }
        try Task.checkCancellation()
        report.triggered = true
        let start = ProcessInfo.processInfo.systemUptime
        let size = CGSize(width: page.width, height: page.height)
        func region(_ rect: CGRect, confirm: Bool) throws -> Region? {
            try Task.checkCancellation()
            let box = MangaRect(x: Int(rect.minX), y: Int(rect.minY), w: Int(rect.width), h: Int(rect.height))
            guard page.visible(box) else { return nil }
            let result = try read(box, 1)
            guard result.text.filter(\.isLetter).count >= 2,
                confident(result, minimum: confirm ? 0.83 : 0.72) else { return nil }
            if confirm {
                let second = try read(box, max(3, min(box.w, box.h) / 9))
                guard second.text == result.text, confident(second, minimum: 0.75) else { return nil }
            }
            let row = Region(text: result.text, box: [box.x, box.y, box.w, box.h],
                             vertical: true, options: result.options)
            guard try !MangaOCR.dialogues([row], size: size, scale: scale).isEmpty else { return nil }
            return row
        }
        do {
            let candidates = proposals(try predict())
            var revised = regions
            var attempts = 0
            for b in suspects where attempts < 2 {
                guard let index = revised.firstIndex(where: {
                    !$0.effect && $0.vertical && $0.box == [b.x, b.y, b.w, b.h]
                }), let parts = split(b.rect, candidates: candidates),
                    !blocks.contains(where: { $0.box != b && b.rect.intersects($0.box.rect) })
                else { continue }
                attempts += 1
                let readings = try parts.compactMap { try region($0, confirm: false) }
                guard readings.count == 2, preserves(revised[index].text, readings.map(\.text)) else { continue }
                revised.replaceSubrange(index...index, with: readings)
                report.splits += 1
            }
            var occupied = blocks.map { $0.box.rect }
            attempts = 0
            for candidate in candidates where attempts < 2 {
                let r = candidate.text
                guard r.height >= r.width, r.minY > size.height * 0.05, r.maxY < size.height * 0.96,
                    !occupied.contains(where: { $0.intersects(r) || candidate.bubble.contains(
                        CGPoint(x: $0.midX, y: $0.midY)) })
                else { continue }
                attempts += 1
                guard let row = try region(r, confirm: true) else { continue }
                revised.append(row)
                occupied.append(r)
                report.additions += 1
            }
            try Task.checkCancellation()
            regions = revised
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            // Keep the complete CTD result if any auxiliary operation failed.
            report = Report(triggered: true, failed: true)
        }
        report.seconds = ProcessInfo.processInfo.systemUptime - start
        return report
    }
}
