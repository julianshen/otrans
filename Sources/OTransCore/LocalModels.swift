import Foundation

/// Keep packaged and separately installed model families intact. Never mix
/// files from two versions or load a model relative to the current directory.
public enum LocalModels {
    public static func directory(_ family: String) -> URL {
        let bundle = Bundle.main.bundleURL
        if bundle.pathExtension == "app" {
            let bundled = bundle.appendingPathComponent("Contents/Resources/" + family)
            if FileManager.default.fileExists(atPath: bundled.path) { return bundled }
            return URL.applicationSupportDirectory.appendingPathComponent("OTrans/Models/" + family)
        }
        // SwiftPM tests and developer tools.
        var checkout = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { checkout.deleteLastPathComponent() }
        return checkout.appendingPathComponent("Models/" + family)
    }
}
