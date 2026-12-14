import AppKit

/// Compact horizontal HUD content for toolbar mode (hosted in `ToolbarPanel`).
final class ToolbarModeView: NSView {
    static let preferredHeight: CGFloat = 36
    static let minWidth: CGFloat = 280
    static let cornerRadius: CGFloat = 10
    private static let contentInsetX: CGFloat = 12
    static let controlHeight: CGFloat = 24

    var onSelectProject: ((String) -> Void)?
    var onCloseProject: ((String) -> Void)?
    var onOpenHistoricalProject: ((HistoricalProject) -> Void)?
    var onToggleTransparent: ((Bool) -> Void)?
    var onTogglePin: ((Bool) -> Void)?
    var onExpand: (() -> Void)?
    var onHoverWhileTransparent: ((Bool) -> Void)?

    private let openValue = KPIDigitView()
    private let busyValue = KPIDigitView()
    private let historyValue = KPIDigitView()

    private let chipScroll = NSScrollView()
    private let chipStack = NSStackView()
    private let emptyChipsLabel = NSTextField(labelWithString: "无打开项目")
    private let overflowButton = NSButton()

    private let historyButton = NSButton()
    private let transparentButton = NSButton()
    private let pinButton = NSButton()
    private let expandButton = NSButton()

    private let rootStack = NSStackView()
    private var chipViews: [String: ToolbarProjectChipView] = [:]
    private var projects: [CursorProject] = []
    private var historicalProjects: [HistoricalProject] = []
    /// project label → newest sessions (capped), built from the last snapshot feed.
    private var sessionsByLabel: [String: [TranscriptSession]] = [:]
    private var filteredProjectID: String?
    private var isPinned = false
    private var isTransparent = false
    private var overflowProjects: [CursorProject] = []
    private var trackingArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        // Opaque fill + corner radius: window itself is clear, so this is the only silhouette.
        layer?.backgroundColor = Theme.background.cgColor
        layer?.cornerRadius = Self.cornerRadius
        layer?.masksToBounds = true
        if #available(macOS 10.15, *) {
            layer?.cornerCurve = .continuous
        }
        // Avoid a second rectangular stroke from the window chrome; soft edge only on the round layer.
        layer?.borderWidth = 0.5
        layer?.borderColor = Theme.divider.withAlphaComponent(0.55).cgColor

        configureKPILabels()
        configureChipScroll()
        configureActionButtons()

        emptyChipsLabel.font = Theme.monoFont(size: 11)
        emptyChipsLabel.textColor = Theme.secondaryText

        let kpiStack = NSStackView(views: [openValue, busyValue, historyValue])
        kpiStack.orientation = .horizontal
        kpiStack.spacing = 12
        kpiStack.alignment = .centerY

        let actions = NSStackView(views: [
            historyButton, transparentButton, pinButton, expandButton,
        ])
        actions.orientation = .horizontal
        actions.spacing = 4
        actions.alignment = .centerY

        let divider = NSView()
        divider.wantsLayer = true
        divider.layer?.backgroundColor = Theme.divider.cgColor
        divider.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            divider.widthAnchor.constraint(equalToConstant: 1),
            divider.heightAnchor.constraint(equalToConstant: 14),
        ])

        rootStack.orientation = .horizontal
        rootStack.spacing = 10
        rootStack.alignment = .centerY
        rootStack.distribution = .fill
        // Frame-laid out in `layout()` so vertical center cannot drift.
        rootStack.translatesAutoresizingMaskIntoConstraints = true
        addSubview(rootStack)

        for view in [kpiStack, divider, chipScroll, overflowButton, emptyChipsLabel, actions] {
            rootStack.addArrangedSubview(view)
        }

        chipScroll.setContentHuggingPriority(.defaultLow, for: .horizontal)
        chipScroll.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        actions.setContentHuggingPriority(.required, for: .horizontal)
        kpiStack.setContentHuggingPriority(.required, for: .horizontal)

        NSLayoutConstraint.activate([
            chipScroll.heightAnchor.constraint(equalToConstant: Self.controlHeight),
            overflowButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 32),
            overflowButton.heightAnchor.constraint(equalToConstant: Self.controlHeight),
            historyButton.widthAnchor.constraint(equalToConstant: Self.controlHeight),
            historyButton.heightAnchor.constraint(equalToConstant: Self.controlHeight),
            transparentButton.widthAnchor.constraint(equalToConstant: Self.controlHeight),
            transparentButton.heightAnchor.constraint(equalToConstant: Self.controlHeight),
            pinButton.widthAnchor.constraint(equalToConstant: Self.controlHeight),
            pinButton.heightAnchor.constraint(equalToConstant: Self.controlHeight),
            expandButton.widthAnchor.constraint(equalToConstant: Self.controlHeight),
            expandButton.heightAnchor.constraint(equalToConstant: Self.controlHeight),
        ])

        setPinned(Preferences.windowPinnedOnTop, notify: false)
        setTransparent(Preferences.toolbarTransparent, notify: false)
        overflowButton.isHidden = true
        emptyChipsLabel.isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { true }

    override func layout() {
        super.layout()
        let insetX = Self.contentInsetX
        let rowH = Self.controlHeight
        // Default (non-flipped) coords: origin at bottom-left → center the row.
        let y = ((bounds.height - rowH) * 0.5).rounded(.toNearestOrAwayFromZero)
        rootStack.frame = NSRect(
            x: insetX,
            y: y,
            width: max(0, bounds.width - insetX * 2),
            height: rowH
        )
        layoutChipsForAvailableWidth()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        trackingArea = area
        addTrackingArea(area)
    }

    override func mouseEntered(with event: NSEvent) {
        guard isTransparent else { return }
        onHoverWhileTransparent?(true)
    }

    override func mouseExited(with event: NSEvent) {
        ToolbarSessionHoverPanel.shared.hideImmediately()
        guard isTransparent else { return }
        onHoverWhileTransparent?(false)
    }

    func apply(_ snapshot: PortalSnapshot) {
        openValue.stringValue = "\(snapshot.kpi.projectCount)"
        openValue.setTip("打开项目")
        busyValue.stringValue = "\(snapshot.kpi.busyCount)"
        busyValue.setTip("忙碌")
        busyValue.textColor = snapshot.kpi.busyCount > 0 ? Theme.busy : Theme.primaryText
        historyValue.stringValue = "\(snapshot.historicalProjects.count)"
        historyValue.setTip("历史项目")

        historicalProjects = snapshot.historicalProjects
        filteredProjectID = snapshot.filteredProjectID
        projects = Self.sortedForToolbar(snapshot.projects)
        sessionsByLabel = Self.indexRecentSessions(snapshot.feed)
        rebuildChipsIfNeeded()
        refreshChipSelection()
        needsLayout = true
    }

    private static func indexRecentSessions(_ feed: [TranscriptSession]) -> [String: [TranscriptSession]] {
        var map: [String: [TranscriptSession]] = [:]
        map.reserveCapacity(8)
        for session in feed {
            map[session.projectLabel, default: []].append(session)
        }
        for (label, list) in map {
            map[label] = Array(
                list.sorted { $0.modifiedAt > $1.modifiedAt }
                    .prefix(ToolbarSessionHoverPanel.maxSessions)
            )
        }
        return map
    }

    func setPinned(_ pinned: Bool, notify: Bool = true) {
        isPinned = pinned
        refreshPinAppearance()
        if notify { onTogglePin?(pinned) }
    }

    func setTransparent(_ transparent: Bool, notify: Bool = true) {
        isTransparent = transparent
        refreshTransparentAppearance()
        if notify { onToggleTransparent?(transparent) }
    }

    func flashError() {
        layer?.backgroundColor = Theme.liveRed.withAlphaComponent(0.18).cgColor
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
            self?.layer?.backgroundColor = Theme.background.cgColor
        }
    }

    // MARK: - Chips

    private func rebuildChipsIfNeeded() {
        let ids = projects.map(\.id)
        let existing = chipStack.arrangedSubviews.compactMap { ($0 as? ToolbarProjectChipView)?.projectID }
        if existing == ids {
            for project in projects {
                applyChip(chipViews[project.id], project: project)
            }
            emptyChipsLabel.isHidden = !projects.isEmpty
            chipScroll.isHidden = projects.isEmpty
            return
        }

        ToolbarSessionHoverPanel.shared.hideImmediately()
        for view in chipStack.arrangedSubviews {
            chipStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        chipViews.removeAll()

        for project in projects {
            let chip = ToolbarProjectChipView(frame: .zero)
            let id = project.id
            chip.onClick = { [weak self] in
                ToolbarSessionHoverPanel.shared.hideImmediately()
                self?.onSelectProject?(id)
            }
            chip.onClose = { [weak self] in
                ToolbarSessionHoverPanel.shared.hideImmediately()
                self?.onCloseProject?(id)
            }
            applyChip(chip, project: project)
            chipStack.addArrangedSubview(chip)
            chipViews[id] = chip
        }
        emptyChipsLabel.isHidden = !projects.isEmpty
        chipScroll.isHidden = projects.isEmpty
        overflowButton.isHidden = true
        overflowProjects = []
    }

    private func applyChip(_ chip: ToolbarProjectChipView?, project: CursorProject) {
        guard let chip else { return }
        chip.apply(
            project,
            selected: project.id == filteredProjectID,
            recentSessions: sessionsByLabel[project.label] ?? []
        )
    }

    private func refreshChipSelection() {
        for project in projects {
            applyChip(chipViews[project.id], project: project)
        }
    }

    private func layoutChipsForAvailableWidth() {
        guard !projects.isEmpty else {
            overflowButton.isHidden = true
            overflowProjects = []
            return
        }
        for project in projects {
            chipViews[project.id]?.isHidden = false
        }
        chipStack.layoutSubtreeIfNeeded()

        let available = chipScroll.contentView.bounds.width
        guard available > 1 else { return }

        var used: CGFloat = 0
        var overflow: [CursorProject] = []
        let spacing = chipStack.spacing

        for (index, project) in projects.enumerated() {
            guard let chip = chipViews[project.id] else { continue }
            let width = chip.intrinsicContentSize.width
            let gap = index == 0 ? 0 : spacing
            if used + gap + width <= available {
                chip.isHidden = false
                used += gap + width
            } else if overflow.isEmpty && used == 0 {
                chip.isHidden = false
                used += width
            } else {
                chip.isHidden = true
                overflow.append(project)
            }
        }

        overflowProjects = overflow
        overflowButton.isHidden = overflow.isEmpty
        if !overflow.isEmpty {
            overflowButton.title = "+\(overflow.count)"
            overflowButton.toolTip = "其余 \(overflow.count) 个项目"
        }
    }

    private static func sortedForToolbar(_ projects: [CursorProject]) -> [CursorProject] {
        projects.sorted { a, b in
            let wa = activityWeight(a.activity)
            let wb = activityWeight(b.activity)
            if wa != wb { return wa > wb }
            return a.label.localizedCaseInsensitiveCompare(b.label) == .orderedAscending
        }
    }

    private static func activityWeight(_ activity: ProjectActivity) -> Int {
        switch activity {
        case .alert: return 4
        case .busy: return 3
        case .stale: return 2
        case .idle: return 1
        }
    }

    // MARK: - Controls

    private func configureKPILabels() {
        openValue.setFontSize(13)
        busyValue.setFontSize(13)
        historyValue.setFontSize(13)
        openValue.setTip("打开项目")
        busyValue.setTip("忙碌")
        historyValue.setTip("历史项目")
        for value in [openValue, busyValue, historyValue] {
            value.textColor = Theme.primaryText
            NSLayoutConstraint.activate([
                value.heightAnchor.constraint(equalToConstant: Self.controlHeight),
                value.widthAnchor.constraint(greaterThanOrEqualToConstant: 16),
            ])
        }
    }

    private func configureChipScroll() {
        chipStack.orientation = .horizontal
        chipStack.spacing = 6
        chipStack.alignment = .centerY
        chipStack.edgeInsets = NSEdgeInsets(top: 0, left: 2, bottom: 0, right: 2)
        chipStack.translatesAutoresizingMaskIntoConstraints = false

        chipScroll.drawsBackground = false
        chipScroll.hasHorizontalScroller = false
        chipScroll.hasVerticalScroller = false
        chipScroll.horizontalScrollElasticity = .allowed
        chipScroll.verticalScrollElasticity = .none
        chipScroll.borderType = .noBorder
        chipScroll.automaticallyAdjustsContentInsets = false
        chipScroll.contentInsets = NSEdgeInsets()
        chipScroll.scrollerInsets = NSEdgeInsets()
        chipScroll.documentView = chipStack

        let clip = chipScroll.contentView
        clip.drawsBackground = false
        clip.automaticallyAdjustsContentInsets = false
        NSLayoutConstraint.activate([
            chipStack.heightAnchor.constraint(equalToConstant: Self.controlHeight),
            chipStack.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            chipStack.centerYAnchor.constraint(equalTo: clip.centerYAnchor),
        ])
    }

    private func configureActionButtons() {
        configureHistoryButton()
        configureIconToggle(transparentButton, tip: "半透明", action: #selector(transparentClicked(_:)))
        configureIconToggle(pinButton, tip: "钉在最上层", action: #selector(pinClicked(_:)))
        configureIconToggle(expandButton, tip: "恢复完整界面", action: #selector(expandClicked(_:)))
        expandButton.setButtonType(.momentaryChange)
        if #available(macOS 11.0, *) {
            expandButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            expandButton.image = NSImage(
                systemSymbolName: "arrow.up.left.and.arrow.down.right",
                accessibilityDescription: "恢复完整界面"
            )
            expandButton.imagePosition = .imageOnly
            expandButton.imageScaling = .scaleProportionallyDown
        } else {
            expandButton.title = "⊞"
        }

        overflowButton.bezelStyle = .shadowlessSquare
        overflowButton.isBordered = false
        overflowButton.font = Theme.monoFont(size: 12)
        overflowButton.contentTintColor = Theme.secondaryText
        overflowButton.focusRingType = .none
        overflowButton.target = self
        overflowButton.action = #selector(overflowClicked(_:))
    }

    private func configureHistoryButton() {
        historyButton.bezelStyle = .shadowlessSquare
        historyButton.isBordered = false
        historyButton.setButtonType(.momentaryChange)
        historyButton.imagePosition = .imageOnly
        historyButton.imageScaling = .scaleProportionallyDown
        historyButton.focusRingType = .none
        historyButton.target = self
        historyButton.action = #selector(historyClicked(_:))
        historyButton.toolTip = "历史项目"
        historyButton.contentTintColor = Theme.secondaryText
        if #available(macOS 11.0, *) {
            historyButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            historyButton.image = NSImage(
                systemSymbolName: "clock",
                accessibilityDescription: "历史项目"
            )
        } else {
            historyButton.title = "◷"
        }
    }

    private func configureIconToggle(_ button: NSButton, tip: String, action: Selector) {
        button.bezelStyle = .shadowlessSquare
        button.isBordered = false
        button.setButtonType(.toggle)
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleProportionallyDown
        button.focusRingType = .none
        button.target = self
        button.action = action
        button.toolTip = tip
        button.contentTintColor = Theme.secondaryText
        if #available(macOS 11.0, *) {
            button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        }
    }

    private func refreshPinAppearance() {
        let symbol = isPinned ? "pin.fill" : "pin"
        if #available(macOS 11.0, *) {
            pinButton.image = NSImage(
                systemSymbolName: symbol,
                accessibilityDescription: isPinned ? "取消钉住" : "钉在最上层"
            )
        } else {
            pinButton.title = isPinned ? "●" : "○"
        }
        pinButton.contentTintColor = isPinned ? Theme.busy : Theme.secondaryText
        pinButton.state = isPinned ? .on : .off
        pinButton.toolTip = isPinned ? "取消钉住（恢复普通层级）" : "钉在最上层"
    }

    private func refreshTransparentAppearance() {
        let symbol = isTransparent ? "circle.lefthalf.filled" : "circle"
        if #available(macOS 11.0, *) {
            transparentButton.image = NSImage(
                systemSymbolName: symbol,
                accessibilityDescription: isTransparent ? "取消半透明" : "半透明"
            )
        } else {
            transparentButton.title = isTransparent ? "◐" : "○"
        }
        transparentButton.contentTintColor = isTransparent ? Theme.busy : Theme.secondaryText
        transparentButton.state = isTransparent ? .on : .off
        transparentButton.toolTip = isTransparent ? "取消半透明" : "半透明（50%）"
    }

    @objc private func historyClicked(_ sender: NSButton) {
        let menu = NSMenu()
        if historicalProjects.isEmpty {
            let empty = NSMenuItem(title: "暂无历史项目", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            for project in historicalProjects {
                let item = NSMenuItem(
                    title: project.label,
                    action: #selector(historyItemChosen(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = project.path
                item.toolTip = project.path
                menu.addItem(item)
            }
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 2), in: sender)
    }

    @objc private func historyItemChosen(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String,
              let project = historicalProjects.first(where: { $0.path == path }) else { return }
        onOpenHistoricalProject?(project)
    }

    @objc private func overflowClicked(_ sender: NSButton) {
        let menu = NSMenu()
        for project in overflowProjects {
            let item = NSMenuItem(
                title: "\(project.activity.shortLabel)  \(project.label)",
                action: #selector(overflowItemChosen(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = project.id
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 2), in: sender)
    }

    @objc private func overflowItemChosen(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        onSelectProject?(id)
    }

    @objc private func transparentClicked(_ sender: Any?) {
        setTransparent(!isTransparent, notify: true)
    }

    @objc private func pinClicked(_ sender: Any?) {
        setPinned(!isPinned, notify: true)
    }

    @objc private func expandClicked(_ sender: Any?) {
        onExpand?()
    }
}

