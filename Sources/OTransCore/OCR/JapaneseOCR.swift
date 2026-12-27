import CoreML
import Vision

public enum JapaneseOCR {
    static func lines(in image: CGImage) throws -> [TextLine] {
        try Task.checkCancellation()
        func run(gpu: Bool?) throws -> [VNRecognizedTextObservation] {
            let request = VNRecognizeTextRequest()
            request.revision = VNRecognizeTextRequestRevision3
            request.recognitionLanguages = ["ja-JP"]
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            if image.height > 1600 { request.minimumTextHeight = 0.005 }
            // Let Vision select a working combination of devices for its stages.
            // Pin a device only on retry; forcing either one can fail in E5RT.
            if let gpu, let devices = try? request.supportedComputeStageDevices {
                for (stage, choices) in devices {
                    for device in choices {
                        switch device {
                        case .gpu where gpu, .cpu where !gpu: request.setComputeDevice(device, for: stage)
                        default: break
                        }
                    }
                }
            }
            try VNImageRequestHandler(cgImage: image).perform([request])
            return request.results ?? []
        }
        let results: [VNRecognizedTextObservation]
        do {
            results = try run(gpu: nil)
        } catch {
            try Task.checkCancellation()
            do {
                results = try run(gpu: true)
            } catch {
                try Task.checkCancellation()
                results = try run(gpu: false)
            }
        }
        return results.compactMap { observation in
            guard let best = observation.topCandidates(1).first, best.confidence >= 0.25 else { return nil }
            let text = best.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard text.range(of: "[ぁ-ヺ一-龯々ー]", options: .regularExpression) != nil else { return nil }
            let r = observation.boundingBox
            let w = CGFloat(image.width)
            let h = CGFloat(image.height)
            let box = CGRect(x: r.minX * w, y: (1 - r.maxY) * h, width: r.width * w, height: r.height * h)
            return TextLine(text: text, box: box, vertical: box.height > box.width * 1.4)
        }
    }

