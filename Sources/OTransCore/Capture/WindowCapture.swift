import AppKit
import ScreenCaptureKit

public enum CaptureError: LocalizedError {
    case permission, missingWindow, black, changed

    public var errorDescription: String? {
        switch self {
        case .permission: return "請在「系統設定 → 隱私權與安全性 → 螢幕與系統音訊錄製」允許 OTrans，然後重新啟動。"
        case .missingWindow: return "找不到可擷取的視窗。請切回閱讀器並重試。"
        case .black: return "截圖中央幾乎全黑或透明，可能是 DRM 保護或空白頁。請確認閱讀畫面。"
        case .changed: return "閱讀視窗已切換或調整大小，請重新翻譯。"
        }
    }
}

public struct WindowTarget {
    public let pid: pid_t
    public let id: CGWindowID
    public let frame: CGRect
    // A different tab may occupy the same window number and frame.
    private let titleHash: Int?

    // Quartz gives front-to-back order and a top-left origin, including on secondary screens.
    public static func first(for pid: pid_t) -> Self? {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        guard let entries = info as? [[String: Any]] else { return nil }
        for entry in entries {
            guard entry[kCGWindowOwnerPID as String] as? pid_t == pid,
                entry[kCGWindowLayer as String] as? Int == 0,
                let id = entry[kCGWindowNumber as String] as? CGWindowID,
                let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
                let rect = CGRect(dictionaryRepresentation: bounds),
                rect.width >= 64, rect.height >= 64
            else { continue }
            let title = entry[kCGWindowName as String] as? String
            return Self(pid: pid, id: id, frame: rect, titleHash: title?.hashValue)
        }
        return nil
    }

    @MainActor public func current() -> Self? {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
            let now = Self.first(for: pid), now.id == id, now.frame.size == frame.size,
            now.titleHash == titleHash
        else { return nil }
        return now
    }

    public func sameWindow(as other: Self) -> Bool {
        pid == other.pid && id == other.id && titleHash == other.titleHash
    }

    func captureSetup(maxDimension: CGFloat?) async throws -> (SCContentFilter, SCStreamConfiguration) {
        guard CGPreflightScreenCaptureAccess() else { throw CaptureError.permission }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard
            let window = content.windows.first(where: {
                $0.windowID == id && $0.owningApplication?.processID == pid
            })
        else { throw CaptureError.missingWindow }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        var scale = CGFloat(filter.pointPixelScale)
        if let maxDimension {
            scale = min(scale, maxDimension / max(frame.width, frame.height))
        }
        config.width = Int((frame.width * scale).rounded())
        config.height = Int((frame.height * scale).rounded())
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        return (filter, config)
    }

    public func capture(maxDimension: CGFloat? = nil) async throws -> CGImage {
        let (filter, config) = try await captureSetup(maxDimension: maxDimension)
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }
}