// MARK: - Project chip

private final class ToolbarProjectChipView: ProjectClickableView {
    private(set) var projectID: String = ""
    private var projectLabel: String = ""
    private var recentSessions: [TranscriptSession] = []
    private let statusMark = BusyStatusView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let closeButton: NSButton
    private var hoverTracking: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        closeButton = ProjectClickableView.makeCloseIconButton(pointSize: 11)
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Theme.panel.cgColor
        layer?.cornerRadius = 5
        layer?.borderWidth = 1
        layer?.borderColor = Theme.divider.cgColor

        nameLabel.font = Theme.titleFont(size: 12)
        nameLabel.textColor = Theme.primaryText
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        closeButton.target = self
        closeButton.action = #selector(closeTapped)

        let stack = NSStackView(views: [statusMark, nameLabel, closeButton])
        stack.orientation = .horizontal
        stack.spacing = 5
        stack.alignment = .centerY
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            statusMark.widthAnchor.constraint(equalToConstant: 12),
            statusMark.heightAnchor.constraint(equalToConstant: 12),
            closeButton.widthAnchor.constraint(equalToConstant: 14),
            closeButton.heightAnchor.constraint(equalToConstant: 14),
            heightAnchor.constraint(equalToConstant: ToolbarModeView.controlHeight),
            widthAnchor.constraint(lessThanOrEqualToConstant: 160),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        let textWidth = nameLabel.intrinsicContentSize.width
        let w = min(160, max(72, 8 + 12 + 5 + textWidth + 5 + 14 + 6))
        return NSSize(width: w, height: ToolbarModeView.controlHeight)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTracking { removeTrackingArea(hoverTracking) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        hoverTracking = area
        addTrackingArea(area)
    }

