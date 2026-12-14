import AppKit
import ApplicationServices

/// Quiet Accessibility (设备与数据访问) checks — never spam the system prompt dialog.
///
/// Calling `AXIsProcessTrustedWithOptions(prompt: true)` on every click re-shows
/// “想控制此 Mac…” even when the user already granted access (especially after
/// ad-hoc reinstalls). We only do a silent check and guide the user to Settings once.
enum AccessibilityPermission {
    private static var didOfferSettingsThisLaunch = false
    private static var cachedTrusted: Bool?
    private static var lastCheckAt: Date = .distantPast
    private static let recheckInterval: TimeInterval = 2.0

    /// Silent trust probe. Safe to call on every project click.
    static func isTrusted(forceRecheck: Bool = false) -> Bool {
        let now = Date()
        if !forceRecheck,
           let cached = cachedTrusted,
           now.timeIntervalSince(lastCheckAt) < recheckInterval {
            return cached
        }
        // IMPORTANT: never pass kAXTrustedCheckOptionPrompt here.
        let trusted = AXIsProcessTrusted()
        cachedTrusted = trusted
        lastCheckAt = now
        return trusted
    }

    /// Invalidate cache after the user may have toggled Settings.
    static func invalidateCache() {
        cachedTrusted = nil
        lastCheckAt = .distantPast
    }

    /// If not trusted, show at most one in-app alert per launch (no system TCC sheet).
    @discardableResult
    static func ensureTrustedOrGuideUser() -> Bool {
        if isTrusted() { return true }

        // Re-check once more in case Settings was just toggled.
        invalidateCache()
        if isTrusted(forceRecheck: true) { return true }

        if !didOfferSettingsThisLaunch {
            didOfferSettingsThisLaunch = true
            DispatchQueue.main.async {
                presentSettingsAlert()
            }
        }
        return false
    }

    /// Auto-continue / sendPrompt hit AX denial — force a recheck and show the guide again
    /// (reinstall changes code signature; macOS treats MeoCursor as a new app).
    @discardableResult
    static func forceGuideAfterDeniedSend() -> Bool {
        invalidateCache()
        if isTrusted(forceRecheck: true) { return true }
        didOfferSettingsThisLaunch = false
        DispatchQueue.main.async {
            presentSettingsAlert()
        }
        return false
    }

    static func openSystemSettings() {
        // macOS 13+ Privacy → Accessibility. Newer builds still accept this URL.
        let candidates = [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility",
            "x-apple.systempreferences:com.apple.Settings.PrivacySecurity.extension?Privacy_Accessibility",
        ]
        for urlString in candidates {
            if let url = URL(string: urlString), NSWorkspace.shared.open(url) {
                return
            }
        }
        // Fallback: open Privacy & Security root.
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security") {
            NSWorkspace.shared.open(url)
        }
    }

    private static func presentSettingsAlert() {
        // Non-modal: runModal() blocks the portal (toolbar button looks dead, list unusable).
        let alert = NSAlert()
        alert.messageText = "需要「辅助功能 / 设备与数据访问」权限"
        alert.informativeText = """
        MeoCursor 切换 Cursor 窗口需要该权限。

        若系统设置里已经勾选了 MeoCursor 但仍提示：
        1. 打开设置 → 隐私与安全性 → 辅助功能（或设备与数据访问）
        2. 先取消勾选 MeoCursor，再重新勾选
        3. 完全退出 MeoCursor 后重新打开

        （重新安装后签名会变化，系统常会当成新应用，需重新授权一次。）
        """
        alert.alertStyle = .informational
        alert.addButton(withTitle: "打开系统设置")
        alert.addButton(withTitle: "稍后")
        // Never use runModal(): it blocks the portal so toolbar / list look dead.
        // Never sheet onto the borderless toolbar panel — expand/orderOut with an
        // attached sheet crashes AppKit.
        if let host = suitableSheetHost() {
            NSLog("[MeoCursor] presenting Accessibility settings alert (sheet)")
            alert.beginSheetModal(for: host) { response in
                if response == .alertFirstButtonReturn {
                    openSystemSettings()
                }
            }
        } else {
            NSLog("[MeoCursor] Accessibility guide — no sheet host, opening Settings")
            openSystemSettings()
        }
    }

    /// Prefer a visible portal-sized window; skip tiny / hidden HUD hosts.
    private static func suitableSheetHost() -> NSWindow? {
        let ranked = ([NSApp.keyWindow, NSApp.mainWindow] + NSApp.windows)
            .compactMap { $0 }
        var seen = Set<ObjectIdentifier>()
        for win in ranked {
            let id = ObjectIdentifier(win)
            guard seen.insert(id).inserted else { continue }
            guard win.isVisible else { continue }
            guard win.frame.height >= 120, win.frame.width >= 320 else { continue }
            // Borderless HUD panels are not safe sheet hosts.
            if win.styleMask.contains(.borderless), win is NSPanel { continue }
            return win
        }
        return nil
    }
}
