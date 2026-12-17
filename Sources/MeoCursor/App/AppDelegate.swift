import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var mainWindowController: MainWindowController?
    private var didBootstrap = false

    private func bootTrace(_ message: String) {
        let line = "\(message)\n"
        fputs(line, stderr)
        fflush(stderr)
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/MeoCursor-boot.log")
        guard let data = line.data(using: .utf8) else { return }
        if FileManager.default.fileExists(atPath: url.path),
           let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url, options: .atomic)
        }
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        bootTrace("willFinishLaunching")
        // Safety net: some launch paths never deliver didFinishLaunching after our
        // toolbar-panel experiments. Bootstrap on the next turn if needed.
        DispatchQueue.main.async { [weak self] in
            self?.bootTrace("main.async after willFinish")
            self?.bootstrapIfNeeded(source: "async-after-willFinish")
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        bootTrace("didFinishLaunching begin")
        bootstrapIfNeeded(source: "didFinishLaunching")
    }

    private func bootstrapIfNeeded(source: String) {
        guard !didBootstrap else {
            bootTrace("bootstrap skipped (\(source)) — already done")
            return
        }
        didBootstrap = true
        bootTrace("bootstrap begin (\(source))")

        NSApp.appearance = NSAppearance(named: .aqua)
        FontRegistration.registerBundledFonts()
        installMainMenu()
        bootTrace("menu installed")

        let controller = MainWindowController()
        mainWindowController = controller
        bootTrace("MainWindowController ready")

        controller.presentInitialUI()
        bootTrace("presentInitialUI returned")

        NSApp.activate(ignoringOtherApps: true)
        let summary = ProcessScanner.debugSummary()
        NSLog("[MeoCursor] launch %@", summary)

        // Automated self-test:
        // MEOCURSOR_TEST_TOOLBAR=1 — enter toolbar, select projects, expand (crash repro).
        if ProcessInfo.processInfo.environment["MEOCURSOR_TEST_TOOLBAR"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.bootTrace("TEST enter toolbar via menuToggle")
                self?.mainWindowController?.menuToggleToolbarMode(nil)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
                self?.bootTrace("TEST select projects then expand")
                self?.mainWindowController?.runToolbarExpandCrashRepro()
            }
        }

        bootTrace("launch done")
    }

    func applicationWillTerminate(_ notification: Notification) {
        mainWindowController?.stopMonitoring()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        if mainWindowController?.shouldKeepAliveWithoutWindows == true {
            return false
        }
        return true
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        mainWindowController?.handleReopen()
        return true
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        false
    }

    func application(_ app: NSApplication, shouldRestoreSecureApplicationState coder: NSCoder) -> Bool {
        false
    }

    func application(_ app: NSApplication, shouldSaveSecureApplicationState coder: NSCoder) -> Bool {
        false
    }

    // Older AppKit restoration hooks (still consulted on some macOS builds).
    @objc func application(_ app: NSApplication, shouldRestoreApplicationState coder: NSCoder) -> Bool {
        false
    }

    @objc func application(_ app: NSApplication, shouldSaveApplicationState coder: NSCoder) -> Bool {
        false
    }

    @objc func menuRefresh(_ sender: Any?) {
        mainWindowController?.menuRefresh(sender)
    }

    @objc func menuToggleToolbarMode(_ sender: Any?) {
        mainWindowController?.menuToggleToolbarMode(sender)
    }

    @objc func menuRemoteAccess(_ sender: Any?) {
        mainWindowController?.menuRemoteAccess(sender)
    }

    @objc func menuSettings(_ sender: Any?) {
        mainWindowController?.menuSettings(sender)
    }

    @objc func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(menuToggleToolbarMode(_:)) {
            mainWindowController?.validateToolbarMenuItem(menuItem)
            return true
        }
        return true
    }

    private func installMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenuItem.submenu = appMenu
        appMenu.addItem(
            withTitle: "关于 MeoCursor",
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        )
        appMenu.addItem(NSMenuItem.separator())
        let settingsItem = NSMenuItem(
            title: "设置…",
            action: #selector(menuSettings(_:)),
            keyEquivalent: ","
        )
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "隐藏 MeoCursor", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = NSMenuItem(
            title: "隐藏其他",
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h"
        )
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthers)
        appMenu.addItem(
            withTitle: "显示全部",
            action: #selector(NSApplication.unhideAllApplications(_:)),
            keyEquivalent: ""
        )
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "退出 MeoCursor", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "编辑")
        editMenuItem.submenu = editMenu
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redo)
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "删除", action: #selector(NSText.delete(_:)), keyEquivalent: "")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let viewMenuItem = NSMenuItem()
        mainMenu.addItem(viewMenuItem)
        let viewMenu = NSMenu(title: "显示")
        viewMenuItem.submenu = viewMenu
        let refreshItem = NSMenuItem(
            title: "立即刷新",
            action: #selector(menuRefresh(_:)),
            keyEquivalent: "r"
        )
        refreshItem.target = self
        viewMenu.addItem(refreshItem)
        let toolbarItem = NSMenuItem(
            title: "工具条模式",
            action: #selector(menuToggleToolbarMode(_:)),
            keyEquivalent: "t"
        )
        toolbarItem.keyEquivalentModifierMask = [.command, .shift]
        toolbarItem.target = self
        viewMenu.addItem(toolbarItem)
        viewMenu.addItem(NSMenuItem.separator())
        viewMenu.addItem(
            withTitle: "进入全屏",
            action: #selector(NSWindow.toggleFullScreen(_:)),
            keyEquivalent: "f"
        )

        let remoteMenuItem = NSMenuItem()
        mainMenu.addItem(remoteMenuItem)
        let remoteMenu = NSMenu(title: "远程")
        remoteMenuItem.submenu = remoteMenu
        let remoteAccessItem = NSMenuItem(
            title: "远程访问…",
            action: #selector(menuRemoteAccess(_:)),
            keyEquivalent: "r"
        )
        remoteAccessItem.keyEquivalentModifierMask = [.command, .shift]
        remoteAccessItem.target = self
        remoteMenu.addItem(remoteAccessItem)

        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "窗口")
        windowMenuItem.submenu = windowMenu
        windowMenu.addItem(withTitle: "关闭", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(NSMenuItem.separator())
        windowMenu.addItem(
            withTitle: "将全部置于顶层",
            action: #selector(NSApplication.arrangeInFront(_:)),
            keyEquivalent: ""
        )
        NSApp.windowsMenu = windowMenu
        NSApp.mainMenu = mainMenu
    }
}
