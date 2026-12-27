import CoreGraphics
import Foundation

/// Compare aggregate counts only. Never read the key, cursor position or
/// typed content. A count change is a hint, not proof that the page turned.
public struct TurnActivity {
    private struct Counts: Equatable {
        var keys = CGEventSource.counterForEventType(.combinedSessionState, eventType: .keyDown)
        var clicks = CGEventSource.counterForEventType(.combinedSessionState, eventType: .leftMouseDown)
        var scrolls = CGEventSource.counterForEventType(.combinedSessionState, eventType: .scrollWheel)
    }
    private var previous = Counts()
    private var resumeAfter: TimeInterval = 0
    public init() {}

    public mutating func isQuiet() -> Bool {
        let current = Counts()
        let now = ProcessInfo.processInfo.systemUptime
        let changed = previous != current
        previous = current
        return quiet(changed: changed, now: now)
    }
    mutating func quiet(changed: Bool, now: TimeInterval) -> Bool {
        if changed { resumeAfter = now + 0.32 }
        return now >= resumeAfter
    }
}
