import AppKit
import ApplicationServices
import Foundation

/// Best-effort Accessibility automation for Cursor Source Control:
/// Generate commit message → Commit. Fragile across Cursor versions; callers must fall back.
enum BridgeCursorSCMAutomator {
    enum SCMError: LocalizedError, Equatable {
        case needsAccessibility
        case noWindow
        case uiNotFound
        case timeout
        case nothingStaged
        case commitUnverified

        var code: String {
            switch self {
            case .needsAccessibility: return "needs_accessibility"
            case .noWindow: return "no_matching_window"
            case .uiNotFound: return "scm_ui_not_found"
            case .timeout: return "scm_ui_not_found"
            case .nothingStaged: return "nothing_staged"
            case .commitUnverified: return "commit_failed"
            }
        }

        var errorDescription: String? {
            switch self {
            case .needsAccessibility: return "需要辅助功能权限"
            case .noWindow: return "找不到对应 Cursor 窗口"
            case .uiNotFound: return "未找到 Cursor SCM 生成/提交控件"
            case .timeout: return "等待生成提交消息超时"
            case .nothingStaged: return "没有已暂存的变更"
            case .commitUnverified: return "未能验证新提交"
            }
        }
    }

    static func generateAndCommit(projectLabel: String, root: URL) -> Result<[String: Any], SCMError> {
        guard Preferences.remoteAllowGitCommit else {
            return .failure(.uiNotFound)
        }
        guard BridgeGitService.hasStaged(root) else {
            return .failure(.nothingStaged)
        }
        if !AccessibilityPermission.ensureTrustedOrGuideUser() {
            return .failure(.needsAccessibility)
        }

        let before = BridgeGitService.runGit(root: root, args: ["rev-parse", "HEAD"])?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let focus = CursorWindowFocuser.focusWorkspace(label: projectLabel, shouldFocusAIInput: false)
        switch focus {
        case .focused:
            break
        case .needsAccessibility:
            return .failure(.needsAccessibility)
        default:
            return .failure(.noWindow)
        }

        // Give Cursor a beat after focus.
        Thread.sleep(forTimeInterval: 0.35)

        // Open Source Control (Cursor/VS Code default: Control+Shift+G)
        sendKey(keyCode: 5, flags: [.maskControl, .maskShift]) // G
        Thread.sleep(forTimeInterval: 0.55)

        // Try menu path: View → Source Control (best-effort, ignore failure)
        _ = NSApp // keep AppKit warm

        // Generate commit message — Cursor often binds this near the commit box.
        // Heuristic 1: click any button/link whose title contains Generate / 生成
        let clickedGenerate = clickAXMatching(
            titles: ["Generate", "generate", "生成提交", "生成消息", "生成"]
        )
        if !clickedGenerate {
            // Heuristic 2: common chord (may no-op on some builds)
            sendKey(keyCode: 5, flags: [.maskCommand, .maskShift]) // Cmd+Shift+G already used; try alternate
        }

        // Wait for commit message field to become non-empty (up to ~40s)
        let deadline = Date().addingTimeInterval(40)
        var sawMessage = false
        while Date() < deadline {
            if let msg = readCommitMessageField(), !msg.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                sawMessage = true
                break
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
        if !sawMessage {
            return .failure(.timeout)
        }

        // Click Commit
        let clickedCommit = clickAXMatching(titles: ["Commit", "提交", "Commit Staged", "提交暂存"])
        if !clickedCommit {
            // Fallback: Cmd+Enter often commits in SCM input
            sendKey(keyCode: 36, flags: [.maskCommand])
        }
        Thread.sleep(forTimeInterval: 0.8)

        let after = BridgeGitService.runGit(root: root, args: ["rev-parse", "HEAD"])?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let after, after != before else {
            return .failure(.commitUnverified)
        }
        let short = BridgeGitService.shortHead(root) ?? String(after.prefix(7))
        let message = BridgeGitService.currentMessage(root) ?? ""
        let branch = BridgeGitService.runGit(root: root, args: ["rev-parse", "--abbrev-ref", "HEAD"])?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return .success([
            "mode": "cursor_scm",
            "commitHash": short,
            "message": message,
            "branch": branch,
        ])
    }

    // MARK: - AX helpers

    private static func clickAXMatching(titles: [String]) -> Bool {
        let system = AXUIElementCreateSystemWide()
        var focusedApp: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedApplicationAttribute as CFString, &focusedApp) == .success,
              let app = focusedApp
        else { return false }

        guard let button = findFirst(in: app as! AXUIElement, titles: titles, depth: 0) else {
            return false
        }
        var err = AXUIElementPerformAction(button, kAXPressAction as CFString)
        if err != .success {
            // try set AXCancel / pick action list
            err = AXUIElementPerformAction(button, "AXPress" as CFString)
        }
        return err == .success
    }

