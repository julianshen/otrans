import CoreGraphics
import Foundation

/// A synchronous Vision request may keep compiling after cancellation. Only
/// this optional search runs outside MangaOCR. Never give it the decoder.
actor SupplementalDetection {
    static let shared = SupplementalDetection()
    private var active = false

    func collect(
        limit: Duration = .milliseconds(1250),
        search: @escaping @Sendable (AsyncStream<[TextLine]>.Continuation) -> Void
    ) async throws -> [TextLine] {
        try Task.checkCancellation()
        guard !active else { return [] }
        active = true
        let (batches, output) = AsyncStream<[TextLine]>.makeStream()
        // Each request owns its channel. Finishing it discards any later
        // yields, even if the old Vision call outlives several page turns.
        let worker = Task.detached(priority: .userInitiated) {
            if !Task.isCancelled { search(output) }
            await self.completed()
            output.finish()
        }
        let timer = Task {
            try await Task.sleep(for: limit)
            output.finish()
        }
        defer {
            timer.cancel()
            worker.cancel()
            output.finish()
        }
        var proposals = [TextLine]()
        for await batch in batches {
            try Task.checkCancellation()
            proposals += batch
        }
        try Task.checkCancellation()
        return proposals
    }

    private func completed() { active = false }

    func proposals(in image: CGImage, details: Bool) async throws -> [TextLine] {
        try await collect { channel in
            channel.yield((try? JapaneseOCR.lines(in: image)) ?? [])
            guard details, !Task.isCancelled else { return }
            channel.yield((try? JapaneseOCR.detailLines(in: image)) ?? [])
        }
    }
}
