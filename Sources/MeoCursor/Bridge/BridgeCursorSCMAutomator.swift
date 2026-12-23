import AppKit
import ApplicationServices
import Foundation

/// Best-effort SCM automation for Cursor Source Control.
///
/// Generate / Commit both go through Command Palette with exact titles:
///   「Generate Commit Message」→ wait → 「Git: Commit All」→ push.
/// Never falls back to `git commit -m` with MeoCursor status text.
enum BridgeCursorSCMAutomator {
    enum SCMError: LocalizedError, Equatable {
        case needsAccessibility
        case noWindow
        case uiNotFound
        case timeout
        case nothingStaged
        case commitUnverified
        case pushFailed(String)
        case sparkleFailed(String)

        var code: String {
            switch self {
            case .needsAccessibility: return "needs_accessibility"
            case .noWindow: return "no_matching_window"
            case .uiNotFound: return "scm_ui_not_found"
            case .timeout: return "scm_ui_not_found"
            case .nothingStaged: return "nothing_staged"
            case .commitUnverified: return "commit_failed"
            case .pushFailed: return "push_failed"
            case .sparkleFailed: return "scm_ui_not_found"
            }
        }

        var errorDescription: String? {
            switch self {
            case .needsAccessibility: return "需要辅助功能权限"
            case .noWindow: return "找不到对应 Cursor 窗口"
            case .uiNotFound: return "未找到 Cursor SCM 生成/提交控件"
            case .timeout: return "等待生成提交消息超时"
            case .nothingStaged: return "没有可提交的变更"
            case .commitUnverified: return "未能验证新提交"
            case .pushFailed(let detail): return "推送失败：\(detail)"
            case .sparkleFailed(let detail): return detail
            }
        }
    }

