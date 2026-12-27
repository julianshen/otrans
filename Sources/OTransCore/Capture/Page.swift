import CoreGraphics
import CryptoKit
import Foundation

public struct Page {
    public let image: CGImage
    public let hash: String
    public let darkFraction: Double

    public init(_ image: CGImage) throws {
        let w = image.width
        let h = image.height
        // Render to a fixed layout so padding, color metadata and row stride cannot perturb the key.
        guard
            let context = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8,
                bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            let buffer = context.data
        else { throw CocoaError(.coderInvalidValue) }
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let bytes = buffer.assumingMemoryBound(to: UInt8.self)
        var dark = 0
        var count = 0
        // Ignore title bars, page controls and sidebars. Transparent pixels premultiply to black.
        for y in stride(from: h / 6, to: h - h / 6, by: max(1, h / 100)) {
            for x in stride(from: w / 4, to: w - w / 4, by: max(1, w / 100)) {
                let i = (y * w + x) * 4
                if max(bytes[i], bytes[i + 1], bytes[i + 2]) < 14 { dark += 1 }
                count += 1
            }
        }
        darkFraction = Double(dark) / Double(count)
        var digest = SHA256()
        digest.update(data: Data("\(w)x\(h):".utf8))
        digest.update(bufferPointer: UnsafeRawBufferPointer(start: buffer, count: w * h * 4))
        hash = Data(digest.finalize()).base64EncodedString()
        self.image = image
    }

    public func checkVisibility() throws {
        if darkFraction >= 0.995 { throw CaptureError.black }
    }
}