    // Re-run Vision on overlapping quadrants so very small text gets more input pixels.
    // Keep the original coordinate system and discard detections truncated by a tile boundary.
    static func detailLines(in image: CGImage) throws -> [TextLine] {
        let w = CGFloat(image.width)
        let h = CGFloat(image.height)
        guard max(w, h) >= 1050, min(w, h) >= 500 else { return [] }
        var lines = [TextLine]()
        for x in [0.0, 0.39] {
            for y in [0.0, 0.39] {
                try Task.checkCancellation()
                let crop = CGRect(x: x * w, y: y * h, width: w * 0.61, height: h * 0.61).integral
                    .intersection(CGRect(x: 0, y: 0, width: w, height: h))
                guard let tile = image.cropping(to: crop) else { continue }
                let scale = min(2, max(1, 1900 / max(crop.width, crop.height)))
                let width = Int(crop.width * scale)
                let height = Int(crop.height * scale)
                guard
                    let ctx = CGContext(
                        data: nil, width: width, height: height, bitsPerComponent: 8,
                        bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                else { continue }
                ctx.interpolationQuality = .high
                ctx.draw(tile, in: CGRect(x: 0, y: 0, width: width, height: height))
                guard let enlarged = ctx.makeImage() else { continue }
                for line in try Self.lines(in: enlarged) where line.text.count >= 2 {
                    let box = line.box.applying(
                        CGAffineTransform(
                            scaleX: crop.width / CGFloat(width), y: crop.height / CGFloat(height))
                    )
                    .offsetBy(dx: crop.minX, dy: crop.minY)
                    guard crop.insetBy(dx: 3, dy: 3).contains(box) else { continue }
                    lines.append(TextLine(text: line.text, box: box, vertical: line.vertical))
                }
            }
        }
        return lines
    }

    // Compare overlap along each axis separately: neighboring columns may overlap in height.
    static func reconcile(_ candidates: [TextLine], horizontalLines: [TextLine] = []) -> [TextLine] {
        // Distinct slanted horizontal rows from the same Vision pass have intersecting
        // axis-aligned boxes. Keep those rows, then deduplicate the supplementary passes.
        var accepted = horizontalLines.filter { !crossesColumns($0, candidates: candidates) }
        func score(_ line: TextLine) -> Double {
            let box = line.box
            let expected = max(box.width, box.height) / max(1, min(box.width, box.height))
            // Direct OCR boxes may include whitespace. Their aspect ratio can
            // coincidentally fit better than a column with individually cut glyphs.
            let alignment = line.glyphsAligned ? 0.65 : 0
            return Double(line.text.count) + alignment - 0.45 * abs(expected - Double(line.text.count))
        }
        for line in candidates.sorted(by: { score($0) > score($1) }) {
            let r = line.box
            guard
                !accepted.contains(where: { prior in
                    let q = prior.box
                    let overlap = r.intersection(q)
                    return overlap.width > min(r.width, q.width) * 0.52
                        && overlap.height > min(r.height, q.height) * 0.38
                })
            else { continue }
            accepted.append(line)
        }
        return accepted.map { line in
            // Prefer a repeated katakana supported by other passes over a broken stroke.
            if line.vertical, line.text.hasSuffix("ッ"),
                line.text.range(of: "^[ァ-ヺ]+$", options: .regularExpression) != nil,
                let other = candidates.first(where: { c in
                    c.vertical && c.box.intersection(line.box).width > line.box.width * 0.7
                        && c.box.intersection(line.box).height > line.box.height * 0.7
                        && c.text.count == line.text.count && c.text.last == line.text.last
                        && c.text.count >= 4
                        && c.text.first?.isNumber == true && Set(c.text.dropFirst().dropLast()).count == 1
                        && c.text.dropLast().last == line.text.dropLast().last
                })
            {
                return TextLine(
                    text: String(line.text.prefix(1)) + other.text.dropFirst(), box: line.box, vertical: true)
            }
            // Vision sometimes reports the last isolated character of a column as horizontal.
            guard !line.vertical, line.text.count == 1,
                accepted.contains(where: {
                    $0.vertical && abs($0.box.midX - line.box.midX) < $0.box.width * 0.55
                        && max($0.box.minY - line.box.maxY, line.box.minY - $0.box.maxY) < $0.box.width * 1.25
                })
            else { return line }
            return TextLine(text: line.text, box: line.box, vertical: true)
        }
    }

    public static func recognize(_ image: CGImage, scale: CGFloat = 1, knownNames: Set<String> = []) throws
        -> [Dialogue]
    {
        let area = ReadingArea(image: image, scale: scale)
        let direct = try lines(in: image)
        let vertical = try VerticalText.recognize(in: image)
        let detail = try detailLines(in: image)
        let primary = direct.filter(area.includes).map(area.cleanHeading)
        let horizontal = primary.filter { !$0.vertical && $0.text.count > 1 }
        let rest = primary.filter { $0.vertical || $0.text.count == 1 }
        let supplemental = try inspectShortRows(horizontal, image: image, area: area)
        // Use the regular grid only on unresolved rows. It can straighten
        // lettering over artwork, but is less accurate than individual cuts.
        let original = rest + (vertical + detail).filter(area.includes) + supplemental
        let provisional = reconcile(original, horizontalLines: horizontal)
        let unresolved = provisional.filter { !$0.vertical && $0.text.count >= 3 }
        let grids = try inspectShortRows(unresolved, image: image, area: area, gridOnly: true)
        let crossed = (horizontal + detail).filter {
            $0.text.first.map({ "！？".contains($0) }) == true && crossesColumns($0, candidates: original)
        }
        let candidates =
            original.filter { row in
                row.vertical
                    || (!crossesColumns(row, candidates: grids)
                        && !crossed.contains(where: { $0.box == row.box })
                        && !grids.contains {
                            $0.box.contains(CGPoint(x: row.box.midX, y: row.box.midY))
                                && row.text.filter(\.isLetter).count == 1
                                && row.text.first.map($0.text.contains) == true
                        })
            } + grids
        let retained = horizontal.filter { row in
            !(supplemental + grids).contains { c in
                c.box.contains(CGPoint(x: row.box.midX, y: row.box.midY))
                    && row.box.width <= c.box.width * 1.8
                    && row.text.filter(\.isLetter).count == 1 && row.text.first.map(c.text.contains) == true
            }
        }
        let lines = reconcile(candidates, horizontalLines: retained).filter { line in
            // Reject short numeric readings of artwork only when overlapping
            // passes disagree on both the digits and the following character.
            guard line.vertical,
                line.text.range(of: "^[0-9]{2,}[ぁ-ん一-龯]$", options: .regularExpression) != nil
            else { return true }
            return !candidates.contains { other in
                other.vertical && other.box.intersection(line.box).width > line.box.width * 0.75
                    && other.box.intersection(line.box).height > line.box.height * 0.75
                    && other.text.last != line.text.last && other.text.first?.isNumber == true
                    && other.text.filter(\.isNumber) != line.text.filter(\.isNumber)
            }
        }
        let corrected = try lines.map { try retryTiltedKana($0, in: image) }
        let expanded = try recoverColumns(corrected, in: image, area: area)
        let replies = try rereadReplies(
            refineVertical(expanded, area: area, image: image), image: image, area: area)
        let checked = try checkPrint(replies, in: image, area: area, known: knownNames)
        let groups = Layout.group(
            try recoverDense(checked, in: image, area: area),
            size: area.size,
            finishColumn: { area.restoreDetachedMark(area.restorePunctuation($0), rows: crossed) },
            divided: area.hasDivider)
        return try refineSmallPrint(groups, in: image, area: area)
    }
}
