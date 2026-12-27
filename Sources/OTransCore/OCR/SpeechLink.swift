import CoreML
import Foundation

/// MAGI's text-to-character head. Text and people are independent of the
/// segmentation network, so a link must agree with both sets of detections.
enum SpeechLink {
    struct Word {
        let box: CGRect
        let bubble: Int
        let person: Int?
    }

    static func detect(
        _ page: MangaImage, band: MangaRect, model: MLModel, objects: [MangaScene.Instance]
    ) throws -> [Word] {
        // Resample the same window band as Scene, directly to the fixed DETR grid.
        let input = try page.tensor(band, w: 800, h: 800, detector: true, sideOverride: 800)
        let p = input.dataPointer.assumingMemoryBound(to: Float.self)
        let means: [Float] = [0.485, 0.456, 0.406]
        let std: [Float] = [0.229, 0.224, 0.225]
        for c in 0..<3 {
            for i in (c * 640000)..<((c + 1) * 640000) { p[i] = (p[i] - means[c]) / std[c] }
        }
        let out = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["page": input]))
        let words = try out.tensor("words", [32, 8])
        let people = try out.tensor("people", [32, 8])
        let links = try out.tensor("links", [32, 32])
        func box(_ a: MLMultiArray, _ i: Int, _ kind: Int) -> CGRect? {
            let v = (0..<8).map { a[8 * i + $0].doubleValue }
            guard v.allSatisfy(\.isFinite), v[4 + kind] >= 0.35, v[4 + kind] == v[4...6].max() else {
                return nil
            }
            let r = CGRect(x: v[0] - v[2] / 2, y: v[1] - v[3] / 2, width: v[2], height: v[3])
                .applying(.init(scaleX: CGFloat(band.w), y: CGFloat(band.h)))
                .offsetBy(dx: CGFloat(band.x), dy: CGFloat(band.y)).intersection(band.rect)
            return r.isEmpty ? nil : r
        }
        let characters = (0..<32).compactMap { j in box(people, j, 0).map { (j, $0) } }
        // Filter duplicate queries and other panels before comparing affinities.
        // Keep unmatched people in the competition so a missing segmentation
        // cannot transfer the dialogue to a lower scoring bystander.
        func panel(_ r: CGRect) -> Int? {
            SpeechLink.panel(containing: r, objects: objects)
        }
        var result = [Word]()
        for i in 0..<32 {
            guard let r = box(words, i, 1),
                !result.contains(where: { $0.box.overlap(r) > 0.55 }),
                let bubble = unique(
                    objects.indices.filter { objects[$0].kind == .bubble }.map {
                        ($0, objects[$0].coverage(r, band: band))
                    }, minimum: 0.58, gap: 0.2)
            else { continue }
            var person: Int?
            if words[8 * i + 7].floatValue > 0.4, let frame = panel(r) {
                let local = characters.filter { panel($0.1) == frame }
                if let j = unique(
                    local.map { ($0.0, CGFloat(links[32 * i + $0.0].doubleValue)) },
                    minimum: 0.70, gap: 0.15),
                    let who = box(people, j, 0)
                {
                    person = unique(
                        objects.indices.filter {
                            objects[$0].kind == .character && panel(objects[$0].box) == frame
                        }.map { ($0, objects[$0].box.overlap(who)) }, minimum: 0.34, gap: 0.12)
                }
            }
            result.append(Word(box: r, bubble: bubble, person: person))
        }
        return result
    }

    // Panel masks may be hollow or exclude their foreground objects.
    // Reject ambiguous ownership where panels overlap or have inset panels.
    static func panel(containing rect: CGRect, objects: [MangaScene.Instance]) -> Int? {
        guard !rect.isEmpty else { return nil }
        let panels = objects.indices.filter { objects[$0].kind == .panel }
        return unique(
            panels.map { ($0, objects[$0].box.intersection(rect).sceneArea / rect.sceneArea) },
            minimum: 0.62, gap: 0.2)
    }

    static func unique(_ candidates: [(Int, CGFloat)], minimum: CGFloat, gap: CGFloat) -> Int? {
        let sorted = candidates.sorted { $0.1 > $1.1 }
        guard let best = sorted.first, best.1 >= minimum,
            sorted.count == 1 || best.1 - sorted[1].1 >= gap
        else { return nil }
        return best.0
    }
}

extension MangaScene {
    /// Accept two separately segmented bubbles only if two text queries
    /// fall inside the original OCR region and have a real gutter between them.
    func split(_ box: MangaRect) -> [MangaRect]? {
        let inside = words.filter { $0.box.intersection(box.rect).sceneArea >= 0.72 * $0.box.sceneArea }
            .sorted { $0.box.midY < $1.box.midY }
        guard inside.count == 2, inside[0].bubble != inside[1].bubble else { return nil }
        let top = inside[0].box
        let bottom = inside[1].box
        guard top.maxY + 4 < bottom.minY, min(top.height, bottom.height) >= 20,
            top.union(bottom).intersection(box.rect).sceneArea >= box.rect.sceneArea * 0.72
        else { return nil }
        let cut = Int((top.maxY + bottom.minY) / 2)
        guard cut - box.y >= 20, box.bottom - cut >= 20 else { return nil }
        return [
            MangaRect(x: box.x, y: box.y, w: box.w, h: cut - box.y),
            MangaRect(x: box.x, y: cut, w: box.w, h: box.bottom - cut),
        ]
    }

    func annotate(_ input: [Dialogue], size: CGSize) -> [Dialogue] {
        var result = input
        func panel(_ r: CGRect) -> Int? {
            SpeechLink.panel(containing: r, objects: objects)
        }
        for i in result.indices where !input[i].isSoundEffect {
            let r = input[i].box.applying(.init(scaleX: size.width, y: size.height))
            result[i].panelID = panel(r)
            let matches = words.filter { $0.box.overlap(r) > 0.32 }
            guard let w = matches.first, matches.allSatisfy({ $0.bubble == w.bubble }),
                objects[w.bubble].coverage(r, band: band) > 0.54
            else { continue }
            result[i].bubbleID = w.bubble
            if matches.allSatisfy({ $0.person == w.person }) { result[i].characterID = w.person }
            guard i > 0, let previous = result[i - 1].bubbleID,
                input[i].vertical == input[i - 1].vertical,
                !(input[i - 1].text + input[i].text).contains(where: { "「」『』".contains($0) })
            else { continue }
            let old = input[i].speakerCue
            if previous == w.bubble {
                if old == .unknown { result[i].speakerCue = .sharedBalloon }
                continue
            }
            // Distinct instances across panels could depict the very same person.
            guard let a = result[i - 1].characterID, let b = result[i].characterID,
                let samePanel = panel(w.box), panel(objects[previous].box) == samePanel,
                panel(objects[a].box) == samePanel, panel(objects[b].box) == samePanel
            else { continue }
            if old == .unknown { result[i].speakerCue = a == b ? .sameVoice : .differentVoice }
        }
        return result
    }
}
