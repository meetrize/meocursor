import AppKit
import ApplicationServices
import CoreGraphics

/// Raises the Cursor IDE window whose title matches a workspace label (`meonote - …`),
/// then focuses the AI / Agent input via ⌘L (reliable across project layouts).
enum CursorWindowFocuser {
    static let cursorBundleID = "com.todesktop.230313mzl4w4u92"

    enum FocusResult: Equatable {
        case focused(windowTitle: String)
        case noCursor
        case noMatchingWindow
        case needsAccessibility
        case failed
    }

    struct SendOptions: Equatable {
        /// Press Escape before ⌘L. Useful for clearing palettes; risky when a chat
        /// already shows Connection failed (Escape can dismiss the composer).
        var dismissFirst: Bool = true
        /// ⌘A before paste so draft/chips are replaced.
        var selectAllBeforePaste: Bool = true
        /// Extra settle time after raising Cursor (auto-continue uses a longer value).
        var raiseSettle: TimeInterval = 0.3
    }

    @discardableResult
    static func focusWorkspace(
        label: String,
        promptIfNeeded: Bool = true,
        shouldFocusAIInput: Bool = true
    ) -> FocusResult {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failed }

        // Silent check only — never call AXIsProcessTrustedWithOptions(prompt:true)
        // on the hot path (that re-pops the system permission sheet every click).
        if !AccessibilityPermission.ensureTrustedOrGuideUser() {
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
            logWindowTitles(windows, label: trimmed, context: "focus")
            app.activate(options: [.activateAllWindows])
            return .noMatchingWindow
        }

        deminiaturizeIfNeeded(best.0)
        AXUIElementPerformAction(best.0, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(best.0, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(best.0, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(appElement, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        activateCursor(app)

        if shouldFocusAIInput, Preferences.focusAIInputAfterSwitch {
            // Wait until MeoCursor's mouse-up / card handler fully settles, otherwise
            // macOS hands activation back and the composer caret flashes then vanishes.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                focusAIInput(inApp: app)
            }
        }

        return .focused(windowTitle: best.1)
    }

    /// Close the Cursor IDE window whose title matches `label` (via AX close button).
    @discardableResult
    static func closeWorkspace(label: String) -> FocusResult {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failed }

        if !AccessibilityPermission.ensureTrustedOrGuideUser() {
            return .needsAccessibility
        }
        guard let app = cursorApplication() else { return .noCursor }
        let pid = app.processIdentifier
        let appElement = AXUIElementCreateApplication(pid)

        guard let windows = copyWindows(appElement), !windows.isEmpty else {
            return .noMatchingWindow
        }

        let ranked = windows.compactMap { window -> (AXUIElement, String, Int)? in
            guard let title = copyTitle(window), !title.isEmpty else { return nil }
            guard let score = matchScore(title: title, label: trimmed) else { return nil }
            return (window, title, score)
        }
        .sorted { $0.2 > $1.2 }

        guard let best = ranked.first else {
            logWindowTitles(windows, label: trimmed, context: "close")
            return .noMatchingWindow
        }

        deminiaturizeIfNeeded(best.0)

        var closeRef: CFTypeRef?
        let closeErr = AXUIElementCopyAttributeValue(
            best.0,
            kAXCloseButtonAttribute as CFString,
            &closeRef
        )
        if closeErr == .success, let closeRef {
            let closeBtn = unsafeBitCast(closeRef, to: AXUIElement.self)
            let press = AXUIElementPerformAction(closeBtn, kAXPressAction as CFString)
            if press == .success {
                NSLog("[MeoCursor] closed Cursor window: %@", best.1)
                return .focused(windowTitle: best.1)
            }
        }

        // Fallback: raise window then ⌘W.
        AXUIElementPerformAction(best.0, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(best.0, kAXMainAttribute as CFString, kCFBooleanTrue)
        activateCursor(app)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            activateCursor(app)
            postKey(0x0D, flags: [.maskCommand]) // ⌘W
        }
        NSLog("[MeoCursor] close via ⌘W: %@", best.1)
        return .focused(windowTitle: best.1)
    }

    /// Raise the workspace, focus AI input, paste `text`, then press Return to send.
    @discardableResult
    static func sendPrompt(
        _ text: String,
        to label: String,
        options: SendOptions = SendOptions()
    ) -> FocusResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failed }

        let result = focusWorkspace(label: label, shouldFocusAIInput: false)
        guard case .focused = result else { return result }
        guard let app = cursorApplication() else { return .noCursor }

        // Immediately push MeoCursor behind so the async key sequence hits Cursor.
        yieldMeoCursorActivation(to: app)

