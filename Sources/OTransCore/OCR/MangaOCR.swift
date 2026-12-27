import CoreML
import Foundation

public enum OCREngine: String, Codable, CaseIterable {
    case manga, mangaHybrid, mangaScene, vision
    public static var defaultEngine: Self { MangaOCR.installed ? .manga : .vision }
    public var available: Bool {
        switch self {
        case .vision: return true
        case .manga: return MangaOCR.installed
        case .mangaHybrid: return MangaOCR.installed && OgkaluDetector.installed
        case .mangaScene: return MangaOCR.installed && MangaOCR.sceneInstalled
        }
    }

    public var resolved: Self { available ? self : Self.defaultEngine }

    public var title: String {
        if self == .mangaHybrid { return "Manga 混合" }
        return self == .vision ? "Apple Vision" : self == .mangaScene ? "Manga + 氣泡" : "Manga OCR"
    }

    public func recognize(_ image: CGImage, scale: CGFloat = 1, knownNames: Set<String> = [])
        async throws
        -> [Dialogue]
    {
        try Task.checkCancellation()
        switch self {
        case .vision: return try JapaneseOCR.recognize(image, scale: scale, knownNames: knownNames)
        case .manga, .mangaScene, .mangaHybrid:
            return try await MangaOCR.shared.recognize(
                image, scale: scale, scene: self == .mangaScene, hybrid: self == .mangaHybrid,
                knownNames: knownNames)
        }
    }
}

public enum MangaError: LocalizedError {
    case missing, offline, badResponse
    public var errorDescription: String? {
        switch self {
        case .missing: return "找不到 Manga OCR 的 Core ML 模型。請參考 README 安裝模型，或改選 Apple Vision。"
        case .offline: return "無法載入本機 Core ML 模型。請在設定重新測試，或改選 Apple Vision。"
        case .badResponse: return "Core ML 模型輸出格式或文字框異常。"
        }
    }
}

