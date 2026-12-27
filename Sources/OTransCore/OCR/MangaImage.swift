import CoreML
import Foundation

struct MangaRect: Equatable {
    let x, y, w, h: Int
    var right: Int { x + w }
    var bottom: Int { y + h }

    func clipped(to width: Int, _ height: Int, margin: Int = 0) -> Self {
        let l = max(0, x - margin)
        let t = max(0, y - margin)
        return Self(x: l, y: t, w: min(width, right + margin) - l, h: min(height, bottom + margin) - t)
    }
}

struct MangaImage {
    let width, height: Int
    let gray: [UInt8]

    init(_ image: CGImage) throws {
        let w = image.width
        let h = image.height
        guard w > 0, h > 0, w * h <= 64 * 1024 * 1024,
            let space =
                (image.colorSpace?.model == .rgb ? image.colorSpace : CGColorSpace(name: CGColorSpace.sRGB)),
            let ctx = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
            let pixels = ctx.data?.assumingMemoryBound(to: UInt8.self)
        else { throw MangaError.badResponse }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var bytes = [UInt8](repeating: 0, count: w * h)
        // PNG grayscale luminance in the source's encoded space.
        for i in bytes.indices {
            let r = Int(pixels[i * 4])
            let g = Int(pixels[i * 4 + 1])
            let b = Int(pixels[i * 4 + 2])
            let alpha = Int(pixels[i * 4 + 3])
            let lum = 9798 * r + 19235 * g + 3735 * b
            bytes[i] = alpha == 255 ? UInt8(lum >> 15) : UInt8(clamping: (lum * 255 / max(1, alpha)) >> 15)
        }
        withExtendedLifetime(ctx) {}
        width = w
        height = h
        gray = bytes
    }

    private func contrast(_ x: Int, _ y: Int, _ w: Int, _ h: Int) -> Double {
        var sum = 0
        var square = 0
        for row in y..<y + h {
            for i in (row * width + x)..<(row * width + x + w) {
                let a = Int(gray[i])
                sum += a
                square += a * a
            }
        }
        let n = Double(w * h)
        return sqrt(max(0, Double(square) / n - pow(Double(sum) / n, 2)))
    }

    func visible(_ r: MangaRect) -> Bool { contrast(r.x, r.y, r.w, r.h) > 14 }

    func band() -> MangaRect {
        let top = height / 8
        let rows = 7 * height / 8 - top
        func active(_ x: Int) -> Bool { contrast(x, top, 1, rows) > 5 }
        // A transient window edge or a one-pixel sidebar divider can otherwise
        // change the detector scale for every balloon. Only ignore isolated
        // hairlines in the outer margins, never an entire narrow text column.
        let margin = width / 8
        func supported(_ x: Int) -> Bool {
            guard active(x) else { return false }
            if x >= margin && x < width - margin { return true }
            let radius = max(8, min(24, height / 64))
            var count = 0
            for i in max(0, x - radius)...min(width - 1, x + radius) where active(i) {
                count += 1
                if count >= 4 { return true }
            }
            return false
        }
        if rows > 0, let l = (0..<width).first(where: supported), let r = (0..<width).last(where: supported),
            r - l > min(width / 4, height / 3)
        {
            let x = max(0, l - 20)
            return MangaRect(x: x, y: 0, w: min(r + 21, width) - x, h: height)
        }
        return MangaRect(x: 0, y: 0, w: width, h: height)
    }

    // Detector uses area downsampling. ViT uses a separable, anti-aliased
    // triangle filter with an 8-bit intermediate, as in the original PIL path.
    private struct Filter {
        let start: Int
        let weights: [Double]
        init(_ src: Int, _ dst: Int, _ i: Int, area: Bool) {
            let scale = Double(src) / Double(dst)
            let center = (Double(i) + 0.5) * scale
            let radius = area ? scale * 0.5 : max(1, scale)
            let lo = max(0, Int(floor(center - radius)))
            let hi = min(src, Int(ceil(center + radius)))
            var taps = [Double]()
            for p in lo..<hi {
                let x = Double(p)
                if area {
                    taps.append(max(0, min(x + 1, center + radius) - max(x, center - radius)))
                } else {
                    taps.append(max(0, 1 - abs(x + 0.5 - center) / radius))
                }
            }
            let sum = taps.reduce(0, +)
            start = lo
            weights = taps.map { $0 / sum }
        }
    }

    func tensor(_ r: MangaRect, w: Int, h: Int, detector: Bool, sideOverride: Int? = nil) throws -> MLMultiArray {
        let side = sideOverride ?? (detector ? 1024 : 224)
        guard w > 0, h > 0, w <= side, h <= side else { throw MangaError.badResponse }
        let area = detector && (w < r.w || h < r.h)
        let xs = (0..<w).map { Filter(r.w, w, $0, area: area) }
        let ys = (0..<h).map { Filter(r.h, h, $0, area: area) }
        var mid = [Double](repeating: 0, count: w * r.h)
        for y in 0..<r.h {
            for x in 0..<w {
                let f = xs[x]
                let start = (y + r.y) * width + r.x + f.start
                var s = 0.0
                for i in f.weights.indices { s += Double(gray[start + i]) * f.weights[i] }
                mid[y * w + x] = detector ? s : s.rounded()
            }
        }
        let result = try MLMultiArray(
            shape: [1, 3, NSNumber(value: side), NSNumber(value: side)], dataType: .float32)
        let pixels = result.dataPointer.assumingMemoryBound(to: Float.self)
        let count = side * side
        pixels.initialize(repeating: 114.0 / 255, count: count)
        for y in 0..<h {
            let f = ys[y]
            for x in 0..<w {
                var s = 0.0
                for i in f.weights.indices { s += mid[(f.start + i) * w + x] * f.weights[i] }
                let b = Float(s.rounded()) / 255
                pixels[y * side + x] = detector ? b : b * 2 - 1
            }
        }
        for c in 1...2 { pixels.advanced(by: c * count).update(from: pixels, count: count) }
        return result
    }
}
