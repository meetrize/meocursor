import AppKit

/// Menu-bar status item: open projects (focus / continue / close), history, portal.
final class StatusBarController: NSObject, NSMenuDelegate {
    var onSelectProject: ((String) -> Void)?
    var onContinueProject: ((String) -> Void)?
    var onCloseProject: ((String) -> Void)?
    var onOpenHistoricalProject: ((HistoricalProject) -> Void)?
    var onShowPortal: (() -> Void)?

    private var statusItem: NSStatusItem?
    private var projects: [CursorProject] = []
    private var historicalProjects: [HistoricalProject] = []
    private var filteredProjectID: String?
    private var anyBusy = false

    private var spinTimer: Timer?
    private var spinAngle: CGFloat = 0
    private lazy var idleImage: NSImage = Self.makeIdleImage()
    private lazy var busyBaseImage: NSImage = Self.makeBusyBaseImage()

    func install() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.imagePosition = .imageOnly
        item.button?.imageScaling = .scaleProportionallyDown
        item.button?.toolTip = "MeoCursor"
        item.button?.image = idleImage

        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu

        statusItem = item
        refreshIcon()
    }

    func remove() {
        stopSpin()
        if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
        }
        statusItem = nil
    }

    func apply(_ snapshot: PortalSnapshot) {
        projects = snapshot.projects
        historicalProjects = snapshot.historicalProjects
        filteredProjectID = snapshot.filteredProjectID
        let busy = snapshot.kpi.busyCount > 0
            || snapshot.projects.contains(where: \.activity.isBusy)
        if busy != anyBusy {
            anyBusy = busy
            refreshIcon()
        } else if !busy {
            // Keep idle icon in sync if appearance / assets change mid-session.
            statusItem?.button?.image = idleImage
        }
        let busyN = snapshot.kpi.busyCount
        let alertN = snapshot.projects.filter(\.activity.isAlert).count
        let openN = snapshot.kpi.projectCount
        let histN = snapshot.historicalProjects.count
        var tip = "MeoCursor · \(openN) 个打开项目"
        if histN > 0 {
            tip += " · \(histN) 历史"
        }
        if busyN > 0 || alertN > 0 {
            var parts: [String] = ["\(openN) 开"]
            if busyN > 0 { parts.append("\(busyN) 忙") }
            if alertN > 0 { parts.append("\(alertN) 异常") }
            if histN > 0 { parts.append("\(histN) 史") }
            tip = "MeoCursor · " + parts.joined(separator: " / ")
        }
        statusItem?.button?.toolTip = tip
    }

    // MARK: - NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        addSectionHeader(menu, title: "打开中")

        let sorted = ProjectWallLayoutEngine.sort(projects)
        if sorted.isEmpty {
            let empty = NSMenuItem(title: "无打开项目", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            for project in sorted {
                appendOpenProjectItems(project, to: menu)
            }
        }

        menu.addItem(NSMenuItem.separator())
        addSectionHeader(menu, title: "历史项目")

        if historicalProjects.isEmpty {
            let empty = NSMenuItem(title: "暂无历史项目", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            for project in historicalProjects {
                menu.addItem(makeHistoricalItem(project))
            }
        }

        menu.addItem(NSMenuItem.separator())

        let show = NSMenuItem(
            title: "显示 MeoCursor",
            action: #selector(showPortalChosen(_:)),
            keyEquivalent: ""
        )
        show.target = self
        show.isEnabled = true
        menu.addItem(show)
    }

    private func addSectionHeader(_ menu: NSMenu, title: String) {
        if #available(macOS 14.0, *) {
            menu.addItem(.sectionHeader(title: title))
            return
        }
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        menu.addItem(item)
    }

    /// Open project row with focus / continue / close in a submenu.
    /// Colors go through `attributedTitle` — AppKit templates `NSMenuItem.image` and strips color.
    private func appendOpenProjectItems(_ project: CursorProject, to menu: NSMenu) {
        let name = Preferences.projectDisplayTitle(label: project.label, projectId: project.id)
        let plain = "\(name)  ·  \(project.activity.shortLabel)"
        let item = NSMenuItem(title: plain, action: nil, keyEquivalent: "")
        item.isEnabled = true
        item.attributedTitle = Self.statusAttributedTitle(
            name: name,
            status: project.activity.shortLabel,
            color: Theme.activityColor(project.activity)
        )
        item.toolTip = projectActivityTooltip(project)
        if project.id == filteredProjectID {
            item.state = .on
        }

        let sub = NSMenu(title: name)
        sub.autoenablesItems = false

        let focus = NSMenuItem(
            title: "聚焦窗口",
            action: #selector(projectChosen(_:)),
            keyEquivalent: ""
        )
        focus.target = self
        focus.representedObject = project.id
        sub.addItem(focus)

        let cont = NSMenuItem(
            title: "发送「继续」",
            action: #selector(continueChosen(_:)),
            keyEquivalent: ""
        )
        cont.target = self
        cont.representedObject = project.id
        sub.addItem(cont)

        let close = NSMenuItem(
            title: "关闭 Cursor 窗口",
            action: #selector(closeChosen(_:)),
            keyEquivalent: ""
        )
        close.target = self
        close.representedObject = project.id
        sub.addItem(close)

        item.submenu = sub
        menu.addItem(item)
    }

    private func makeHistoricalItem(_ project: HistoricalProject) -> NSMenuItem {
        let name = Preferences.projectDisplayTitle(label: project.label, projectId: project.path)
        let item = NSMenuItem(
            title: name,
            action: #selector(historicalChosen(_:)),
            keyEquivalent: ""
        )
        item.target = self
        item.representedObject = project.path
        item.isEnabled = true
        item.toolTip = project.path
        item.attributedTitle = Self.statusAttributedTitle(
            name: name,
            status: nil,
            color: Theme.secondaryText,
            bullet: "○"
        )
        return item
    }

    /// Colored status mark + title via attachment.
    /// Plain `NSMenuItem.image` is templated by AppKit (colors stripped); attachments keep pixels.
    private static func statusAttributedTitle(
        name: String,
        status: String?,
        color: NSColor,
        bullet: String = "●"
    ) -> NSAttributedString {
        let font = NSFont.menuFont(ofSize: 0)
        let body = NSMutableAttributedString()

        let mark = statusMarkImage(color: color, hollow: bullet == "○")
        let attachment = NSTextAttachment()
        attachment.image = mark
        // Nudge the attachment to optically center with menu text.
        let mid = font.capHeight / 2 - mark.size.height / 2
        attachment.bounds = CGRect(
            x: 0,
            y: mid,
            width: mark.size.width,
            height: mark.size.height
        )
        body.append(NSAttributedString(attachment: attachment))
        body.append(NSAttributedString(
            string: "  ",
            attributes: [.font: font, .foregroundColor: NSColor.labelColor]
        ))

        var text = name
        if let status, !status.isEmpty {
            text += "  ·  \(status)"
        }
        body.append(NSAttributedString(
            string: text,
            attributes: [
                .font: font,
                .foregroundColor: NSColor.labelColor,
            ]
        ))
        return body
    }

    private static func statusMarkImage(color: NSColor, hollow: Bool) -> NSImage {
        let size = NSSize(width: 10, height: 10)
        let img = NSImage(size: size)
        img.lockFocus()
        let inset: CGFloat = hollow ? 1.25 : 0.5
        let rect = NSRect(
            x: inset,
            y: inset,
            width: size.width - inset * 2,
            height: size.height - inset * 2
        )
        let path = NSBezierPath(ovalIn: rect)
        if hollow {
            color.setStroke()
            path.lineWidth = 1.5
            path.stroke()
        } else {
            color.setFill()
            path.fill()
        }
        img.unlockFocus()
        img.isTemplate = false
        return img
    }

    private func projectActivityTooltip(_ project: CursorProject) -> String {
        let name = Preferences.projectDisplayTitle(label: project.label, projectId: project.id)
        if let msg = project.activity.alertMessage, !msg.isEmpty {
            return "\(name)\n\(project.activity.shortLabel)：\(msg)"
        }
        return "\(name) · \(project.activity.shortLabel)"
    }

    @objc private func projectChosen(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        onSelectProject?(id)
    }

    @objc private func continueChosen(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        onContinueProject?(id)
    }

    @objc private func closeChosen(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        onCloseProject?(id)
    }

    @objc private func historicalChosen(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String,
              let project = historicalProjects.first(where: { $0.path == path }) else { return }
        onOpenHistoricalProject?(project)
    }

    @objc private func showPortalChosen(_ sender: Any?) {
        onShowPortal?()
    }

    // MARK: - Icon

    private func refreshIcon() {
        if anyBusy {
            startSpin()
        } else {
            stopSpin()
            statusItem?.button?.image = idleImage
        }
    }

    private func startSpin() {
        if spinTimer == nil {
            spinAngle = 0
            let timer = Timer(timeInterval: 0.07, repeats: true) { [weak self] _ in
                self?.tickSpin()
            }
            RunLoop.main.add(timer, forMode: .common)
            spinTimer = timer
        }
        tickSpin()
    }

    private func stopSpin() {
        spinTimer?.invalidate()
        spinTimer = nil
        spinAngle = 0
    }

    private func tickSpin() {
        guard anyBusy else { return }
        spinAngle -= CGFloat.pi / 8
        if spinAngle <= -CGFloat.pi * 2 {
            spinAngle += CGFloat.pi * 2
        }
        statusItem?.button?.image = Self.rotatedImage(busyBaseImage, angle: spinAngle)
    }

    // MARK: - Images

    private static func makeIdleImage() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        // Asset catalog template (cube + clock), auto-tints with menu bar appearance.
        if let named = NSImage(named: "StatusBarIcon") {
            let img = named.copy() as? NSImage ?? named
            img.size = size
            img.isTemplate = true
            return img
        }
        // Legacy fallback: app logo scaled down.
        if let logo = Bundle.main.url(forResource: "logo", withExtension: "png")
            .flatMap({ NSImage(contentsOf: $0) }) {
            let img = NSImage(size: size)
            img.lockFocus()
            NSGraphicsContext.current?.imageInterpolation = .high
            logo.draw(
                in: NSRect(origin: .zero, size: size),
                from: .zero,
                operation: .copy,
                fraction: 1
            )
            img.unlockFocus()
            img.isTemplate = true
            img.size = size
            return img
        }
        if #available(macOS 11.0, *) {
            let base = NSImage(
                systemSymbolName: "rectangle.3.group",
                accessibilityDescription: "MeoCursor"
            )
            let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
            if let img = base?.withSymbolConfiguration(config) {
                img.isTemplate = true
                return img
            }
        }
        let fallback = NSImage(size: size)
        fallback.isTemplate = true
        return fallback
    }

    private static func makeBusyBaseImage() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        if #available(macOS 11.0, *) {
            let base = NSImage(
                systemSymbolName: "arrow.triangle.2.circlepath",
                accessibilityDescription: "忙碌"
            )
            let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [Theme.busy]))
            if let symbol = base?.withSymbolConfiguration(config) {
                return rasterize(symbol, size: size)
            }
        }
        return rasterizeDot(color: Theme.busy, size: size)
    }

    private static func rasterize(_ image: NSImage, size: NSSize) -> NSImage {
        let out = NSImage(size: size)
        out.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        let srcSize = image.size
        let scale = min(size.width / max(srcSize.width, 1), size.height / max(srcSize.height, 1))
        let drawSize = NSSize(width: srcSize.width * scale, height: srcSize.height * scale)
        let origin = NSPoint(
            x: (size.width - drawSize.width) * 0.5,
            y: (size.height - drawSize.height) * 0.5
        )
        image.draw(in: NSRect(origin: origin, size: drawSize))
        out.unlockFocus()
        out.isTemplate = false
        return out
    }

    private static func rasterizeDot(color: NSColor, size: NSSize) -> NSImage {
        let out = NSImage(size: size)
        out.lockFocus()
        let inset: CGFloat = 2
        let rect = NSRect(
            x: inset,
            y: inset,
            width: size.width - inset * 2,
            height: size.height - inset * 2
        )
        color.setFill()
        NSBezierPath(ovalIn: rect).fill()
        out.unlockFocus()
        out.isTemplate = false
        return out
    }

    private static func rotatedImage(_ image: NSImage, angle: CGFloat) -> NSImage {
        let size = image.size
        let out = NSImage(size: size)
        out.lockFocus()
        let ctx = NSGraphicsContext.current?.cgContext
        ctx?.translateBy(x: size.width * 0.5, y: size.height * 0.5)
        ctx?.rotate(by: angle)
        image.draw(
            in: NSRect(
                x: -size.width * 0.5,
                y: -size.height * 0.5,
                width: size.width,
                height: size.height
            )
        )
        out.unlockFocus()
        out.isTemplate = false
        return out
    }
}
