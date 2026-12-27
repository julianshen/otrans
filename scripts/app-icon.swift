// Render the menu translator's speech balloon at each native Finder size.
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
for points in [16, 32, 128, 256, 512] {
    for density in 1...2 {
        let size = points * density
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        let context = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current = context
        let scale = CGFloat(size) / 1024
        context.cgContext.scaleBy(x: scale, y: scale)
        let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 188, yRadius: 188)
        NSGraphicsContext.saveGraphicsState()
        context.cgContext.setShadow(offset: CGSize(width: 0, height: -14 * scale), blur: 28 * scale,
                                    color: NSColor.black.withAlphaComponent(0.32).cgColor)
        NSColor.black.setFill()
        tile.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(starting: NSColor(srgbRed: 0.98, green: 0.29, blue: 0.19, alpha: 1),
                   ending: NSColor(srgbRed: 0.70, green: 0.03, blue: 0.09, alpha: 1))!.draw(in: tile, angle: -75)
        NSColor(srgbRed: 1, green: 0.98, blue: 0.93, alpha: 1).setFill()
        let bubble = NSBezierPath(ovalIn: NSRect(x: 200, y: 284, width: 624, height: 524))
        bubble.fill()
        let tail = NSBezierPath()
        tail.move(to: NSPoint(x: 366, y: 388))
        tail.line(to: NSPoint(x: 294, y: 204))
        tail.line(to: NSPoint(x: 540, y: 329))
        tail.fill()
        NSColor(srgbRed: 0.15, green: 0.10, blue: 0.12, alpha: 1).setFill()
        for (x, h) in [(360, 172), (478, 246), (596, 200)] {
            NSBezierPath(roundedRect: NSRect(x: x, y: 662 - h, width: 68, height: h), xRadius: 34, yRadius: 34).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        let suffix = density == 2 ? "@2x" : ""
        let file = output.appendingPathComponent("icon_\(points)x\(points)\(suffix).png")
        try rep.representation(using: .png, properties: [:])!.write(to: file)
    }
}