    override func mouseEntered(with event: NSEvent) {
        ToolbarSessionHoverPanel.shared.scheduleShow(
            sessions: recentSessions,
            projectLabel: projectLabel,
            relativeTo: self
        )
    }

    override func mouseExited(with event: NSEvent) {
        ToolbarSessionHoverPanel.shared.scheduleHide(for: self)
    }

    override func mouseDown(with event: NSEvent) {
        ToolbarSessionHoverPanel.shared.hideImmediately()
        super.mouseDown(with: event)
    }

    func apply(_ project: CursorProject, selected: Bool, recentSessions: [TranscriptSession]) {
        projectID = project.id
        projectLabel = project.label
        self.recentSessions = recentSessions
        nameLabel.stringValue = project.label
        if let msg = project.activity.alertMessage, !msg.isEmpty {
            toolTip = "异常：\(msg)\n点击切换到 Cursor"
        } else {
            toolTip = "点击切换到 Cursor"
        }
        statusMark.apply(activity: project.activity)
        if project.activity.isAlert {
            layer?.borderColor = Theme.alert.withAlphaComponent(selected ? 0.95 : 0.75).cgColor
            layer?.borderWidth = selected ? 1.5 : 1.25
            layer?.backgroundColor = Theme.alert.withAlphaComponent(0.1).cgColor
        } else {
            layer?.borderColor = selected ? Theme.busy.withAlphaComponent(0.7).cgColor : Theme.divider.cgColor
            layer?.borderWidth = selected ? 1.5 : 1
            layer?.backgroundColor = selected
                ? Theme.busy.withAlphaComponent(0.08).cgColor
                : Theme.panel.cgColor
        }
        invalidateIntrinsicContentSize()
    }
}
