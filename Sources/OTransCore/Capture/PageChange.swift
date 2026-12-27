import CoreGraphics
import Foundation

public enum PageTurnAction: String, Codable, CaseIterable {
    case dismiss, translate
}

/// A small central luminance sample. Ignore chrome and require changes
/// across multiple tiles so a cursor, clock or hover control is not a turn.
public struct PageSample: Sendable {
    // Use the same resolution for snapshots and stream frames. Strong
    // halftones can alias into false page changes at smaller resolutions.
    public static let previewDimension: CGFloat = 640
    private let values: [UInt8]
    private static let w = 64, h = 48

    public init(_ image: CGImage) throws {
        let w = Self.w
        let h = Self.h
        guard
            let c = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0), let buffer = c.data
        else {
            throw CocoaError(.coderInvalidValue)
        }
        c.interpolationQuality = .high
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        values = Array(UnsafeBufferPointer(start: buffer.assumingMemoryBound(to: UInt8.self), count: w * h))
    }

    public func differs(from other: Self) -> Bool {
        var tiles = 0
        var changed = 0
        for y in stride(from: 6, to: 42, by: 6) {
            for x in stride(from: 4, to: 60, by: 7) {
                var hits = 0
                for j in y..<y + 6 {
                    for i in x..<x + 7 {
                        let k = j * Self.w + i
                        if abs(Int(values[k]) - Int(other.values[k])) > 22 { hits += 1 }
                    }
                }
                if hits >= 4 { tiles += 1 }
                changed += hits
            }
        }
        return tiles >= 4 && changed >= 48
    }
}

public struct PageChangeDetector {
    public enum Event { case unchanged, hide, waiting, ready }
    private var current: PageSample
    private var pending: PageSample?
    private var confirmations = 0

    public init(_ initial: PageSample) { current = initial }

    public func matchesCurrentPage(_ sample: PageSample) -> Bool {
        pending == nil && !current.differs(from: sample)
    }

    // Screen changes invalidate a page immediately. Only spaced polling
    // samples can count towards a stable new page, never animation frames.
    public mutating func observe(_ sample: PageSample, confirmation: Bool = true) -> Event {
        if let previous = pending {
            if previous.differs(from: sample) {
                pending = sample
                confirmations = 0
                return .waiting
            }
            guard confirmation else { return .waiting }
            confirmations += 1
            guard confirmations >= 2 else { return .waiting }
            current = sample
            pending = nil
            confirmations = 0
            return .ready
        }
        if matchesCurrentPage(sample) { return .unchanged }
        pending = sample
        return .hide
    }
}
