import AppKit
import ApplicationServices

/// Raises the Cursor IDE window whose title matches a workspace label (`meonote - …`).
enum CursorWindowFocuser {
    static let cursorBundleID = "com.todesktop.230313mzl4w4u92"

    enum FocusResult: Equatable {
        case focused(windowTitle: String)
        case noCursor
        case noMatchingWindow
        case needsAccessibility
        case failed
    }

    @discardableResult
    static func focusWorkspace(label: String, promptIfNeeded: Bool = true) -> FocusResult {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failed }

        if !ensureAccessibility(prompt: promptIfNeeded) {
            return .needsAccessibility
        }

        guard let app = cursorApplication() else { return .noCursor }
        let pid = app.processIdentifier
        let appElement = AXUIElementCreateApplication(pid)

        guard let windows = copyWindows(appElement), !windows.isEmpty else {
            // Still activate Cursor so the user sees something.
            app.activate(options: [.activateIgnoringOtherApps])
            return .noMatchingWindow
        }

        let ranked = windows.compactMap { window -> (AXUIElement, String, Int)? in
            guard let title = copyTitle(window), !title.isEmpty else { return nil }
            guard let score = matchScore(title: title, label: trimmed) else { return nil }
            return (window, title, score)
        }
        .sorted { $0.2 > $1.2 }

        guard let best = ranked.first else {
            app.activate(options: [.activateIgnoringOtherApps])
            return .noMatchingWindow
        }

        // Un-minimize if needed, raise, mark main, then activate app.
        deminiaturizeIfNeeded(best.0)
        AXUIElementPerformAction(best.0, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(best.0, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(best.0, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(appElement, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        app.activate(options: [.activateIgnoringOtherApps])

        return .focused(windowTitle: best.1)
    }

    // MARK: - Match

    /// Higher is better. nil = no match.
    private static func matchScore(title: String, label: String) -> Int? {
        let t = title
        let l = label
        if t.compare(l, options: [.caseInsensitive]) == .orderedSame {
            return 100
        }
        // Standard Cursor title: "meonote - file.md"
        let prefixDash = l + " -"
        if t.hasPrefix(prefixDash) || t.lowercased().hasPrefix(prefixDash.lowercased()) {
            return 90
        }
        // "meonote — …" (em dash) or "meonote – …"
        for sep in [" —", " –", " — ", " – "] {
            let p = l + sep
            if t.hasPrefix(p) || t.lowercased().hasPrefix(p.lowercased()) {
                return 85
            }
        }
        // Fallback: title begins with label followed by non-letter (avoid meonote matching meonotes)
        if t.count >= l.count {
            let head = String(t.prefix(l.count))
            if head.caseInsensitiveCompare(l) == .orderedSame {
                if t.count == l.count { return 100 }
                let next = t[t.index(t.startIndex, offsetBy: l.count)]
                if !next.isLetter && !next.isNumber {
                    return 70
                }
            }
        }
        return nil
    }

    // MARK: - AX helpers

    private static func ensureAccessibility(prompt: Bool) -> Bool {
        if AXIsProcessTrusted() { return true }
        if prompt {
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            return AXIsProcessTrustedWithOptions(opts)
        }
        return false
    }

    private static func cursorApplication() -> NSRunningApplication? {
        let running = NSWorkspace.shared.runningApplications
        if let byID = running.first(where: { $0.bundleIdentifier == cursorBundleID }) {
            return byID
        }
        return running.first(where: { $0.localizedName == "Cursor" })
    }

    private static func copyWindows(_ app: AXUIElement) -> [AXUIElement]? {
        var ref: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &ref)
        guard err == .success, let windows = ref as? [AXUIElement] else { return nil }
        return windows
    }

    private static func copyTitle(_ window: AXUIElement) -> String? {
        var ref: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &ref)
        guard err == .success else { return nil }
        return ref as? String
    }

    private static func deminiaturizeIfNeeded(_ window: AXUIElement) {
        var ref: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &ref)
        guard err == .success, let minimized = ref as? Bool, minimized else { return }
        AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
    }
}
