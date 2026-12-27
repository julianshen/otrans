import AppKit

@MainActor public final class Overlay {
    private let panel: NSPanel
    private let canvas = BubbleView()
    public var isVisible: Bool { panel.isVisible }

    public init() {
        panel = NSPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = canvas
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
    }

    public func display(_ groups: [Dialogue], at frame: CGRect) {
        move(to: frame)
        canvas.groups = groups
        canvas.needsDisplay = true
        panel.orderFrontRegardless()
    }

    public func move(to frame: CGRect) {
        guard let primary = NSScreen.screens.first else { return }
        let rect = Self.appKitFrame(frame, primaryHeight: primary.frame.height)
        if panel.frame != rect { panel.setFrame(rect, display: true) }
    }

    nonisolated static func appKitFrame(_ frame: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
    }

    public func suspend() { panel.orderOut(nil) }
    public func resume(at frame: CGRect) {
        guard !canvas.groups.isEmpty else { return }
        move(to: frame)
        panel.orderFrontRegardless()
    }

    public func hide() {
        panel.orderOut(nil)
        canvas.groups = []
    }
}

final class BubbleView: NSView {
    var groups = [Dialogue]()
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: CGRect) {
        NSColor.clear.setFill()
        dirtyRect.fill(using: .copy)
        let scale = CGAffineTransform(scaleX: bounds.width, y: bounds.height)
        for group in groups {
            let target = group.box.applying(scale)
            let box = target.insetBy(dx: -4, dy: -4).intersection(bounds)
            guard box.width > 4, box.height > 4 else { continue }
            NSColor.white.withAlphaComponent(0.93).setFill()
            NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5).fill()

            if group.vertical {
                VerticalLayout(text: group.text, bounds: box.insetBy(dx: 2, dy: 2)).draw()
                continue
            }

            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            paragraph.lineBreakMode = .byCharWrapping
            let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
            let available = box.insetBy(dx: 2, dy: 2)
            let limit = CGSize(width: available.width, height: .greatestFiniteMagnitude)
            var lo: CGFloat = 1
            var hi: CGFloat = min(48, available.height)
            var fit: (NSAttributedString, CGFloat)?
            while hi - lo > 0.2 {
                let mid = (lo + hi) / 2
                let label = NSAttributedString(
                    string: group.text,
                    attributes: [
                        .paragraphStyle: paragraph, .foregroundColor: NSColor.black,
                        .font: NSFont.systemFont(ofSize: mid, weight: .medium),
                    ])
                let measured = label.boundingRect(with: limit, options: options)
                if measured.height.rounded(.up) <= available.height && measured.width <= available.width {
                    lo = mid
                    fit = (label, measured.height.rounded(.up))
                } else {
                    hi = mid
                }
            }
            if let (label, height) = fit {
                label.draw(
                    with: CGRect(
                        x: available.minX, y: available.midY - height / 2,
                        width: available.width, height: height), options: options)
            }
        }
    }
}