    /// Focus workspace → Command Palette →「Generate Commit Message」.
    static func generateCommitMessage(
        projectLabel: String,
        root: URL,
        completion: @escaping (Result<String, SCMError>) -> Void
    ) {
        _ = root
        let finish: (Result<String, SCMError>) -> Void = { result in
            DispatchQueue.main.async { completion(result) }
        }

        DispatchQueue.main.async {
            if !AccessibilityPermission.ensureTrustedOrGuideUser() {
                finish(.failure(.needsAccessibility))
                return
            }
            let focus = CursorWindowFocuser.focusWorkspace(
                label: projectLabel,
                shouldFocusAIInput: false
            )
            switch focus {
            case .focused(let title):
                guard let app = cursorApp() else {
                    finish(.failure(.noWindow))
                    return
                }
                yieldToCursor(app)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    yieldToCursor(app)
                    runPaletteCommand("Generate Commit Message") {
                        NSLog("[MeoCursor] SCM: Generate Commit Message via palette (window=%@)", title)
                        finish(.success("已执行 Generate Commit Message，请查看提交框"))
                    }
                }
            case .needsAccessibility:
                finish(.failure(.needsAccessibility))
            default:
                finish(.failure(.noWindow))
            }
        }
    }

    /// Focus workspace and run Command Palette「Git: Commit All」(uses message already in SCM box).
    static func commitViaPalette(
        projectLabel: String,
        root: URL,
        completion: @escaping (Result<[String: Any], SCMError>) -> Void
    ) {
        let before = BridgeGitService.runGit(root: root, args: ["rev-parse", "HEAD"])?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        DispatchQueue.main.async {
            if !AccessibilityPermission.ensureTrustedOrGuideUser() {
                completion(.failure(.needsAccessibility))
                return
            }
            let focus = CursorWindowFocuser.focusWorkspace(
                label: projectLabel,
                shouldFocusAIInput: false
            )
            switch focus {
            case .focused:
                guard let app = cursorApp() else {
                    completion(.failure(.noWindow))
                    return
                }
                yieldToCursor(app)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    yieldToCursor(app)
                    runPaletteCommand("Git: Commit All") {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                            let after = BridgeGitService.runGit(root: root, args: ["rev-parse", "HEAD"])?
                                .trimmingCharacters(in: .whitespacesAndNewlines)
                            guard let after, after != before else {
                                completion(.failure(.commitUnverified))
                                return
                            }
                            let short = BridgeGitService.shortHead(root) ?? String(after.prefix(7))
                            let message = BridgeGitService.currentMessage(root) ?? ""
                            let branch = BridgeGitService.runGit(
                                root: root,
                                args: ["rev-parse", "--abbrev-ref", "HEAD"]
                            )?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                            completion(.success([
                                "mode": "cursor_scm",
                                "commitHash": short,
                                "message": message,
                                "branch": branch,
                            ]))
                        }
                    }
                }
            case .needsAccessibility:
                completion(.failure(.needsAccessibility))
            default:
                completion(.failure(.noWindow))
            }
        }
    }

    /// Focus workspace and run Command Palette「Git: Push」.
    static func pushViaPalette(
        projectLabel: String,
        root: URL,
        completion: @escaping (Result<[String: Any], SCMError>) -> Void
    ) {
        DispatchQueue.main.async {
            if !AccessibilityPermission.ensureTrustedOrGuideUser() {
                completion(.failure(.needsAccessibility))
                return
            }
            let focus = CursorWindowFocuser.focusWorkspace(
                label: projectLabel,
                shouldFocusAIInput: false
            )
            switch focus {
            case .focused:
                guard let app = cursorApp() else {
                    completion(.failure(.noWindow))
                    return
                }
                yieldToCursor(app)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    yieldToCursor(app)
                    runPaletteCommand("Git: Push") {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            let short = BridgeGitService.shortHead(root) ?? ""
                            let message = BridgeGitService.currentMessage(root) ?? ""
                            let branch = BridgeGitService.runGit(
                                root: root,
                                args: ["rev-parse", "--abbrev-ref", "HEAD"]
                            )?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                            completion(.success([
                                "mode": "cursor_scm",
                                "pushMode": "palette_git_push",
                                "commitHash": short,
                                "message": message,
                                "branch": branch,
                            ]))
                        }
                    }
                }
            case .needsAccessibility:
                completion(.failure(.needsAccessibility))
            default:
                completion(.failure(.noWindow))
            }
        }
    }

    /// 1) Palette generate → 2) wait for AI message → 3) palette「Git: Commit All」→ 4) push.
    /// Does **not** call `git commit -m` (avoids committing MeoCursor status strings).
    static func generateCommitAndPush(
        projectLabel: String,
        root: URL,
        completion: @escaping (Result<[String: Any], SCMError>) -> Void
    ) {
        let before = BridgeGitService.runGit(root: root, args: ["rev-parse", "HEAD"])?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        generateCommitMessage(projectLabel: projectLabel, root: root) { genResult in
            if case .failure(let err) = genResult {
                completion(.failure(err))
                return
            }

            guard let app = cursorApp() else {
                completion(.failure(.noWindow))
                return
            }

            // Let Cursor AI fill the SCM message box before committing.
            DispatchQueue.main.asyncAfter(deadline: .now() + 8.0) {
                yieldToCursor(app)
                runPaletteCommand("Git: Commit All") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                        let after = BridgeGitService.runGit(root: root, args: ["rev-parse", "HEAD"])?
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        guard let after, after != before else {
                            completion(.failure(.commitUnverified))
                            return
                        }
                        if let err = BridgeGitService.pushLocal(root: root) {
                            completion(.failure(.pushFailed(err)))
                            return
                        }
                        let short = BridgeGitService.shortHead(root) ?? String(after.prefix(7))
                        let message = BridgeGitService.currentMessage(root) ?? ""
                        let branch = BridgeGitService.runGit(
                            root: root,
                            args: ["rev-parse", "--abbrev-ref", "HEAD"]
                        )?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        completion(.success([
                            "mode": "cursor_scm",
                            "pushMode": "local_git",
                            "commitHash": short,
                            "message": message,
                            "branch": branch,
                        ]))
                    }
                }
            }
        }
    }

    /// Legacy Bridge entry: generate + palette commit (no push).
    static func generateAndCommit(projectLabel: String, root: URL) -> Result<[String: Any], SCMError> {
        guard Preferences.remoteAllowGitCommit else {
            return .failure(.uiNotFound)
        }
        let before = BridgeGitService.runGit(root: root, args: ["rev-parse", "HEAD"])?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let sem = DispatchSemaphore(value: 0)
        var genErr: SCMError?
        generateCommitMessage(projectLabel: projectLabel, root: root) { result in
            if case .failure(let e) = result { genErr = e }
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 20)
        if let genErr {
            return .failure(genErr)
        }
        Thread.sleep(forTimeInterval: 8)
        let keySem = DispatchSemaphore(value: 0)
        DispatchQueue.main.async {
            if let app = cursorApp() {
                yieldToCursor(app)
                runPaletteCommand("Git: Commit All") {
                    keySem.signal()
                }
            } else {
                keySem.signal()
            }
        }
        _ = keySem.wait(timeout: .now() + 6)
        Thread.sleep(forTimeInterval: 1.2)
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

    // MARK: - Keyboard helpers

    /// ⌘⇧P (command palette) → type `>Command Title` → Enter.
    /// Types via Unicode CGEvents (no clipboard) so we never paste stale pasteboard text.
    private static func runPaletteCommand(_ title: String, then: @escaping () -> Void) {
        sendKey(keyCode: 0x35) // Escape — dismiss leftover UI
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            // Must physically press modifiers; flag-only ⌘⇧P often becomes ⌘P (file picker).
            sendKeyChord(keyCode: 0x23, flags: [.maskCommand, .maskShift]) // ⌘⇧P
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                let query = title.hasPrefix(">") ? title : ">\(title)"
                // Select existing `>` then replace with full query.
                sendKeyChord(keyCode: 0x00, flags: [.maskCommand]) // ⌘A
                usleep(40_000)
                typeUnicode(query)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    sendKey(keyCode: 36) // Return
                    NSLog("[MeoCursor] SCM: palette ran «%@»", query)
                    then()
                }
            }
        }
    }

    /// Insert text without touching the system clipboard (avoids ⌘V racing stale pasteboard).
    private static func typeUnicode(_ text: String) {
        let src = CGEventSource(stateID: .hidSystemState)
        var utf16 = Array(text.utf16)
        guard !utf16.isEmpty else { return }
        utf16.withUnsafeMutableBufferPointer { buf in
            guard let base = buf.baseAddress,
                  let down = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: true),
                  let up = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: false)
            else { return }
            down.keyboardSetUnicodeString(stringLength: buf.count, unicodeString: base)
            up.keyboardSetUnicodeString(stringLength: buf.count, unicodeString: base)
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        }
    }

    private static func sendKey(keyCode: CGKeyCode, flags: CGEventFlags = []) {
        sendKeyChord(keyCode: keyCode, flags: flags)
    }

    /// Post modifier key-downs first so Electron/Cursor sees real ⌘/⇧ (not flag-only).
    private static func sendKeyChord(keyCode: CGKeyCode, flags: CGEventFlags) {
        let src = CGEventSource(stateID: .hidSystemState)
        let wantCmd = flags.contains(.maskCommand)
        let wantShift = flags.contains(.maskShift)
        let wantOpt = flags.contains(.maskAlternate)
        let wantCtrl = flags.contains(.maskControl)

        func postModifier(_ code: CGKeyCode, down: Bool, held: CGEventFlags) {
            guard let ev = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down) else { return }
            ev.flags = held
            ev.post(tap: .cghidEventTap)
        }

        var held: CGEventFlags = []
        if wantCtrl {
            held.insert(.maskControl)
            postModifier(0x3B, down: true, held: held) // kVK_Control
        }
        if wantOpt {
            held.insert(.maskAlternate)
            postModifier(0x3A, down: true, held: held) // kVK_Option
        }
        if wantShift {
            held.insert(.maskShift)
            postModifier(0x38, down: true, held: held) // kVK_Shift
        }
        if wantCmd {
            held.insert(.maskCommand)
            postModifier(0x37, down: true, held: held) // kVK_Command
        }

        usleep(8_000)
        if let down = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: true),
           let up = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: false)
        {
            down.flags = held
            up.flags = held
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        }
        usleep(8_000)

        if wantCmd {
            held.remove(.maskCommand)
            postModifier(0x37, down: false, held: held)
        }
        if wantShift {
            held.remove(.maskShift)
            postModifier(0x38, down: false, held: held)
        }
        if wantOpt {
            held.remove(.maskAlternate)
            postModifier(0x3A, down: false, held: held)
        }
        if wantCtrl {
            held.remove(.maskControl)
            postModifier(0x3B, down: false, held: held)
        }
    }

    private static func cursorApp() -> NSRunningApplication? {
        let running = NSWorkspace.shared.runningApplications
        if let byID = running.first(where: { $0.bundleIdentifier == CursorWindowFocuser.cursorBundleID }) {
            return byID
        }
        return running.first(where: { $0.localizedName == "Cursor" })
    }

    private static func yieldToCursor(_ app: NSRunningApplication) {
        for window in NSApp.windows where window.isVisible {
            window.resignKey()
            window.orderBack(nil)
        }
        if #available(macOS 14.0, *) {
            NSApp.yieldActivation(to: app)
            app.activate(from: .current)
        } else {
            app.activate(options: [.activateAllWindows])
        }
    }
}
