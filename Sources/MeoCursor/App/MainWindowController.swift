import AppKit

final class MainWindowController: NSWindowController {
    private let viewModel = PortalViewModel()
    private var portalView: PortalRootView!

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
        // Vertical toolbar strip ≈ traffic-lights width (`PortalWindow` ignores AL inflation).
        window.minSize = NSSize(width: 52, height: 120)
        window.contentMinSize = NSSize(width: 52, height: 120)
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.isReleasedWhenClosed = false
        window.toolbar = nil
        if #available(macOS 11.0, *) {
            window.titlebarSeparatorStyle = .none
        }
        // Keep traffic lights vertically aligned with the slim header strip.
        window.toolbarStyle = .unifiedCompact
        window.setFrameAutosaveName("MeoCursor.MainPortal")

        self.init(window: window)

        let root = PortalRootView(frame: contentRect)
        root.translatesAutoresizingMaskIntoConstraints = true
        root.autoresizingMask = [.width, .height]
        portalView = root
        window.contentView = root

        root.projects.onSelectProject = { [weak self] id in
            // Leave the card mouse-up on the next runloop turn so MeoCursor does not
            // reclaim activation after we hand off to Cursor.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.viewModel.selectProject(id)
                if let err = self.viewModel.lastFocusError {
                    var snap = self.viewModel.snapshot
                    snap.errorMessage = err
                    self.portalView.apply(snap)
                }
            }
        }
        root.projects.onOpenHistoricalProject = { [weak self] project in
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.viewModel.openHistoricalProject(project)
                if let err = self.viewModel.lastFocusError {
                    var snap = self.viewModel.snapshot
                    snap.errorMessage = err
                    self.portalView.apply(snap)
                }
            }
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
                self.portalView.apply(snap)
            }
        }

        viewModel.onChange = { [weak self] snapshot in
            DispatchQueue.main.async {
                self?.portalView.apply(snapshot)
            }
        }

        root.header.onTogglePin = { [weak self] pinned in
            self?.applyPinnedOnTop(pinned, persist: true)
        }
        root.header.onRefresh = { [weak self] in
            self?.menuRefresh(nil)
        }

        restoreOrCenter(window)
        applyPinnedOnTop(Preferences.windowPinnedOnTop, persist: false)
        root.header.setPinned(Preferences.windowPinnedOnTop, notify: false)
    }

    func startMonitoring() {
        viewModel.start()
        portalView.apply(viewModel.snapshot)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Float above other apps when pinned; restore normal window level when unpinned.
    private func applyPinnedOnTop(_ pinned: Bool, persist: Bool) {
        if persist {
            Preferences.windowPinnedOnTop = pinned
        }
        guard let window else { return }
        window.level = pinned ? .floating : .normal
        if pinned {
            window.orderFrontRegardless()
        }
    }

    func stopMonitoring() {
        viewModel.stop()
    }

    @objc func menuRefresh(_ sender: Any?) {
        NSLog("[MeoCursor] manual refresh")
        viewModel.forceScan()
        // Immediate chrome feedback while the async scan runs.
        var snap = viewModel.snapshot
        snap.errorMessage = nil
        portalView.footer.setScanningHint("正在重新检测…")
        portalView.header.flashRefresh()
    }

    private func restoreOrCenter(_ window: NSWindow) {
        // Avoid restoring a zero / off-screen frame from a bad autosave.
        if window.setFrameUsingName("MeoCursor.MainPortal") {
            let frame = window.frame
            let visible = NSScreen.screens.map(\.visibleFrame).first { $0.intersects(frame) }
            if frame.width >= 52, frame.height >= 120, visible != nil {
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
