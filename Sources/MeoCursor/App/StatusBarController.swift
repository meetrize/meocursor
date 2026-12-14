import AppKit

/// Menu-bar status item: project list + busy spinner when any project is active.
final class StatusBarController: NSObject, NSMenuDelegate {
    var onSelectProject: ((String) -> Void)?
    var onShowPortal: (() -> Void)?

    private var statusItem: NSStatusItem?
    private var projects: [CursorProject] = []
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
        var tip = "MeoCursor · \(openN) 个打开项目"
        if busyN > 0 || alertN > 0 {
            var parts: [String] = ["\(openN) 开"]
            if busyN > 0 { parts.append("\(busyN) 忙") }
            if alertN > 0 { parts.append("\(alertN) 异常") }
            tip = "MeoCursor · " + parts.joined(separator: " / ")
        }
        statusItem?.button?.toolTip = tip
    }

    // MARK: - NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let sorted = ProjectWallLayoutEngine.sort(projects)
        if sorted.isEmpty {
            let empty = NSMenuItem(title: "无打开项目", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            for project in sorted {
                let name = Preferences.projectDisplayTitle(label: project.label, projectId: project.id)
                let title = "\(name)  ·  \(project.activity.shortLabel)"
                let item = NSMenuItem(
                    title: title,
                    action: #selector(projectChosen(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = project.id
                item.isEnabled = true
                item.image = Self.statusDotImage(for: project.activity)
                if project.id == filteredProjectID {
                    item.state = .on
                }
                menu.addItem(item)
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

    @objc private func projectChosen(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        onSelectProject?(id)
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

    private static func statusDotImage(for activity: ProjectActivity) -> NSImage {
        let size = NSSize(width: 12, height: 12)
        if #available(macOS 11.0, *) {
            if activity.isBusy {
                let base = NSImage(
                    systemSymbolName: "arrow.triangle.2.circlepath",
                    accessibilityDescription: activity.shortLabel
                )
                let config = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
                    .applying(NSImage.SymbolConfiguration(paletteColors: [Theme.busy]))
                if let symbol = base?.withSymbolConfiguration(config) {
                    return rasterize(symbol, size: size)
                }
            }
            if activity.isAlert {
                let base = NSImage(
                    systemSymbolName: "exclamationmark.triangle.fill",
                    accessibilityDescription: activity.shortLabel
                )
                let config = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
                    .applying(NSImage.SymbolConfiguration(paletteColors: [Theme.alert]))
                if let symbol = base?.withSymbolConfiguration(config) {
                    return rasterize(symbol, size: size)
                }
            }
        }
        return rasterizeDot(color: Theme.activityColor(activity), size: size)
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