        let settle = max(0.2, options.raiseSettle)
        DispatchQueue.main.asyncAfter(deadline: .now() + settle) {
            yieldMeoCursorActivation(to: app)
            activateCursor(app)

            let afterDismiss: () -> Void = {
                activateCursor(app)
                postKey(0x25, flags: [.maskCommand]) // ⌘L
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    activateCursor(app)
                    let afterSelect: () -> Void = {
                        pasteViaClipboard(trimmed)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
                            activateCursor(app)
                            postKey(0x24) // Return — send in Cursor chat/agent
                        }
                    }
                    if options.selectAllBeforePaste {
                        postKey(0x00, flags: [.maskCommand]) // ⌘A
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: afterSelect)
                    } else {
                        afterSelect()
                    }
                }
            }

            if options.dismissFirst {
                postKey(0x35) // Escape
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: afterDismiss)
            } else {
                afterDismiss()
            }
        }
        return result
    }

    // MARK: - AI input focus

    /// Focus Chat/Agent input via ⌘L.
    private static func focusAIInput(inApp app: NSRunningApplication) {
        activateCursor(app)

        // Clear any leftover palette / modal first.
        postKey(0x35) // Escape
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            activateCursor(app)
            postKey(0x25, flags: [.maskCommand]) // ⌘L  (kVK_ANSI_L)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                activateCursor(app)
            }
        }
    }

    private static func pasteViaClipboard(_ string: String) {
        let pb = NSPasteboard.general
        let previous = pb.string(forType: .string)
        pb.clearContents()
        pb.setString(string, forType: .string)
        postKey(0x09, flags: [.maskCommand]) // ⌘V
        // Restore prior clipboard after Cursor has consumed the paste.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            if let previous {
                pb.clearContents()
                pb.setString(previous, forType: .string)
            }
        }
    }

    /// Push MeoCursor behind and hand activation to Cursor so CGEvents land there.
    private static func yieldMeoCursorActivation(to app: NSRunningApplication) {
        for window in NSApp.windows where window.isVisible {
            // Floating / pinned HUD otherwise stays key and eats ⌘V / Return.
            window.resignKey()
            window.orderBack(nil)
        }
        activateCursor(app)
    }

    /// Cooperative activation (macOS 14+) so Cursor can stay key after we hand off.
    private static func activateCursor(_ app: NSRunningApplication) {
        if #available(macOS 14.0, *) {
            NSApp.yieldActivation(to: app)
            app.activate(from: .current)
        } else {
            app.activate(options: [.activateAllWindows])
        }
    }

    private static func postKey(_ keyCode: CGKeyCode, flags: CGEventFlags = []) {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        else { return }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    // MARK: - Open-window confirmation

    /// Intersect process-scanner labels with live Cursor window titles.
    /// - `nil`: AX unavailable / titles unreadable — keep process-based open set.
    /// - empty: Cursor has no matching workspace windows (treat as no open projects).
    static func openLabelsConfirmedByWindows(candidates: Set<String>) -> Set<String>? {
        guard !candidates.isEmpty else { return [] }
        guard AccessibilityPermission.isTrusted() else { return nil }
        guard let app = cursorApplication() else { return [] }
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        guard let windows = copyWindows(appElement) else { return nil }

        let titles = windows.compactMap { copyTitle($0)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        // Electron sometimes exposes windows with blank titles — don't wipe the list.
        if titles.isEmpty {
            return windows.isEmpty ? [] : nil
        }

        var confirmed = Set<String>()
        for label in candidates {
            if titles.contains(where: { matchScore(title: $0, label: label) != nil }) {
                confirmed.insert(label)
            }
        }
        return confirmed
    }

    // MARK: - Match

    /// Cursor/VS Code titles are often `file — workspace — Cursor` (folder mid/end),
    /// not only `workspace - …` (folder prefix). Score any solid segment hit.
    private static func matchScore(title: String, label: String) -> Int? {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let l = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !l.isEmpty else { return nil }

        if t.caseInsensitiveCompare(l) == .orderedSame {
            return 100
        }

        let tLower = t.lowercased()
        let lLower = l.lowercased()

        if tLower.hasPrefix(lLower) {
            if t.count == l.count { return 100 }
            let next = t[t.index(t.startIndex, offsetBy: l.count)]
            if next.isWhitespace || "-—–|/([{".contains(next) {
                return 90
            }
        }

        // Normalize common dash / pipe separators, then match whole segments.
        // e.g. "App.swift — macquickfinder — Cursor" → ["App.swift", "macquickfinder", "Cursor"]
        let normalized = t
            .replacingOccurrences(of: " — ", with: " - ")
            .replacingOccurrences(of: " – ", with: " - ")
            .replacingOccurrences(of: " —", with: " -")
            .replacingOccurrences(of: " –", with: " -")
            .replacingOccurrences(of: " | ", with: " - ")
        let parts = normalized
            .components(separatedBy: " - ")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        for (idx, part) in parts.enumerated() {
            if part.caseInsensitiveCompare(l) == .orderedSame {
                // Prefer earlier workspace-like segments over trailing app name.
                return max(50, 85 - idx)
            }
            let pLower = part.lowercased()
            if pLower.hasPrefix(lLower), part.count > l.count {
                let next = part[part.index(part.startIndex, offsetBy: l.count)]
                if next.isWhitespace || "/([{".contains(next) {
                    return max(45, 75 - idx)
                }
            }
        }

        // Path-ish titles: ".../macquickfinder" or ".../macquickfinder/..."
        if tLower.hasSuffix("/" + lLower) || tLower.contains("/" + lLower + "/") {
            return 55
        }

        return nil
    }

    // MARK: - AX helpers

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
        if err == .success, let title = ref as? String, !title.isEmpty {
            return title
        }
        // Some Electron builds leave AXTitle empty; document path often still has the folder.
        var docRef: CFTypeRef?
        let docErr = AXUIElementCopyAttributeValue(window, kAXDocumentAttribute as CFString, &docRef)
        if docErr == .success, let doc = docRef as? String, !doc.isEmpty {
            return doc
        }
        return nil
    }

    private static func logWindowTitles(_ windows: [AXUIElement], label: String, context: String) {
        let titles = windows.map { copyTitle($0) ?? "<empty>" }
        NSLog(
            "[MeoCursor] no match for label=%@ during %@; AX titles=%@",
            label,
            context,
            titles.joined(separator: " | ")
        )
    }

    private static func deminiaturizeIfNeeded(_ window: AXUIElement) {
        var ref: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &ref)
        guard err == .success, let minimized = ref as? Bool, minimized else { return }
        AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
    }
}
