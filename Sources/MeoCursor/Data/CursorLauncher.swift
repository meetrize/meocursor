import AppKit
import Foundation

/// Opens a folder (or multi-root workspace file) in Cursor IDE.
enum CursorLauncher {
    enum OpenResult: Equatable {
        case launched
        case missingPath
        case noCursor
        case failed(String)
    }

    @discardableResult
    static func openFolder(_ path: String) -> OpenResult {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .missingPath }

        let url = URL(fileURLWithPath: trimmed)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            return .missingPath
        }

        guard let appURL = cursorAppURL() else { return .noCursor }

        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        // Open asynchronously; failure surfaces via completion on main.
        NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: config) { _, error in
            if let error {
                NSLog("[MeoCursor] open folder failed: %@", error.localizedDescription)
            }
        }
        return .launched
    }

    private static func cursorAppURL() -> URL? {
        if let url = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: CursorWindowFocuser.cursorBundleID
        ) {
            return url
        }
        let fallback = URL(fileURLWithPath: "/Applications/Cursor.app")
        if FileManager.default.fileExists(atPath: fallback.path) {
            return fallback
        }
        return nil
    }
}