    private static func readCommitMessageField() -> String? {
        let system = AXUIElementCreateSystemWide()
        var focusedApp: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedApplicationAttribute as CFString, &focusedApp) == .success,
              let app = focusedApp
        else { return nil }

        return findTextAreaValue(in: app as! AXUIElement, depth: 0)
    }

    private static func findFirst(in el: AXUIElement, titles: [String], depth: Int) -> AXUIElement? {
        if depth > 12 { return nil }
        if let title = axString(el, kAXTitleAttribute as String) ?? axString(el, kAXDescriptionAttribute as String)
            ?? axString(el, kAXValueAttribute as String)
        {
            for t in titles {
                if title.localizedCaseInsensitiveContains(t) {
                    var role: CFTypeRef?
                    // HIServices has no kAXLinkRole; match the AX string role directly.
                    if AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &role) == .success,
                       let roleStr = role as? String,
                       roleStr == (kAXButtonRole as String)
                        || roleStr == "AXButton"
                        || roleStr == "AXLink"
                        || roleStr == (kAXMenuItemRole as String)
                    {
                        return el
                    }
                    // Some Cursor builds use generic groups with title — still try press.
                    return el
                }
            }
        }
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &children) == .success,
              let arr = children as? [AXUIElement]
        else { return nil }
        for child in arr {
            if let hit = findFirst(in: child, titles: titles, depth: depth + 1) {
                return hit
            }
        }
        return nil
    }

    private static func findTextAreaValue(in el: AXUIElement, depth: Int) -> String? {
        if depth > 12 { return nil }
        var role: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &role) == .success,
           let roleStr = role as? String,
           roleStr == (kAXTextAreaRole as String)
            || roleStr == (kAXTextFieldRole as String)
            || roleStr == "AXTextArea"
            || roleStr == "AXTextField"
        {
            if let placeholder = axString(el, kAXPlaceholderValueAttribute as String)
                ?? axString(el, kAXDescriptionAttribute as String)
            {
                let p = placeholder.lowercased()
                if p.contains("message") || p.contains("提交") || p.contains("commit") {
                    return axString(el, kAXValueAttribute as String)
                }
            }
            // Fallback: any non-empty text area in SCM view after generate.
            if let v = axString(el, kAXValueAttribute as String),
               v.trimmingCharacters(in: .whitespacesAndNewlines).count >= 8
            {
                return v
            }
        }
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &children) == .success,
              let arr = children as? [AXUIElement]
        else { return nil }
        for child in arr {
            if let v = findTextAreaValue(in: child, depth: depth + 1) { return v }
        }
        return nil
    }

    private static func axString(_ el: AXUIElement, _ attr: String) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &ref) == .success else { return nil }
        return ref as? String
    }

    private static func sendKey(keyCode: CGKeyCode, flags: CGEventFlags) {
        let src = CGEventSource(stateID: .hidSystemState)
        let down = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: true)
        let up = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: false)
        down?.flags = flags
        up?.flags = flags
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }
}
