import AppKit
import ApplicationServices
import CoreGraphics

/// Raises the Cursor IDE window whose title matches a workspace label (`meonote - …`),
/// then tries to move keyboard focus into the AI / Agent input.
///
/// Cursor's Electron UI rarely exposes a real AXTextArea for the composer, so we:
/// 1) click near the bottom of the window (where the agent input usually sits), then
/// 2) send ⌘L (Cursor's default "focus chat/agent input" shortcut).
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
            app.activate(options: [.activateAllWindows])
            return .noMatchingWindow
        }

        let ranked = windows.compactMap { window -> (AXUIElement, String, Int)? in
            guard let title = copyTitle(window), !title.isEmpty else { return nil }
            guard let score = matchScore(title: title, label: trimmed) else { return nil }
            return (window, title, score)
        }
        .sorted { $0.2 > $1.2 }

        guard let best = ranked.first else {
            app.activate(options: [.activateAllWindows])
            return .noMatchingWindow
        }

        deminiaturizeIfNeeded(best.0)
        AXUIElementPerformAction(best.0, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(best.0, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(best.0, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(appElement, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        app.activate(options: [.activateAllWindows])

        if Preferences.focusAIInputAfterSwitch {
            // Wait for Cursor to become key before injecting click / keystrokes.
            let title = best.1
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                focusAIInput(inApp: app, windowTitle: title)
            }
        }

        return .focused(windowTitle: best.1)
    }

    // MARK: - AI input focus

    /// Best-effort: bottom click + ⌘L (and ⌘I as light fallback).
    private static func focusAIInput(inApp app: NSRunningApplication, windowTitle: String) {
        if !(app.isActive || NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier) {
            app.activate(options: [.activateAllWindows])
        }

        if let frame = cgWindowFrame(pid: app.processIdentifier, titleHint: windowTitle) {
            // Agent / chat composer is typically along the lower center of the window.
            let x = frame.midX
            let y = frame.maxY - max(36, frame.height * 0.06)
            postLeftClick(at: CGPoint(x: x, y: y))
        }

        // ⌘L — Cursor default: focus Chat / Agent input
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            postCommandKey(0x25) // kVK_ANSI_L
        }
    }

    private static func cgWindowFrame(pid: pid_t, titleHint: String) -> CGRect? {
        let opts: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        let hint = titleHint.lowercased()
        var fallback: CGRect?
        for info in list {
            let ownerPID = info[kCGWindowOwnerPID as String] as? pid_t ?? 0
            guard ownerPID == pid else { continue }
            let layer = info[kCGWindowLayer as String] as? Int ?? 0
            guard layer == 0 else { continue }
            guard let bounds = info[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
            let rect = CGRect(
                x: bounds["X"] ?? 0,
                y: bounds["Y"] ?? 0,
                width: bounds["Width"] ?? 0,
                height: bounds["Height"] ?? 0
            )
            guard rect.width > 200, rect.height > 200 else { continue }
            let title = (info[kCGWindowName as String] as? String ?? "").lowercased()
            if !title.isEmpty, (title == hint || hint.hasPrefix(title) || title.hasPrefix(String(hint.prefix(title.count)))) {
                return rect
            }
            // Prefer title that shares the workspace prefix before " - "
            if let dash = hint.firstIndex(of: "-") {
                let prefix = hint[..<dash].trimmingCharacters(in: .whitespaces)
                if !prefix.isEmpty, title.hasPrefix(prefix) {
                    return rect
                }
            }
            if fallback == nil { fallback = rect }
        }
        return fallback
    }

    private static func postLeftClick(at point: CGPoint) {
        guard let down = CGEvent(
            mouseEventSource: nil,
            mouseType: .leftMouseDown,
            mouseCursorPosition: point,
            mouseButton: .left
        ),
            let up = CGEvent(
                mouseEventSource: nil,
                mouseType: .leftMouseUp,
                mouseCursorPosition: point,
                mouseButton: .left
            )
        else { return }
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    private static func postCommandKey(_ keyCode: CGKeyCode) {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        else { return }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    // MARK: - Match

    private static func matchScore(title: String, label: String) -> Int? {
        let t = title
        let l = label
        if t.compare(l, options: [.caseInsensitive]) == .orderedSame {
            return 100
        }
        let prefixDash = l + " -"
        if t.hasPrefix(prefixDash) || t.lowercased().hasPrefix(prefixDash.lowercased()) {
            return 90
        }
        for sep in [" —", " –", " — ", " – "] {
            let p = l + sep
            if t.hasPrefix(p) || t.lowercased().hasPrefix(p.lowercased()) {
                return 85
            }
        }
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