/// The actor owns a single set of native models across page turns.
public actor MangaOCR {
    public static let shared = MangaOCR()
    private static let root = LocalModels.directory("MangaOCR")
    private static func contains(_ models: [String]) -> Bool {
        models.allSatisfy {
            FileManager.default.isReadableFile(atPath: root.appendingPathComponent($0 + ".mlmodelc/coremldata.bin").path)
        }
    }
    public static var installed: Bool {
        contains(["Detector", "Encoder", "Step"]) &&
            FileManager.default.isReadableFile(atPath: root.appendingPathComponent("vocab.txt").path)
    }
    public static var sceneInstalled: Bool { contains(["Scene", "Link"]) }

    struct Region {
        let text: String
        let box: [Int]
        let vertical: Bool
        var effect = false
        var options: [GlyphOption] = []
        var clause: String?
    }

    private struct Models {
        let detector: MangaDetector
        let decoder: MangaDecoder
        init(root: URL) throws {
            func load(_ name: String, _ units: MLComputeUnits) throws -> MLModel {
                let config = MLModelConfiguration()
                config.computeUnits = units
                return try MLModel(
                    contentsOf: root.appendingPathComponent(name + ".mlmodelc"), configuration: config)
            }
            let vocab = try String(contentsOf: root.appendingPathComponent("vocab.txt"), encoding: .utf8)
                .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            guard vocab.count >= 6144,
                Array(vocab.prefix(5)) == ["[PAD]", "[UNK]", "[CLS]", "[SEP]", "[MASK]"]
            else { throw MangaError.offline }
            detector = MangaDetector(model: try load("Detector", .cpuAndGPU))
            decoder = MangaDecoder(
                encoder: try load("Encoder", .cpuAndGPU), step: try load("Step", .cpuOnly), vocab: vocab)
        }
    }
    private var models: Models?
    private var paddle: PaddleSmall?
    private var auxiliary: OgkaluDetector?
    private func auxiliaryDetector() throws -> OgkaluDetector {
        if let auxiliary { return auxiliary }
        let result = try OgkaluDetector()
        auxiliary = result
        return result
    }

    private func secondRead(_ line: MangaReading, cells: PaddleSmall.Cells, page: MangaImage) throws -> MangaReading {
        if paddle == nil { paddle = try PaddleSmall(root: Self.root) }
        guard let paddle else { return line }
        let first = try paddle.read(page, cells: cells)
        guard first.text != line.text, first.text.count == cells.starts.count ||
            (first.text.count == cells.starts.count-1 && line.text.last?.isPunctuation == true)
        else { return line }
        let second = try paddle.read(page, cells: cells, alternate: true)
        return ColumnConsensus.revise(line, cells: cells.starts.count, first: first, second: second)
    }
    private func loaded() throws -> Models {
        if let models { return models }
        guard Self.installed else { throw MangaError.missing }
        let result = try Models(root: Self.root)
        models = result
        return result
    }
    private var visual: (MLModel, MLModel)?
    private func visualModels() throws -> (MLModel, MLModel) {
        if let visual { return visual }
        let config = MLModelConfiguration()
        // Cached GPU plans for the DETR graph can fail on a subsequent launch.
        func load(_ name: String) throws -> MLModel {
            config.computeUnits = name == "Link" ? .cpuOnly : .cpuAndGPU
            let url = Self.root.appendingPathComponent(name + ".mlmodelc")
            guard FileManager.default.isReadableFile(atPath: url.path) else { throw MangaError.missing }
            return try MLModel(contentsOf: url, configuration: config)
        }
        let pair = try (load("Scene"), load("Link"))
        visual = pair
        return pair
    }
    public func stop() {
        models = nil
        visual = nil
        paddle = nil
        auxiliary = nil
    }
    public func verify(scene: Bool = false, hybrid: Bool = false) throws {
        _ = try loaded()
        if scene { _ = try visualModels() }
        if hybrid { _ = try auxiliaryDetector() }
    }

    // A/B tests may replace only the proposals. All OCR and recovery passes stay identical.
    func recognize(
        _ image: CGImage, scale: CGFloat, scene: Bool = false, hybrid: Bool = false,
        knownNames: Set<String> = [], audit: ((HybridDetection.Report) -> Void)? = nil,
        detect: ((MangaImage, MangaDetector) throws -> [MangaDetector.Block])? = nil
    ) async throws
        -> [Dialogue]
    {
        try Task.checkCancellation()
        let engine = try loaded()
        let page = try MangaImage(image)
        let blocks = try detect?(page, engine.detector) ?? engine.detector.detect(page)
        let layout: MangaScene?
        if scene {
            let pair = try visualModels()
            layout = try MangaScene.detect(page, scene: pair.0, link: pair.1)
        } else {
            visual = nil
            layout = nil
        }
        if !hybrid { auxiliary = nil }
        var regions = [Region]()
        var suspects = [MangaRect]()
        var retries = 0
        var uncertainEffects = [MangaRect]()
        var subtitleChecks = 0
        var splitChecks = 0
        var clauseChecks = 0
        var denseBudget = 64
        var reviewBudget = 24
        let proposal = FragmentedColumns.find(blocks, page: page)
        var merged = Set<Int>()
        for (i, block) in blocks.enumerated() {
            if merged.contains(i) { continue }
            if i % 8 == 0 { retries = 0 }
            let r = block.box
            let repair = proposal?.indices.min() == i ? proposal : nil
            let area = repair?.box ?? r
            if block.vertical, denseBudget >= 7, let grid = repair?.grid ?? DenseColumns.grid(in: area, page: page),
                grid.centers.count <= denseBudget
            {
                denseBudget -= grid.centers.count
                if let parts = try DenseColumns.recover(area, page: page, grid: grid, review: { line, cells in
                    guard reviewBudget > 0 else { return line }
                    reviewBudget -= 1
                    do {
                        return try self.secondRead(line, cells: cells, page: page)
                    } catch {
                        try Task.checkCancellation()
                        // The optional recognizer must never discard a readable page.
                        reviewBudget = 0
                        return line
                    }
                }, read: { strip in
                    let full = MangaRect(x: 0, y: 0, w: strip.width, h: strip.height)
                    return try engine.decoder.read(strip, box: full, margin: 0)
                }) {
                    if let repair { merged = repair.indices }
                    regions += parts
                    continue
                }
            }
            if block.vertical, splitChecks < 4,
                let parts = layout?.split(r) ?? BalloonBoundary.split(r, in: page)
            {
                splitChecks += 1
                let reads = try parts.map { part in
                    try engine.decoder.read(page, box: part, margin: max(1, min(part.w, part.h) / 20))
                }
                if reads.allSatisfy({ read in
                    read.text.filter(\.isLetter).count >= 2 && !read.confidence.isEmpty
                        && read.confidence.reduce(0, +) >= Float(read.confidence.count) * 0.58
                }) {
                    for (part, read) in zip(parts, reads) {
                        regions.append(
                            Region(
                                text: read.text, box: [part.x, part.y, part.w, part.h], vertical: true,
                                options: read.options))
                    }
                    continue
                }
            }
            let pad = max(2, Int((Double(min(r.w, r.h)) * 0.06).rounded(.toNearestOrEven)))
            let initial = try autoreleasepool { try engine.decoder.read(page, box: r, margin: pad) }
            if hybrid, HybridDetection.suspect(block, reading: initial, page: page) { suspects.append(r) }
            if initial.hasPunctuationHypothesis, CandidateContext.onlyDots(r, page: page) { continue }
            if retries < 4,
                let repeated = try MangaEffects.repetition(
                    initial.text, box: r,
                    read: { column in
                        try engine.decoder.read(page, box: column, margin: max(2, column.w / 5))
                    })
            {
                retries += 1
                regions.append(
                    Region(text: repeated, box: [r.x, r.y, r.w, r.h], vertical: true, effect: true))
                continue
            }
            var text = initial.text
            if !block.vertical, subtitleChecks < 3, r.w > r.h, initial.text.count >= 5 {
                subtitleChecks += 1
                if let better = try SubtitleInk.recover(
                    initial, box: r, page: page, decoder: engine.decoder)
                {
                    regions.append(Region(text: better, box: [r.x, r.y, r.w, r.h], vertical: false))
                    continue
                }
            }
            if retries < 4,
                let corrected = try SmallLettering.deskew(
                    r, in: page, image: image, initial: initial, decoder: engine.decoder)
            {
                retries += 1
                regions.append(
                    Region(text: corrected, box: [r.x, r.y, r.w, r.h], vertical: block.vertical))
                continue
            }
            if MangaEffects.uncertain(initial), retries < 4, MangaEffects.stretched(r, in: page) {
                retries += 1
                let tight = try autoreleasepool { try engine.decoder.read(page, box: r, margin: 0) }
                if tight.text.first != text.first {
                    uncertainEffects.append(r)
                    continue
                }
            }
            if let index = initial.weak, retries < 4 {
                let margins =
                    index == 0
                    ? [0, Int((Double(pad) / 2).rounded(.toNearestOrEven))]
                    : [Int((Double(pad) * 1.75).rounded(.toNearestOrEven)), 2 * pad]
                if margins[0] != margins[1] {
                    retries += 1
                    let trials = try margins.map { margin in
                        try autoreleasepool { try engine.decoder.read(page, box: r, margin: margin) }
                    }
                    text = initial.corrected(trials)
                }
            }
            var clause: String?
            if block.vertical, clauseChecks < 2, text.count >= 9,
                let left = CandidateContext.leftRun(r, page: page)
            {
                clauseChecks += 1
                let read = try engine.decoder.read(page, box: left, margin: max(1, left.w / 10))
                let suffix = read.text.trimmingCharacters(in: .punctuationCharacters)
                let whole = text.trimmingCharacters(in: .punctuationCharacters)
                if suffix.count >= 3, whole.hasSuffix(suffix), whole.count >= suffix.count + 4,
                    let end = whole.dropLast(suffix.count).last, "よわねだすたかぜぞ".contains(end),
                    read.confidence.min() ?? 0 > 0.45
                {
                    clause = suffix
                }
            }
            regions.append(
                Region(
                    text: text, box: [r.x, r.y, r.w, r.h], vertical: block.vertical,
                    options: text == initial.text ? initial.options : [], clause: clause))
        }
        try Task.checkCancellation()
        let size = CGSize(width: image.width, height: image.height)
        if hybrid {
            let report = try HybridDetection.review(
                regions: &regions, suspects: suspects, blocks: blocks, page: page, scale: scale,
                predict: { try self.auxiliaryDetector().predict(page) },
                read: { try engine.decoder.read(page, box: $0, margin: $1) })
            audit?(report)
        }
        regions = CandidateContext.resolve(regions, knownNames: knownNames)
        var groups = try Self.dialogues(regions, size: size, scale: scale)
        let supplemental = try MangaEffects.scan(page, excluding: blocks.map(\.box))
        let mixed = !groups.isEmpty && uncertainEffects.isEmpty
        func appendEffect(_ text: String, in r: MangaRect) throws {
            let region = Region(text: text, box: [r.x, r.y, r.w, r.h], vertical: r.h > r.w)
            if var effect = try Self.dialogues([region], size: size, scale: scale).first {
                effect.isSoundEffect = true
                groups.append(effect)
            }
        }
        for r in supplemental.separate.prefix(mixed ? 3 : 6) {
            let padding = r.h > 2 * r.w ? max(2, r.w / 9) : max(1, min(r.w, r.h) / 40)
            let reads = try [padding, padding + max(2, padding / 2)].map { margin in
                try autoreleasepool { try engine.decoder.read(page, box: r, margin: margin) }
            }
            guard let text = MangaEffects.confirmed(reads) else { continue }
            if !mixed || SoundEffect.gloss(text) != nil { try appendEffect(text, in: r) }
        }
        // An unstable short reading can be restored only if a wider
        // crop independently matches an elongated sound on this page.
        if groups.contains(where: { $0.isSoundEffect && $0.text.hasSuffix("ー") }) {
            for r in supplemental.joined {
                // Include detached marks just outside the connected component.
                let tail = MangaRect(
                    x: r.x + r.w / 4, y: r.y + r.h / 2,
                    w: r.w * 7 / 8, h: r.h - r.h / 2 + 1
                ).clipped(to: page.width, page.height)
                let trials = try [r.w / 10, r.w / 5, (r.w + 2) / 3].map { margin in
                    try autoreleasepool { try engine.decoder.read(page, box: tail, margin: margin) }
                }
                if let text = MangaEffects.joinedSound(trials, among: groups) {
                    try appendEffect(text, in: r.clipped(to: page.width, page.height, margin: r.w / 10))
                }
            }
            for r in uncertainEffects.prefix(4) {
                let wide = try engine.decoder.read(page, box: r, margin: Int((Double(r.w) / 5).rounded()))
                guard let text = MangaEffects.repeated(wide, among: groups) else { continue }
                try appendEffect(text, in: r)
            }
        }
        let detectedCount = groups.count
        for r in supplemental.tiny {
            let pos = CGRect(x: r.x, y: r.y, width: r.w, height: r.h).applying(
                .init(scaleX: 1 / size.width, y: 1 / size.height))
            guard !groups.contains(where: { $0.box.intersects(pos) }) else { continue }
            let margin = max(2, r.h / 6)
            let first = try engine.decoder.read(page, box: r, margin: margin)
            guard SoundEffect.gloss(first.text) != nil else { continue }
            let second = try engine.decoder.read(page, box: r, margin: margin * 2)
            if let text = SmallLettering.trusted(first, second) { try appendEffect(text, in: r) }
        }
        for pair in supplemental.posters.prefix(2) {
            let b = pair.bounds
            let pos = b.applying(.init(scaleX: 1 / size.width, y: 1 / size.height))
            guard !groups.contains(where: { $0.box.intersects(pos) }),
                let word = try DisplayLettering.poster(pair, page: page, decoder: engine.decoder)
            else { continue }
            let region = Region(
                text: word, box: [Int(b.minX), Int(b.minY), Int(b.width), Int(b.height)], vertical: true)
            groups += try Self.dialogues([region], size: size, scale: scale)
        }
        for echo in supplemental.echoes {
            let r = echo.box
            let pos = CGRect(x: r.x, y: r.y, width: r.w, height: r.h)
                .applying(.init(scaleX: 1 / size.width, y: 1 / size.height))
            guard !groups.contains(where: { $0.box.intersects(pos) }),
                let text = try DisplayLettering.read(echo, page: page, decoder: engine.decoder)
            else { continue }
            try appendEffect(text, in: r)
        }
        if detectedCount == 0
            || (detectedCount <= 4
                && (!supplemental.separate.isEmpty
                    || groups.contains { !$0.vertical && $0.box.width > 0.1 }))
        {
            var proposals = try await SupplementalDetection.shared.proposals(
                in: image, details: !groups.isEmpty)
            try Task.checkCancellation()
            if !groups.isEmpty {
                let columns = (try? VerticalText.columns(in: image)) ?? []
                proposals += MangaSupplement.joinedColumns(columns.map(\.box))
                proposals += supplemental.rows
            }
            try Task.checkCancellation()
            groups = try MangaSupplement.recover(
                proposals: proposals,
                groups, image: image, page: page, scale: scale, decoder: engine.decoder)
        }
        if let layout {
            // Recover unclaimed dialogue only when both detectors agree on the
            // location and two independent decodes agree on the reading.
            var attempts = 0
            for word in layout.words {
                if attempts == 3 { break }
                let r = word.box.integral
                guard min(r.width, r.height) >= 12, r.sceneArea >= 700,
                    !groups.contains(where: {
                        let covered = $0.box.applying(.init(scaleX: size.width, y: size.height))
                        return r.intersection(covered).sceneArea > 0.12 * min(r.sceneArea, covered.sceneArea)
                    })
                else { continue }
                try Task.checkCancellation()
                attempts += 1
                let box = MangaRect(x: Int(r.minX), y: Int(r.minY), w: Int(r.width), h: Int(r.height))
                let first = try engine.decoder.read(page, box: box, margin: 1)
                guard first.text.filter(\.isLetter).count >= 2, !first.confidence.isEmpty,
                    first.confidence.reduce(0, +) > Float(first.confidence.count) * 0.8,
                    try engine.decoder.read(page, box: box, margin: max(3, min(box.w, box.h) / 8)).text
                        == first.text
                else { continue }
                let region = Region(
                    text: first.text, box: [box.x, box.y, box.w, box.h], vertical: box.h >= box.w)
                groups += try Self.dialogues([region], size: size, scale: scale)
            }
        }
        // Apply after all supplement passes so a removed button cannot
        // be rediscovered and passed to the numbered translation batch.
        groups.removeAll { Self.isCountedControl($0, size: size) }
        let ordered = try SpeakerCue.annotate(Self.ordered(groups, size: size), page: page)
        return layout?.annotate(ordered, size: size) ?? ordered
    }

    static func isCountedControl(_ row: Dialogue, size: CGSize) -> Bool {
        let r = row.box
        guard !row.vertical, r.midY < 0.15 || r.midY > 0.85, r.height < 0.05,
            r.width * size.width >= 3 * r.height * size.height
        else { return false }
        // Small toolbar icons may turn into stray strokes on either side.
        // Require an action and a numeric badge, not just a UI noun.
        let text = row.text.folding(options: .widthInsensitive, locale: nil)
        return text.range(
            of: #"^.{0,7}(?:コメント|レビュー|感想|返信)を(?:見る|読む|表示)\s*\([0-9,]+件?\).{0,3}$"#,
            options: .regularExpression) != nil
    }

    static func ordered(_ groups: [Dialogue], size: CGSize) -> [Dialogue] {
        // In a landscape two-page view, finish the right page before
        // jumping to the left. Require an empty spine and wide text span.
        var order = Layout.readingOrder(groups)
        let breaths = order.indices.filter {
            order[$0].vertical
                && order[$0].text.range(of: #"^[ハフゼヒ]ー+$"#, options: .regularExpression) != nil
        }
        if breaths.count >= 2 {
            for i in breaths { order[i].isSoundEffect = true }
        }
        // A small difference in top edges can put a left column in an
        // earlier row bucket. A hanging genitive belongs before its noun.
        for i in order.indices.dropFirst() {
            let a = order[i - 1]
            let b = order[i]
            if a.vertical && b.vertical, b.box.minX > a.box.maxX,
                b.box.minX - a.box.maxX < 0.13, abs(a.box.minY - b.box.minY) < 0.06,
                a.box.minY < b.box.minY, a.box.maxY > b.box.midY,
                b.text.range(of: #"[一-龯ァ-ヺー]の$"#, options: .regularExpression) != nil,
                a.text.range(of: #"^[一-龯ァ-ヺ]"#, options: .regularExpression) != nil
            {
                order.swapAt(i - 1, i)
            }
        }
        let right = order.filter { $0.box.midX > 0.5 }
        let left = order.filter { $0.box.midX <= 0.5 }
        let continued =
            right.last?.text.range(of: #"(何故|なぜ|どうして)[―—…]+$"#, options: .regularExpression) != nil
            && left.first?.text.range(of: #"だろう[？…]*$"#, options: .regularExpression) != nil
        guard size.width > size.height * 1.2,
            continued || groups.contains(where: { $0.vertical && $0.box.midX < 0.30 }),
            groups.contains(where: { $0.vertical && $0.box.midX > 0.70 }),
            groups.allSatisfy({ $0.box.maxX <= 0.49 || $0.box.minX >= 0.51 })
        else { return order }
        return right + left
    }

    static func dialogues(_ regions: [Region], size: CGSize, scale: CGFloat) throws -> [Dialogue] {
        let bounds = CGRect(origin: .zero, size: size)
        var groups = [Dialogue]()
        for region in regions {
            let b = region.box
            guard b.count == 4, b[2] > 0, b[3] > 0 else { throw MangaError.badResponse }
            let r = CGRect(x: b[0], y: b[1], width: b[2], height: b[3])
            guard bounds.contains(r) else { throw MangaError.badResponse }
            var text = region.text.folding(options: .widthInsensitive, locale: nil)
                .replacingOccurrences(of: #"[.]{2,}"#, with: "…", options: .regularExpression)
                .replacingOccurrences(of: #"…[：:]+$"#, with: "…", options: .regularExpression)
                .replacingOccurrences(of: "!", with: "！").replacingOccurrences(of: "?", with: "？")
            guard text.range(of: "[ぁ-ヺ一-龯々]", options: .regularExpression) != nil else { continue }
            // A small chart can induce an entire invented paragraph.
            // Require even the tightest Japanese type to have a few pixels
            // per character. Keep genuine short labels and dialogue.
            guard text.count < 24 || r.width * r.height >= CGFloat(text.count) * 64 else { continue }
            if text.contains(where: { "♪♫♬".contains($0) }),
                text.filter({ $0.isLetter }).count <= 2
            {
                continue
            }
            // The handakuten of パ is easily confused with the dakuten of バ.
            // Require a separate word and a work or attendance construction.
            text = text.replacingOccurrences(
                of: #"(?<![ァ-ヺー])パイト(?=にも?行|を(?:始め|探|辞め|し)|先|代)"#,
                with: "バイト", options: .regularExpression)
            text = text.replacingOccurrences(
                of: #"(?<=ホホ)ボ(?=ホホ)"#, with: "ホ", options: .regularExpression)
            let line = TextLine(text: text, box: r, vertical: region.vertical)
            guard ReadingArea.includes(line, size: size, scale: scale) else { continue }
            var group = Dialogue(
                text: text, box: r.applying(.init(scaleX: 1 / size.width, y: 1 / size.height)),
                vertical: region.vertical)
            group.clause = region.clause
            group.isSoundEffect =
                region.effect
                || (region.vertical && r.height > r.width * 2 && text.last == "。"
                    && SoundEffect.gloss(text) != nil)
            groups.append(group)
        }
        return Layout.readingOrder(removeContainers(groups))
    }

    // A detector can report a pair of distinct balloons AND their enclosing
    // rectangle. IoU-based suppression misses this when each child is small.
    static func removeContainers(_ groups: [Dialogue]) -> [Dialogue] {
        func area(_ rect: CGRect) -> CGFloat { rect.isNull ? 0 : rect.width * rect.height }
        let retained = groups.filter { parent in
            let outer = parent.box
            let inner = groups.filter {
                let box = $0.box
                return area(box) < area(outer) * 0.78 && area(box.intersection(outer)) > area(box) * 0.90
            }
            for (i, a) in inner.enumerated() {
                for b in inner.dropFirst(i + 1) {
                    if area(a.box.intersection(b.box)) < 0.1 * min(area(a.box), area(b.box)),
                        area(outer.intersection(a.box.union(b.box))) > 0.82 * area(outer),
                        min(a.text.count, b.text.count) >= 2,
                        a.text.count + b.text.count >= parent.text.count * 2 / 3
                    {
                        return false
                    }
                }
            }
            return true
        }
        // A single partial detection inside a retained balloon can echo
        // the beginning or end verbatim. Never drop standalone repeats.
        return retained.filter { child in
            guard child.text.count >= 4, let end = child.text.last,
                "？。！".contains(end) || child.text.count >= 9
            else { return true }
            return !retained.contains { outer in
                outer.vertical == child.vertical && outer.text.count > child.text.count
                    && area(child.box.intersection(outer.box)) > 0.94 * area(child.box)
                    && area(child.box) < 0.7 * area(outer.box)
                    && (outer.text.hasPrefix(child.text) || outer.text.hasSuffix(child.text))
            }
        }
    }
}
