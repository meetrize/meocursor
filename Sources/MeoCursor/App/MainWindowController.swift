import AppKit

final class MainWindowController: NSWindowController, NSWindowDelegate {
    private let viewModel = PortalViewModel()
    private var portalView: PortalRootView!
    /// Lazily created so AppKit is fully up before the panel exists.
    private var toolbarPanel: ToolbarPanel?
    private var toolbarView: ToolbarModeView? { toolbarPanel?.toolbarView }
    private var statusBar: StatusBarController?
    private var bridgeAgent: BridgeAgent?
    private var remotePanel: RemoteAccessPanelController?
    private var settingsPanel: SettingsPanelController?
    private var remotePrefsObserver: NSObjectProtocol?
    private var hotkeyPrefsObserver: NSObjectProtocol?

    private(set) var displayMode: DisplayMode = .portal
    private var portalFrameBeforeToolbar: NSRect?
    private var hoverOpaqueWhileTransparent = false
    /// True after the global hotkey hides UI; keeps the app alive with no visible windows.
    private(set) var isHiddenByHotkey = false

    convenience init() {
        let contentRect = NSRect(x: 0, y: 0, width: 1280, height: 800)
        let style: NSWindow.StyleMask = [
            .titled,
            .closable,
            .miniaturizable,
            .resizable,
            .fullSizeContentView,
        ]
        let window = PortalWindow(
            contentRect: contentRect,
            styleMask: style,
            backing: .buffered,
            defer: false
        )
        window.title = "MeoCursor"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.backgroundColor = Theme.background
        window.minSize = NSSize(width: 52, height: 120)
        window.contentMinSize = NSSize(width: 52, height: 120)
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.isReleasedWhenClosed = false
        window.toolbar = nil
        if #available(macOS 11.0, *) {
            window.titlebarSeparatorStyle = .none
        }
        window.toolbarStyle = .unifiedCompact
        // Do NOT set frameAutosaveName here — AppKit would immediately restore a
        // previously corrupted tiny frame before we can reject it.

        self.init(window: window)
        window.delegate = self

        let root = PortalRootView(frame: contentRect)
        root.translatesAutoresizingMaskIntoConstraints = true
        root.autoresizingMask = [.width, .height]
        portalView = root
        window.contentView = root

        root.projects.onSelectProject = { [weak self] id in
            self?.viewModel.selectProject(id)
        }
        root.projects.onContinueProject = { [weak self] id in
            guard let self else { return }
            let options = CursorWindowFocuser.SendOptions(
                dismissFirst: false,
                selectAllBeforePaste: true,
                raiseSettle: 0.55
            )
            if let err = self.viewModel.sendPrompt(
                MCConfig.autoContinuePrompt,
                to: id,
                options: options
            ) {
                var snap = self.viewModel.snapshot
                snap.errorMessage = err
                self.applySnapshot(snap)
            }
        }
        root.projects.onCloseProject = { [weak self] id in
            guard let self else { return }
            if let err = self.viewModel.closeProject(id) {
                var snap = self.viewModel.snapshot
                snap.errorMessage = err
                self.applySnapshot(snap)
            }
        }
        root.projects.onSetProjectNormal = { [weak self] id in
            self?.viewModel.setProjectNormal(id)
        }
        root.projects.onGenerateCommitMessage = { [weak self] id in
            self?.viewModel.generateCommitMessage(for: id)
        }
        root.projects.onCommitOnly = { [weak self] id in
            self?.viewModel.commitOnly(for: id)
        }
        root.projects.onCommitAndPush = { [weak self] id in
            self?.viewModel.pushOnly(for: id)
        }
        root.projects.onGenerateCommitPushAll = { [weak self] id in
            self?.viewModel.generateCommitAndPushAll(for: id)
        }
        root.projects.onSendPromptToProject = { [weak self] id, text in
            guard let self else { return }
            if let err = self.viewModel.sendPrompt(text, to: id) {
                var snap = self.viewModel.snapshot
                snap.errorMessage = err
                self.applySnapshot(snap)
            }
        }
        root.projects.onRevealSession = { [weak self] session in
            self?.viewModel.revealInFinder(session)
        }
        root.projects.onOpenHistoricalProject = { [weak self] project in
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.viewModel.openHistoricalProject(project)
                if let err = self.viewModel.lastFocusError {
                    var snap = self.viewModel.snapshot
                    snap.errorMessage = err
                    self.applySnapshot(snap)
                }
            }
        }
        root.projects.onHideHistoricalProject = { [weak self] project in
            self?.viewModel.hideHistoricalProject(project)
        }
        root.projects.onProjectNoteChanged = { [weak self] in
            guard let self else { return }
            self.bridgeAgent?.publishSnapshot(self.viewModel.snapshot)
            self.statusBar?.apply(self.viewModel.snapshot)
        }
        root.projects.onAutoContinuePreferenceChanged = { [weak self] in
            // Preference already written; rescan so pending auto-continue cancels / schedules.
            self?.viewModel.forceScan()
        }
        root.activity.onReveal = { [weak self] session in
            self?.viewModel.revealInFinder(session)
        }
        root.activity.onClearFilter = { [weak self] in
            self?.viewModel.clearFilter()
        }
        root.activity.onSubmitPrompt = { [weak self] text in
            guard let self else { return }
            if let err = self.viewModel.sendPrompt(text) {
                var snap = self.viewModel.snapshot
                snap.errorMessage = err
                self.applySnapshot(snap)
            }
        }

        viewModel.onChange = { [weak self] snapshot in
            if Thread.isMainThread {
                self?.applySnapshot(snapshot)
            } else {
                DispatchQueue.main.async {
                    self?.applySnapshot(snapshot)
                }
            }
        }

        let bar = StatusBarController()
        bar.onSelectProject = { [weak self] id in
            self?.viewModel.selectProject(id)
        }
        bar.onContinueProject = { [weak self] id in
            guard let self else { return }
            let options = CursorWindowFocuser.SendOptions(
                dismissFirst: false,
                selectAllBeforePaste: true,
                raiseSettle: 0.55
            )
            if let err = self.viewModel.sendPrompt(
                MCConfig.autoContinuePrompt,
                to: id,
                options: options
            ) {
                var snap = self.viewModel.snapshot
                snap.errorMessage = err
                self.applySnapshot(snap)
            }
        }
        bar.onCloseProject = { [weak self] id in
            guard let self else { return }
            if let err = self.viewModel.closeProject(id) {
                var snap = self.viewModel.snapshot
                snap.errorMessage = err
                self.applySnapshot(snap)
            }
        }
        bar.onOpenHistoricalProject = { [weak self] project in
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.viewModel.openHistoricalProject(project)
                if let err = self.viewModel.lastFocusError {
                    var snap = self.viewModel.snapshot
                    snap.errorMessage = err
                    self.applySnapshot(snap)
                }
            }
        }
        bar.onShowPortal = { [weak self] in
            self?.handleReopen()
        }
        bar.install()
        statusBar = bar

        root.header.onTogglePin = { [weak self] pinned in
            self?.applyPinnedOnTop(pinned, persist: true)
            self?.toolbarView?.setPinned(pinned, notify: false)
        }
        root.header.onRefresh = { [weak self] in
            self?.menuRefresh(nil)
        }
        root.header.onEnterToolbarMode = { [weak self] in
            NSLog("[MeoCursor] header toolbar button clicked")
            self?.enterToolbarMode()
        }

        restoreOrCenter(window)
        // Enable autosave only after a known-good frame is applied.
        window.setFrameAutosaveName("MeoCursor.MainPortal")
        window.saveFrame(usingName: "MeoCursor.MainPortal")
        applyPinnedOnTop(Preferences.windowPinnedOnTop, persist: false)
        root.header.setPinned(Preferences.windowPinnedOnTop, notify: false)

        remotePrefsObserver = NotificationCenter.default.addObserver(
            forName: .meoRemotePrefsChanged,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let restart = (note.userInfo?["restart"] as? Bool) ?? false
            let urlChanged = (note.userInfo?["urlChanged"] as? Bool) ?? false
            if urlChanged {
                self?.bridgeAgent?.clearCredentials()
            }
            self?.syncBridgeWithPreferences(forceRestart: restart)
        }

        installToggleWindowHotkey()
        hotkeyPrefsObserver = NotificationCenter.default.addObserver(
            forName: .meoHotkeyPrefsChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.installToggleWindowHotkey()
        }
    }

    /// Keep running when portal/toolbar are ordered out (hotkey hide / toolbar mode).
    var shouldKeepAliveWithoutWindows: Bool {
        isHiddenByHotkey || displayMode == .toolbar
    }

    private func installToggleWindowHotkey() {
        let center = GlobalHotkeyCenter.shared
        center.onPressed = { [weak self] in
            self?.toggleWindowVisibility()
        }
        center.register(Preferences.toggleWindowHotkey)
    }

    /// Global hotkey:
    /// - hidden → show + front
    /// - visible but behind another app → raise to front
    /// - already frontmost → hide
    func toggleWindowVisibility() {
        if isUICurrentlyVisible && isMeoCursorFrontmost {
            hideUIForHotkey()
        } else {
            showUIFromHotkey()
        }
    }

    private var isUICurrentlyVisible: Bool {
        if displayMode == .toolbar {
            return toolbarPanel?.isVisible == true
        }
        guard let window else { return false }
        return window.isVisible && !window.isMiniaturized
    }

    /// Frontmost means MeoCursor is the active app (our UI is what the user is in).
    /// Visible-but-behind Cursor/others → `NSApp.isActive == false`.
    private var isMeoCursorFrontmost: Bool {
        NSApp.isActive
    }

    private func hideUIForHotkey() {
        isHiddenByHotkey = true
        if displayMode == .toolbar {
            toolbarPanel?.orderOut(nil)
        } else {
            window?.orderOut(nil)
        }
        debugLog("hotkey hide mode=\(displayMode.rawValue)")
    }

    private func showUIFromHotkey() {
        let raising = isUICurrentlyVisible
        isHiddenByHotkey = false
        handleReopen()
        debugLog("hotkey \(raising ? "raise" : "show") mode=\(displayMode.rawValue)")
    }

    /// Call once from AppDelegate after the run loop is ready.
    func presentInitialUI() {
        // Always start in portal so the project list is visible and interactive.
        displayMode = .portal
        // Re-apply a sane frame after AppKit frame-autosave may have restored a tiny size.
        if let window {
            enforceUsablePortalFrame(window)
        }
        window?.makeKeyAndOrderFront(nil)
        let portalFrame = window.map { NSStringFromRect($0.frame) } ?? "?"
        debugLog("presentInitialUI prefs.displayMode=\(Preferences.displayMode.rawValue) portalFrame=\(portalFrame)")

        // Defer monitoring so first paint is never blocked by the scan pump.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.startMonitoring()
            self.debugLog("monitoring started projects=\(self.viewModel.snapshot.projects.count)")
            if Preferences.displayMode == .toolbar {
                self.enterToolbarMode(persist: false, restoreToolbarFrame: true)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                    self?.recoverIfToolbarInvisible()
                }
            }
        }
    }

    private func enforceUsablePortalFrame(_ window: NSWindow) {
        let frame = window.frame
        guard frame.width < 400 || frame.height < 300 else { return }
        debugLog("rejecting tiny portal frame \(NSStringFromRect(frame))")
        let target = usablePortalFrame()
        window.setFrame(target, display: true)
        window.saveFrame(usingName: "MeoCursor.MainPortal")
    }

    private func debugLog(_ message: String) {
        let line = "[MeoCursor] \(message)"
        NSLog("%@", line)
        fputs(line + "\n", stderr)
        fflush(stderr)
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/MeoCursor-debug.log")
        let stamped = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
        if let data = stamped.data(using: .utf8) {
            if FileManager.default.fileExists(atPath: url.path) {
                if let handle = try? FileHandle(forWritingTo: url) {
                    defer { try? handle.close() }
                    try? handle.seekToEnd()
                    try? handle.write(contentsOf: data)
                }
            } else {
                try? FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    /// Dock / app reopen: never leave the user with zero visible UI.
    func handleReopen() {
        isHiddenByHotkey = false
        if displayMode == .toolbar {
            if let panel = toolbarPanel {
                panel.present()
            } else {
                NSLog("[MeoCursor] reopen: toolbar missing — restoring portal")
                exitToolbarMode()
            }
        } else {
            window?.deminiaturize(nil)
            window?.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    private func ensureToolbarPanel() -> ToolbarPanel {
        if let toolbarPanel { return toolbarPanel }
        let panel = ToolbarPanel()
        panel.delegate = self
        panel.toolbarView.onSelectProject = { [weak self] id in
            guard let self else { return }
            self.viewModel.selectProject(id)
            // AX guide no longer sheets onto the toolbar; surface focus errors on the HUD.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.displayMode == .toolbar else { return }
                if let err = self.viewModel.lastFocusError, !err.isEmpty {
                    self.toolbarView?.flashError()
                }
            }
        }
        panel.toolbarView.onCloseProject = { [weak self] id in
            guard let self else { return }
            if let err = self.viewModel.closeProject(id) {
                var snap = self.viewModel.snapshot
                snap.errorMessage = err
                self.applySnapshot(snap)
                if self.displayMode == .toolbar {
                    self.toolbarView?.flashError()
                }
            }
        }
        panel.toolbarView.onOpenHistoricalProject = { [weak self] project in
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.viewModel.openHistoricalProject(project)
                if let err = self.viewModel.lastFocusError, !err.isEmpty {
                    self.toolbarView?.flashError()
                }
            }
        }
        panel.toolbarView.onTogglePin = { [weak self] pinned in
            self?.applyPinnedOnTop(pinned, persist: true)
            self?.portalView.header.setPinned(pinned, notify: false)
        }
        panel.toolbarView.onToggleTransparent = { [weak self] transparent in
            self?.applyToolbarTransparency(transparent, persist: true)
        }
        panel.toolbarView.onExpand = { [weak self] in
            self?.exitToolbarMode()
        }
        panel.toolbarView.onHoverWhileTransparent = { [weak self] hovering in
            self?.applyHoverOpaque(hovering)
        }
        panel.toolbarView.setPinned(Preferences.windowPinnedOnTop, notify: false)
        toolbarPanel = panel
        return panel
    }

    func startMonitoring() {
        viewModel.start()
        applySnapshot(viewModel.snapshot)
        syncBridgeWithPreferences()
    }

    func stopMonitoring() {
        persistToolbarFrameIfNeeded()
        GlobalHotkeyCenter.shared.unregister()
        GlobalHotkeyCenter.shared.onPressed = nil
        bridgeAgent?.stop()
        bridgeAgent = nil
        statusBar?.remove()
        statusBar = nil
        viewModel.stop()
        if let remotePrefsObserver {
            NotificationCenter.default.removeObserver(remotePrefsObserver)
            self.remotePrefsObserver = nil
        }
        if let hotkeyPrefsObserver {
            NotificationCenter.default.removeObserver(hotkeyPrefsObserver)
            self.hotkeyPrefsObserver = nil
        }
    }

    func menuSettings(_ sender: Any?) {
        if settingsPanel == nil {
            settingsPanel = SettingsPanelController()
        }
        settingsPanel?.showWindow(nil)
        settingsPanel?.window?.center()
        settingsPanel?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func menuRemoteAccess(_ sender: Any?) {
        if remotePanel == nil {
            remotePanel = RemoteAccessPanelController(bridge: bridgeAgent)
        }
        // Opening the panel should also kick a reconnect if remote is enabled.
        if Preferences.remoteEnabled {
            syncBridgeWithPreferences(forceRestart: bridgeAgent != nil)
        }
        remotePanel?.attachBridge(bridgeAgent)
        remotePanel?.showWindow(nil)
        remotePanel?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func syncBridgeWithPreferences(forceRestart: Bool = false) {
        debugLog(
            "syncBridge enabled=\(Preferences.remoteEnabled) restart=\(forceRestart) url=\(Preferences.relayBaseURL) hasAgent=\(bridgeAgent != nil)"
        )
        if Preferences.remoteEnabled {
            if bridgeAgent == nil {
                let agent = BridgeAgent(viewModel: viewModel)
                bridgeAgent = agent
                remotePanel?.attachBridge(agent)
                agent.start()
            } else if forceRestart {
                bridgeAgent?.restart()
            } else {
                bridgeAgent?.start()
            }
        } else {
            bridgeAgent?.stop()
        }
        remotePanel?.attachBridge(bridgeAgent)
    }

    private func applyPinnedOnTop(_ pinned: Bool, persist: Bool) {
        if persist {
            Preferences.windowPinnedOnTop = pinned
        }
        let level: NSWindow.Level = pinned ? .floating : .normal
        window?.level = level
        toolbarPanel?.level = (pinned || displayMode == .toolbar) ? .floating : .normal
        if pinned {
            if displayMode == .toolbar {
                toolbarPanel?.orderFrontRegardless()
            } else {
                window?.orderFrontRegardless()
            }
        }
    }

    func menuRefresh(_ sender: Any?) {
        NSLog("[MeoCursor] manual refresh — forceScan")
        if displayMode == .portal {
            portalView.footer.setScanningHint("正在重新检测…")
            portalView.header.flashRefresh()
        }
        // Clear sticky error chrome immediately, then force a full re-detect
        // (growth baselines reset + immediate scan, not waiting for the 1s timer).
        var snap = viewModel.snapshot
        snap.errorMessage = nil
        applySnapshot(snap)
        viewModel.forceScan()
    }

    @objc func menuToggleToolbarMode(_ sender: Any?) {
        if displayMode == .toolbar {
            exitToolbarMode()
        } else {
            enterToolbarMode()
        }
    }

    /// Self-test: click-style project selects then expand (repro for expand crash).
    func runToolbarExpandCrashRepro() {
        let ids = viewModel.snapshot.projects.map(\.id)
        for id in ids.prefix(3) {
            viewModel.selectProject(id)
        }
        // Match user timing: AX / sheet may schedule on next turns.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.exitToolbarMode()
            NSLog("[MeoCursor] TEST expand after selects — still alive mode=%@", self?.displayMode.rawValue ?? "?")
        }
    }

    func validateToolbarMenuItem(_ item: NSMenuItem) {
        item.state = displayMode == .toolbar ? .on : .off
    }

    // MARK: - Display mode

    func enterToolbarMode(persist: Bool = true, restoreToolbarFrame: Bool = true) {
        guard let window else { return }

        // Already in toolbar: re-present panel (fixes "button does nothing" when state desynced).
        if displayMode == .toolbar {
            let panel = ensureToolbarPanel()
            panel.present()
            window.orderOut(nil)
            recoverIfToolbarInvisible()
            return
        }

        if window.styleMask.contains(.fullScreen) {
            window.toggleFullScreen(nil)
        }

        portalFrameBeforeToolbar = window.frame
        if window.frame.height >= 200 {
            window.saveFrame(usingName: "MeoCursor.MainPortal")
        }

        let panel = ensureToolbarPanel()
        let screen = window.screen ?? NSScreen.main
        var frame: NSRect
        if restoreToolbarFrame, let saved = Preferences.toolbarFrame {
            frame = normalizedToolbarFrame(saved, on: screen)
        } else {
            frame = defaultToolbarFrame(on: screen)
            frame.origin.x = window.frame.midX - frame.width / 2
            if let visible = screen?.visibleFrame {
                frame.origin.y = min(
                    window.frame.maxY - frame.height,
                    visible.maxY - frame.height - 8
                )
            }
            frame = normalizedToolbarFrame(frame, on: screen)
        }

        panel.setToolbarFrame(frame, display: true)
        panel.alphaValue = Preferences.toolbarTransparent ? 0.5 : 1.0
        panel.toolbarView.setTransparent(Preferences.toolbarTransparent, notify: false)
        panel.toolbarView.setPinned(Preferences.windowPinnedOnTop, notify: false)
        panel.toolbarView.apply(viewModel.snapshot)

        displayMode = .toolbar
        if persist {
            Preferences.displayMode = .toolbar
        }
        applyPinnedOnTop(Preferences.windowPinnedOnTop, persist: false)

        // Present panel, then hide portal. Verify shortly after — never stay with zero UI.
        panel.present()
        window.orderOut(nil)
        NSApp.activate(ignoringOtherApps: true)
        debugLog(
            "toolbar presented frame=\(NSStringFromRect(panel.frame)) visible=\(panel.isVisible) alpha=\(panel.alphaValue) portalVisible=\(window.isVisible)"
        )
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.recoverIfToolbarInvisible()
        }
    }

    func exitToolbarMode() {
        persistToolbarFrameIfNeeded()
        ToolbarSessionHoverPanel.shared.hideImmediately()

        displayMode = .portal
        Preferences.displayMode = .portal

        hoverOpaqueWhileTransparent = false
        if let panel = toolbarPanel {
            // Must end sheets before orderOut — project clicks can attach an AX sheet.
            panel.dismissAttachedSheetIfNeeded()
            panel.alphaValue = 1.0
            panel.orderOut(nil)
        }

        guard let window else { return }
        if let sheet = window.attachedSheet {
            window.endSheet(sheet)
        }
        let target = usablePortalFrame()
        window.setFrame(target, display: true, animate: false)

        applyPinnedOnTop(Preferences.windowPinnedOnTop, persist: false)
        portalView.header.setPinned(Preferences.windowPinnedOnTop, notify: false)
        portalView.apply(viewModel.snapshot)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        NSLog("[MeoCursor] restored portal frame=%@", NSStringFromRect(window.frame))
    }

    private func recoverIfToolbarInvisible() {
        guard displayMode == .toolbar else { return }
        guard let panel = toolbarPanel else {
            debugLog("toolbar panel missing — falling back to portal")
            exitToolbarMode()
            return
        }
        let frame = panel.frame
        let onScreen = NSScreen.screens.contains { $0.frame.intersects(frame) }
        // Clear / non-opaque HUDs can briefly report isVisible=false while still on-screen;
        // treat a sane frame + windowNumber as present.
        let listed = panel.windowNumber > 0
        let ok = listed
            && onScreen
            && frame.height >= 20
            && frame.width >= ToolbarModeView.minWidth
        debugLog(
            "recover check visible=\(panel.isVisible) listed=\(listed) onScreen=\(onScreen) frame=\(NSStringFromRect(frame)) screens=\(NSScreen.screens.count)"
        )
        if ok {
            if !panel.isVisible || panel.alphaValue < 0.05 {
                panel.present()
            }
            return
        }
        debugLog("toolbar invisible/offscreen — falling back to portal")
        exitToolbarMode()
    }

    private func usablePortalFrame() -> NSRect {
        if let target = portalFrameBeforeToolbar, target.width >= 400, target.height >= 300 {
            return target
        }
        if let window, window.setFrameUsingName("MeoCursor.MainPortal") {
            let frame = window.frame
            if frame.width >= 400, frame.height >= 300 {
                return frame
            }
        }
        var frame = NSRect(x: 0, y: 0, width: 1280, height: 800)
        if let screen = NSScreen.main {
            let visible = screen.visibleFrame
            frame.origin = NSPoint(
                x: visible.midX - frame.width / 2,
                y: visible.midY - frame.height / 2
            )
        }
        return frame
    }

    private func defaultToolbarFrame(on screen: NSScreen?) -> NSRect {
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let width = min(920, max(ToolbarModeView.minWidth, visible.width - 48))
        let height = ToolbarModeView.preferredHeight
        return NSRect(
            x: visible.midX - width / 2,
            y: visible.maxY - height - 12,
            width: width,
            height: height
        )
    }

    private func normalizedToolbarFrame(_ frame: NSRect, on screen: NSScreen?) -> NSRect {
        var rect = frame
        let h = ToolbarModeView.preferredHeight
        if abs(rect.height - h) > 0.5 {
            rect.origin.y += rect.height - h
            rect.size.height = h
        }
        rect.size.width = max(rect.width, ToolbarModeView.minWidth)
        if let visible = screen?.visibleFrame {
            if rect.maxX > visible.maxX { rect.origin.x = visible.maxX - rect.width }
            if rect.minX < visible.minX { rect.origin.x = visible.minX }
            if rect.maxY > visible.maxY { rect.origin.y = visible.maxY - rect.height }
            if rect.minY < visible.minY { rect.origin.y = visible.minY }
        }
        return rect
    }

    private func applyToolbarTransparency(_ transparent: Bool, persist: Bool) {
        if persist {
            Preferences.toolbarTransparent = transparent
        }
        guard displayMode == .toolbar, let panel = toolbarPanel else { return }
        hoverOpaqueWhileTransparent = false
        panel.alphaValue = transparent ? 0.5 : 1.0
    }

    private func applyHoverOpaque(_ hovering: Bool) {
        guard displayMode == .toolbar,
              Preferences.toolbarTransparent,
              let panel = toolbarPanel else { return }
        hoverOpaqueWhileTransparent = hovering
        panel.alphaValue = hovering ? 1.0 : 0.5
    }

    private func persistToolbarFrameIfNeeded() {
        guard displayMode == .toolbar, let panel = toolbarPanel else { return }
        Preferences.toolbarFrame = panel.frame
    }

    private func applySnapshot(_ snapshot: PortalSnapshot) {
        // Always keep portal painted so a desynced visible portal never shows an empty wall.
        portalView.apply(snapshot)
        if displayMode == .toolbar {
            toolbarView?.apply(snapshot)
        }
        statusBar?.apply(snapshot)
        bridgeAgent?.publishSnapshot(snapshot)
    }

    // MARK: - NSWindowDelegate

    func windowDidResize(_ notification: Notification) {
        guard let win = notification.object as? NSWindow, win === toolbarPanel else { return }
        persistToolbarFrameIfNeeded()
    }

    func windowDidMove(_ notification: Notification) {
        guard let win = notification.object as? NSWindow, win === toolbarPanel else { return }
        persistToolbarFrameIfNeeded()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === toolbarPanel {
            exitToolbarMode()
            return false
        }
        return true
    }

    private func restoreOrCenter(_ window: NSWindow) {
        if window.setFrameUsingName("MeoCursor.MainPortal") {
            let frame = window.frame
            let visible = NSScreen.screens.map(\.visibleFrame).first { $0.intersects(frame) }
            if frame.width >= 400, frame.height >= 300, visible != nil {
                return
            }
        }
        window.setFrame(NSRect(x: 0, y: 0, width: 1280, height: 800), display: false)
        if let screen = NSScreen.main {
            let visible = screen.visibleFrame
            let size = window.frame.size
            window.setFrameOrigin(NSPoint(
                x: visible.midX - size.width / 2,
                y: visible.midY - size.height / 2
            ))
        } else {
            window.center()
        }
    }
}
