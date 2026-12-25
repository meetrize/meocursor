import AppKit

/// Project wall with list / cards / icons layouts, plus a「历史项目」section.
/// Narrow widths: icon tabs → compact popups → content auto-switches to strip-friendly layout.
final class ProjectWallView: NSView {
    var onSelectProject: ((String) -> Void)?
    /// Send「继续」into that project's Cursor chat input.
    var onContinueProject: ((String) -> Void)?
    /// Close that project's Cursor IDE window.
    var onCloseProject: ((String) -> Void)?
    /// Cursor SCM: AI generate commit message for staged changes.
    var onGenerateCommitMessage: ((String) -> Void)?
    /// Command Palette「Git: Commit All」only (uses message already in the SCM box).
    var onCommitOnly: ((String) -> Void)?
    /// Command Palette「Git: Push」.
    var onCommitAndPush: ((String) -> Void)?
    /// Sequential generate → commit → push.
    var onGenerateCommitPushAll: ((String) -> Void)?
    /// Quick prompt composer → send text into that project's Cursor chat.
    var onSendPromptToProject: ((String, String) -> Void)?
    /// Reveal a transcript session in Finder (from project chat-history panel).
    var onRevealSession: ((TranscriptSession) -> Void)?
    /// Force card status back to idle when scan detection is wrong / sticky.
    var onSetProjectNormal: ((String) -> Void)?
    var onOpenHistoricalProject: ((HistoricalProject) -> Void)?
    /// Remove from MeoCursor historical list only (does not delete files).
    var onHideHistoricalProject: ((HistoricalProject) -> Void)?
    /// Fired after a note is saved/cleared so Bridge can republish snapshot.
    var onProjectNoteChanged: (() -> Void)?
    /// Fired when the「自动继续」switch changes (Preferences already updated).
    var onAutoContinuePreferenceChanged: (() -> Void)?

    private static let compactChromeWidth: CGFloat = 340
    /// Switch segmented tabs to a single layout popup (~100–180pt).
    private static let popupChromeWidth: CGFloat = 180
    /// Hide chrome title; keep only tiny layout/density popups.
    private static let microChromeWidth: CGFloat = 110
    private static let historyRowHeight: CGFloat = 52
    private static let historyGap: CGFloat = 6
    /// Extra *symmetric* inset when content scrolls, so overlay scroller covers
    /// padding instead of card chrome — left/right margins stay equal.
    private static let scrollingEdgeInset: CGFloat = 16
    private static let stripScrollingEdgeInset: CGFloat = 8

    private enum ChromeStyle {
        case regular
        case iconTabs
        case popup
        case micro
    }

    private let layoutControl = NSSegmentedControl()
    private let layoutPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let densityButton = NSPopUpButton(frame: .zero, pullsDown: false)
    private let autoContinueLabel = NSTextField(labelWithString: "自动继续")
    private let autoContinueSwitch = NSSwitch()
    private let scroll = NSScrollView()
    private let document = FlippedClipView()
    private let emptyLabel = NSTextField(wrappingLabelWithString: "")

    private var rows: [CursorProject] = []
    private var historicalRows: [HistoricalProject] = []
    private var feedRows: [TranscriptSession] = []
    private var selectedID: String?
    private var itemViews: [String: NSView] = [:]
    private var historicalViews: [String: NSView] = [:]
    private var historySectionHeader: HistorySectionHeaderView?
    private var historyCollapsed: Bool = Preferences.historicalProjectsCollapsed
    private var lastSignature: String = ""
    private var layoutMode: ProjectWallLayout = Preferences.projectWallLayout
    private var density: ProjectWallDensity = Preferences.projectWallDensity
    private var chromeStyle: ChromeStyle = .regular
    private var presence: CursorPresence = .notRunning
    /// Last width used for effective layout mode/density (forces item rebuild when strip kicks in).
    private var lastEffectiveLayoutKey: String = ""

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Theme.background.cgColor

        layoutControl.segmentCount = ProjectWallLayout.allCases.count
        for (i, mode) in ProjectWallLayout.allCases.enumerated() {
            layoutControl.setLabel(mode.title, forSegment: i)
            layoutControl.setToolTip(mode.title, forSegment: i)
        }
        layoutControl.selectedSegment = ProjectWallLayout.allCases.firstIndex(of: layoutMode) ?? 0
        layoutControl.segmentStyle = .rounded
        layoutControl.target = self
        layoutControl.action = #selector(layoutChanged(_:))
        layoutControl.font = Theme.monoFont(size: 11)
        addSubview(layoutControl)

        layoutPopup.removeAllItems()
        for mode in ProjectWallLayout.allCases {
            layoutPopup.addItem(withTitle: mode.title)
            if #available(macOS 11.0, *),
               let item = layoutPopup.lastItem {
                let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
                item.image = NSImage(systemSymbolName: mode.symbolName, accessibilityDescription: mode.title)?
                    .withSymbolConfiguration(config)
            }
        }
        layoutPopup.selectItem(at: ProjectWallLayout.allCases.firstIndex(of: layoutMode) ?? 0)
        layoutPopup.target = self
        layoutPopup.action = #selector(layoutPopupChanged(_:))
        layoutPopup.font = Theme.monoFont(size: 10)
        layoutPopup.toolTip = "布局"
        layoutPopup.isHidden = true
        addSubview(layoutPopup)

        densityButton.removeAllItems()
        for d in ProjectWallDensity.allCases {
            densityButton.addItem(withTitle: d.title)
        }
        densityButton.selectItem(at: ProjectWallDensity.allCases.firstIndex(of: density) ?? 1)
        densityButton.target = self
        densityButton.action = #selector(densityChanged(_:))
        densityButton.font = Theme.monoFont(size: 11)
        densityButton.toolTip = "显示密度"
        addSubview(densityButton)

        autoContinueLabel.font = Theme.monoFont(size: 11)
        autoContinueLabel.textColor = Theme.secondaryText
        autoContinueLabel.toolTip = "开启后：对话失败时自动向该窗口发送「继续」（开发用）"
        addSubview(autoContinueLabel)

        autoContinueSwitch.state = Preferences.autoContinueOnError ? .on : .off
        autoContinueSwitch.target = self
        autoContinueSwitch.action = #selector(autoContinueToggled(_:))
        autoContinueSwitch.toolTip = "开启后：对话失败时自动向该窗口发送「继续」（开发用）"
        addSubview(autoContinueSwitch)

        document.wantsLayer = true
        document.layer?.backgroundColor = Theme.background.cgColor

        scroll.drawsBackground = true
        scroll.backgroundColor = Theme.background
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.documentView = document
        addSubview(scroll)

        emptyLabel.font = Theme.bodyFont(size: 13)
        emptyLabel.textColor = Theme.secondaryText
        emptyLabel.alignment = .center
        emptyLabel.isHidden = true
        addSubview(emptyLabel)

        applyTabChrome(iconMode: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let style = chromeStyle(for: bounds.width)
        if style != chromeStyle {
            let wasIcon = chromeStyle == .iconTabs
            chromeStyle = style
            let iconMode = style == .iconTabs
            if iconMode != wasIcon {
                applyTabChrome(iconMode: iconMode)
            }
        }

        let pad: CGFloat
        let chromeH: CGFloat
        switch style {
        case .micro:
            // ~100pt: layout + density only; hide auto-continue chrome.
            pad = 4
            chromeH = 28
            layoutControl.isHidden = true
            layoutPopup.isHidden = false
            densityButton.isHidden = false
            autoContinueLabel.isHidden = true
            autoContinueSwitch.isHidden = true
            densityButton.font = Theme.monoFont(size: 9)
            let btnH: CGFloat = 22
            let layoutW: CGFloat = max(28, floor((bounds.width - pad * 3) * 0.55))
            let densityW = max(24, bounds.width - pad * 3 - layoutW)
            let y = bounds.height - chromeH + 3
            layoutPopup.frame = NSRect(x: pad, y: y, width: layoutW, height: btnH)
            densityButton.frame = NSRect(
                x: pad * 2 + layoutW,
                y: y,
                width: densityW,
                height: btnH
            )

        case .popup:
            pad = 6
            chromeH = 30
            layoutControl.isHidden = true
            layoutPopup.isHidden = false
            densityButton.isHidden = false
            autoContinueLabel.isHidden = true
            autoContinueSwitch.isHidden = false
            densityButton.font = Theme.monoFont(size: 10)
            let btnH: CGFloat = 24
            let switchSize = autoContinueSwitch.fittingSize
            let switchW = max(32, switchSize.width)
            let switchH = max(18, switchSize.height)
            let densityW: CGFloat = 52
            let y = bounds.height - 27
            autoContinueSwitch.frame = NSRect(
                x: bounds.width - pad - switchW,
                y: y + (btnH - switchH) / 2,
                width: switchW,
                height: switchH
            )
            densityButton.frame = NSRect(
                x: autoContinueSwitch.frame.minX - 6 - densityW,
                y: y,
                width: densityW,
                height: btnH
            )
            layoutPopup.frame = NSRect(
                x: pad,
                y: y,
                width: max(40, densityButton.frame.minX - pad - 6),
                height: btnH
            )

        case .iconTabs:
            pad = 8
            chromeH = 48
            layoutControl.isHidden = false
            layoutPopup.isHidden = true
            densityButton.isHidden = false
            autoContinueLabel.isHidden = true
            autoContinueSwitch.isHidden = false
            densityButton.font = Theme.monoFont(size: 10)
            let topY = bounds.height - 16
            let switchSize = autoContinueSwitch.fittingSize
            let switchW = max(32, switchSize.width)
            let switchH = max(18, switchSize.height)
            let densityW: CGFloat = 48
            autoContinueSwitch.frame = NSRect(
                x: bounds.width - pad - switchW,
                y: topY - 4,
                width: switchW,
                height: switchH
            )
            densityButton.frame = NSRect(
                x: autoContinueSwitch.frame.minX - 6 - densityW,
                y: topY - 5,
                width: densityW,
                height: 20
            )

            let controlY = bounds.height - 42
            let controlW = max(72, densityButton.frame.minX - pad - 6)
            layoutControl.frame = NSRect(x: pad, y: controlY, width: controlW, height: 22)
            let segW = max(18, floor((controlW - 4) / CGFloat(layoutControl.segmentCount)))
            for i in 0..<layoutControl.segmentCount {
                layoutControl.setWidth(segW, forSegment: i)
            }

        case .regular:
            pad = 16
            chromeH = 36
            layoutControl.isHidden = false
            layoutPopup.isHidden = true
            densityButton.isHidden = false
            autoContinueLabel.isHidden = false
            autoContinueSwitch.isHidden = false
            densityButton.font = Theme.monoFont(size: 11)
            autoContinueLabel.font = Theme.monoFont(size: 11)
            let topY = bounds.height - 30

            let switchSize = autoContinueSwitch.fittingSize
            let switchW = max(36, switchSize.width)
            let switchH = max(20, switchSize.height)
            autoContinueSwitch.frame = NSRect(
                x: bounds.width - 12 - switchW,
                y: topY - 1,
                width: switchW,
                height: switchH
            )

            autoContinueLabel.sizeToFit()
            let labelW = max(48, autoContinueLabel.fittingSize.width)
            autoContinueLabel.frame = NSRect(
                x: autoContinueSwitch.frame.minX - 6 - labelW,
                y: topY + 2,
                width: labelW,
                height: 16
            )

            let densityW: CGFloat = 72
            densityButton.frame = NSRect(
                x: autoContinueLabel.frame.minX - 10 - densityW,
                y: topY - 2,
                width: densityW,
                height: 24
            )

            let controlX = pad
            let controlW = max(160, densityButton.frame.minX - controlX - 8)
            layoutControl.frame = NSRect(x: controlX, y: topY - 2, width: controlW, height: 24)
            let segW = max(40, floor((controlW - 8) / CGFloat(layoutControl.segmentCount)))
            for i in 0..<layoutControl.segmentCount {
                layoutControl.setWidth(segW, forSegment: i)
            }
        }

        scroll.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - chromeH))
        let emptyInset: CGFloat = bounds.width < 120 ? 8 : 24
        emptyLabel.frame = bounds.insetBy(dx: emptyInset, dy: max(CGFloat(40), chromeH + 16))
        relayoutItems()
    }

    private func chromeStyle(for width: CGFloat) -> ChromeStyle {
        if width < Self.microChromeWidth { return .micro }
        if width < Self.popupChromeWidth { return .popup }
        if width < Self.compactChromeWidth { return .iconTabs }
        return .regular
    }

    /// Auto-tighten presentation when the column is a vertical strip (~100pt).
    private func effectiveLayoutMode(for width: CGFloat) -> ProjectWallLayout {
        if width < Self.popupChromeWidth {
            // Cards need horizontal room; strip → icons (or keep icons/list).
            switch layoutMode {
            case .cards: return .icons
            case .list, .icons: return layoutMode
            }
        }
        return layoutMode
    }

    private func effectiveDensity(for width: CGFloat) -> ProjectWallDensity {
        width < Self.popupChromeWidth ? .compact : density
    }

    func apply(_ snapshot: PortalSnapshot) {
        rows = snapshot.projects
        historicalRows = snapshot.historicalProjects
        feedRows = snapshot.feed
        selectedID = snapshot.filteredProjectID
        presence = snapshot.presence
        historyCollapsed = Preferences.historicalProjectsCollapsed
        let wantOn: NSControl.StateValue = Preferences.autoContinueOnError ? .on : .off
        if autoContinueSwitch.state != wantOn {
            autoContinueSwitch.state = wantOn
        }

        if rows.isEmpty && historicalRows.isEmpty {
            emptyLabel.isHidden = false
            scroll.isHidden = true
            switch snapshot.presence {
            case .notRunning:
                emptyLabel.stringValue = "暂无历史项目"
            case .runningNoWorkspace:
                emptyLabel.stringValue = "正在扫描工作区…"
            case .running:
                emptyLabel.stringValue = "暂无打开的项目"
            }
            clearItems()
            lastSignature = ""
            return
        }

        emptyLabel.isHidden = true
        scroll.isHidden = false

        let width = max(bounds.width, 1)
        let effMode = effectiveLayoutMode(for: width)
        let effDensity = effectiveDensity(for: width)
        let signature = rows.map(\.id).joined(separator: "|")
            + "##"
            + historicalRows.map(\.id).joined(separator: "|")
            + "#\(layoutMode.rawValue)#\(density.rawValue)"
            + "#\(effMode.rawValue)#\(effDensity.rawValue)#\(Int(width))"
        if signature != lastSignature {
            rebuildItems()
            lastSignature = signature
        } else {
            refreshItemContent()
        }
        needsLayout = true
    }

    // MARK: - Controls

    private func applyTabChrome(iconMode: Bool) {
        for (i, mode) in ProjectWallLayout.allCases.enumerated() {
            layoutControl.setToolTip(mode.title, forSegment: i)
            if iconMode, #available(macOS 11.0, *) {
                let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
                let image = NSImage(systemSymbolName: mode.symbolName, accessibilityDescription: mode.title)?
                    .withSymbolConfiguration(config)
                layoutControl.setImage(image, forSegment: i)
                layoutControl.setLabel("", forSegment: i)
                layoutControl.setImageScaling(.scaleProportionallyDown, forSegment: i)
            } else {
                layoutControl.setImage(nil, forSegment: i)
                layoutControl.setLabel(mode.title, forSegment: i)
            }
        }
    }

    private func setLayoutMode(_ mode: ProjectWallLayout) {
        layoutMode = mode
        Preferences.projectWallLayout = mode
        layoutControl.selectedSegment = ProjectWallLayout.allCases.firstIndex(of: mode) ?? 0
        layoutPopup.selectItem(at: ProjectWallLayout.allCases.firstIndex(of: mode) ?? 0)
        lastSignature = ""
        rebuildItems()
        needsLayout = true
    }

    @objc private func layoutChanged(_ sender: NSSegmentedControl) {
        let idx = sender.selectedSegment
        guard idx >= 0, idx < ProjectWallLayout.allCases.count else { return }
        setLayoutMode(ProjectWallLayout.allCases[idx])
    }

    @objc private func layoutPopupChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        guard idx >= 0, idx < ProjectWallLayout.allCases.count else { return }
        setLayoutMode(ProjectWallLayout.allCases[idx])
    }

    @objc private func autoContinueToggled(_ sender: NSSwitch) {
        Preferences.autoContinueOnError = (sender.state == .on)
        refreshItemContent()
        onAutoContinuePreferenceChanged?()
    }

    @objc private func densityChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        guard idx >= 0, idx < ProjectWallDensity.allCases.count else { return }
        density = ProjectWallDensity.allCases[idx]
        Preferences.projectWallDensity = density
        lastSignature = ""
        rebuildItems()
        needsLayout = true
    }

    // MARK: - Items

    private func clearItems() {
        document.subviews.forEach { $0.removeFromSuperview() }
        itemViews.removeAll()
        historicalViews.removeAll()
        historySectionHeader = nil
    }

    private func rebuildItems() {
        clearItems()
        historyCollapsed = Preferences.historicalProjectsCollapsed

        let width = max(bounds.width, 1)
        let cellKind = Self.cellKind(for: effectiveLayoutMode(for: width))
        for project in rows {
            let view = makeItemView(kind: cellKind)
            bind(view, project: project)
            document.addSubview(view)
            itemViews[project.id] = view
        }

        if !historicalRows.isEmpty {
            let header = HistorySectionHeaderView(frame: .zero)
            header.onToggle = { [weak self] in
                self?.toggleHistoryCollapsed()
            }
            document.addSubview(header)
            historySectionHeader = header
            refreshHistoryHeader()

            for project in historicalRows {
                let view = makeHistoricalItemView(kind: cellKind)
                let captured = project
                if let clickable = view as? ProjectClickableView {
                    clickable.onClick = { [weak self] in
                        self?.onOpenHistoricalProject?(captured)
                    }
                }
                view.menu = makeHistoricalMenu(project: project)
                applyHistoricalContent(view, project: project)
                view.isHidden = historyCollapsed
                document.addSubview(view)
                historicalViews[project.id] = view
            }
        }

        relayoutItems()
    }

    private func toggleHistoryCollapsed() {
        historyCollapsed.toggle()
        Preferences.historicalProjectsCollapsed = historyCollapsed
        refreshHistoryHeader()
        for view in historicalViews.values {
            view.isHidden = historyCollapsed
        }
        relayoutItems()
        needsLayout = true
    }

    private func refreshHistoryHeader() {
        guard let header = historySectionHeader, !historicalRows.isEmpty else { return }
        let strip = max(bounds.width, 1) < Self.popupChromeWidth
        let base: String
        if case .notRunning = presence {
            base = "历史项目 · 点击用 Cursor 打开"
        } else {
            base = "历史项目"
        }
        let count = historicalRows.count
        let title = historyCollapsed ? "\(base) · \(count)" : base
        header.apply(title: title, collapsed: historyCollapsed, strip: strip)
    }

    private func refreshItemContent() {
        for project in rows {
            guard let view = itemViews[project.id] else { continue }
            applyContent(view, project: project)
            view.menu = makeNoteMenu(projectId: project.id, label: project.label)
        }
        refreshHistoryHeader()
        for project in historicalRows {
            guard let view = historicalViews[project.id] else { continue }
            applyHistoricalContent(view, project: project)
            view.menu = makeHistoricalMenu(project: project)
            view.isHidden = historyCollapsed
        }
    }

    private enum CellKind { case list, card, icon }

    private static func cellKind(for mode: ProjectWallLayout) -> CellKind {
        switch mode {
        case .list: return .list
        case .cards: return .card
        case .icons: return .icon
        }
    }

    private func makeItemView(kind: CellKind) -> NSView {
        switch kind {
        case .list: return ProjectListItemView(frame: .zero)
        case .card: return ProjectCardItemView(frame: .zero)
        case .icon: return ProjectIconItemView(frame: .zero)
        }
    }

    private func makeHistoricalItemView(kind: CellKind) -> NSView {
        switch kind {
        case .list: return HistoricalProjectItemView(frame: .zero)
        case .card: return ProjectCardItemView(frame: .zero)
        case .icon: return ProjectIconItemView(frame: .zero)
        }
    }

    private func applyHistoricalContent(_ view: NSView, project: HistoricalProject) {
        let width = max(bounds.width, 1)
        let strip = width < Self.popupChromeWidth
        if let list = view as? HistoricalProjectItemView {
            list.apply(project)
        } else if let card = view as? ProjectCardItemView {
            card.applyHistorical(project)
        } else if let icon = view as? ProjectIconItemView {
            let dens = effectiveDensity(for: width)
            let tile = strip
                ? min(dens.iconTileSize, max(40, width - 8))
                : dens.iconTileSize
            icon.applyHistorical(project, tileSize: tile, hideName: strip)
        }
    }

    private func bind(_ view: NSView, project: CursorProject) {
        let id = project.id
        let click: () -> Void = { [weak self] in
            self?.applyOptimisticSelection(id)
            self?.onSelectProject?(id)
        }
        let cont: () -> Void = { [weak self] in
            self?.onContinueProject?(id)
        }
        let close: () -> Void = { [weak self] in
            self?.onCloseProject?(id)
        }
        let gen: () -> Void = { [weak self] in
            self?.onGenerateCommitMessage?(id)
        }
        let commit: () -> Void = { [weak self] in
            self?.onCommitOnly?(id)
        }
        let push: () -> Void = { [weak self] in
            self?.onCommitAndPush?(id)
        }
        let allInOne: () -> Void = { [weak self] in
            self?.onGenerateCommitPushAll?(id)
        }
        let compose: () -> Void = { [weak self, weak view] in
            guard let self, let view else { return }
            let anchor: NSView = {
                if let list = view as? ProjectListItemView { return list.composeAnchor }
                if let card = view as? ProjectCardItemView { return card.composeAnchor }
                return view
            }()
            let project = self.rows.first(where: { $0.id == id })
            let label = project.map {
                Preferences.projectDisplayTitle(label: $0.label, projectId: $0.id)
            } ?? id
            ProjectPromptComposerPopover.show(from: anchor, projectLabel: label) { [weak self] text in
                self?.onSendPromptToProject?(id, text)
            }
        }
        let chatHistory: () -> Void = { [weak self, weak view] in
            guard let self, let view else { return }
            let anchor: NSView = {
                if let list = view as? ProjectListItemView { return list.chatHistoryAnchor }
                if let card = view as? ProjectCardItemView { return card.chatHistoryAnchor }
                return view
            }()
            let project = self.rows.first(where: { $0.id == id })
            let label = project?.label ?? id
            let display = project.map {
                Preferences.projectDisplayTitle(label: $0.label, projectId: $0.id)
            } ?? id
            let sessions = self.sessions(forLabel: label)
            ProjectChatHistoryPopover.show(
                from: anchor,
                sessions: sessions,
                projectLabel: display
            ) { [weak self] session in
                self?.onRevealSession?(session)
            }
        }
        if let list = view as? ProjectListItemView {
            list.onClick = click
            list.onContinue = cont
            list.onClose = close
            list.onGenerateCommit = gen
            list.onCommitOnly = commit
            list.onCommitPush = push
            list.onGenerateCommitPushAll = allInOne
            list.onComposePrompt = compose
            list.onShowChatHistory = chatHistory
        } else if let card = view as? ProjectCardItemView {
            card.onClick = click
            card.onContinue = cont
            card.onClose = close
            card.onGenerateCommit = gen
            card.onCommitOnly = commit
            card.onCommitPush = push
            card.onGenerateCommitPushAll = allInOne
            card.onComposePrompt = compose
            card.onShowChatHistory = chatHistory
        } else if let icon = view as? ProjectIconItemView {
            icon.onClick = click
            icon.onContinue = cont
            icon.onClose = close
            icon.onGenerateCommit = gen
            icon.onCommitOnly = commit
            icon.onCommitPush = push
            icon.onGenerateCommitPushAll = allInOne
        }
        view.menu = makeNoteMenu(projectId: project.id, label: project.label)
        applyContent(view, project: project)
    }

    /// Context menu for closed / historical workspaces.
    private func makeHistoricalMenu(project: HistoricalProject) -> NSMenu {
        let menu = NSMenu(title: "历史项目")
        let open = NSMenuItem(
            title: "在 Cursor 中打开",
            action: #selector(openHistoricalFromMenu(_:)),
            keyEquivalent: ""
        )
        open.target = self
        open.representedObject = project.path
        menu.addItem(open)
        menu.addItem(.separator())
        let hasNote = Preferences.projectNote(for: project.id) != nil
        let note = NSMenuItem(
            title: hasNote ? "编辑备注…" : "添加备注…",
            action: #selector(editNoteFromMenu(_:)),
            keyEquivalent: ""
        )
        note.target = self
        note.representedObject = ["id": project.id, "label": project.label]
        menu.addItem(note)
        if hasNote {
            let clear = NSMenuItem(
                title: "清除备注",
                action: #selector(clearNoteFromMenu(_:)),
                keyEquivalent: ""
            )
            clear.target = self
            clear.representedObject = project.id
            menu.addItem(clear)
        }
        menu.addItem(.separator())
        let remove = NSMenuItem(
            title: "从列表删除",
            action: #selector(hideHistoricalFromMenu(_:)),
            keyEquivalent: ""
        )
        remove.target = self
        remove.representedObject = project.path
        remove.toolTip = "仅从 MeoCursor 列表移除，不会删除磁盘上的文件"
        menu.addItem(remove)
        return menu
    }

    private func makeNoteMenu(projectId: String, label: String) -> NSMenu {
        let menu = NSMenu(title: "项目")
        let cont = NSMenuItem(
            title: "发送「继续」",
            action: #selector(continueFromMenu(_:)),
            keyEquivalent: ""
        )
        cont.target = self
        cont.representedObject = projectId
        menu.addItem(cont)
        let closeItem = NSMenuItem(
            title: "关闭 Cursor 窗口",
            action: #selector(closeFromMenu(_:)),
            keyEquivalent: ""
        )
        closeItem.target = self
        closeItem.representedObject = projectId
        menu.addItem(closeItem)
        let genItem = NSMenuItem(
            title: "生成提交消息",
            action: #selector(generateCommitFromMenu(_:)),
            keyEquivalent: ""
        )
        genItem.target = self
        genItem.representedObject = projectId
        let isOpen = rows.contains(where: { $0.id == projectId })
        genItem.isEnabled = isOpen
        menu.addItem(genItem)
        let commitItem = NSMenuItem(
            title: "提交（Git: Commit All）",
            action: #selector(commitOnlyFromMenu(_:)),
            keyEquivalent: ""
        )
        commitItem.target = self
        commitItem.representedObject = projectId
        commitItem.isEnabled = isOpen
        menu.addItem(commitItem)
        let pushItem = NSMenuItem(
            title: "推送（Git: Push）",
            action: #selector(commitPushFromMenu(_:)),
            keyEquivalent: ""
        )
        pushItem.target = self
        pushItem.representedObject = projectId
        pushItem.isEnabled = isOpen
        menu.addItem(pushItem)
        let allItem = NSMenuItem(
            title: "一键：生成 → 提交 → 推送",
            action: #selector(generateCommitPushAllFromMenu(_:)),
            keyEquivalent: ""
        )
        allItem.target = self
        allItem.representedObject = projectId
        allItem.isEnabled = isOpen
        menu.addItem(allItem)
        let normalItem = NSMenuItem(
            title: "置为正常",
            action: #selector(setNormalFromMenu(_:)),
            keyEquivalent: ""
        )
        normalItem.target = self
        normalItem.representedObject = projectId
        let openProject = rows.first(where: { $0.id == projectId })
        // Only meaningful for open cards that are not already idle.
        normalItem.isEnabled = openProject.map { $0.activity != .idle } ?? false
        menu.addItem(normalItem)
        menu.addItem(.separator())
        let hasNote = Preferences.projectNote(for: projectId) != nil
        let item = NSMenuItem(
            title: hasNote ? "编辑备注…" : "添加备注…",
            action: #selector(editNoteFromMenu(_:)),
            keyEquivalent: ""
        )
        item.target = self
        item.representedObject = ["id": projectId, "label": label]
        menu.addItem(item)
        if hasNote {
            let clear = NSMenuItem(
                title: "清除备注",
                action: #selector(clearNoteFromMenu(_:)),
                keyEquivalent: ""
            )
            clear.target = self
            clear.representedObject = projectId
            menu.addItem(clear)
        }
        return menu
    }

    @objc private func continueFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        onContinueProject?(id)
    }

    @objc private func closeFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        onCloseProject?(id)
    }

    @objc private func setNormalFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        onSetProjectNormal?(id)
    }

    @objc private func generateCommitFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        onGenerateCommitMessage?(id)
    }

    @objc private func commitOnlyFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        onCommitOnly?(id)
    }

    @objc private func commitPushFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        onCommitAndPush?(id)
    }

    @objc private func generateCommitPushAllFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        onGenerateCommitPushAll?(id)
    }

    @objc private func editNoteFromMenu(_ sender: NSMenuItem) {
        guard let info = sender.representedObject as? [String: String],
              let id = info["id"],
              let label = info["label"] else { return }
        presentNoteEditor(projectId: id, label: label)
    }

    @objc private func clearNoteFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        Preferences.setProjectNote(nil, for: id)
        refreshItemContent()
        // Refresh menus so titles flip between 添加/编辑
        for project in rows {
            itemViews[project.id]?.menu = makeNoteMenu(projectId: project.id, label: project.label)
        }
        for project in historicalRows {
            historicalViews[project.id]?.menu = makeHistoricalMenu(project: project)
        }
        onProjectNoteChanged?()
    }

    @objc private func openHistoricalFromMenu(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String,
              let project = historicalRows.first(where: { $0.path == path || $0.id == path })
        else { return }
        onOpenHistoricalProject?(project)
    }

    @objc private func hideHistoricalFromMenu(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String,
              let project = historicalRows.first(where: { $0.path == path || $0.id == path })
        else { return }
        onHideHistoricalProject?(project)
    }

    private func refreshMenusAfterNoteChange(projectId: String, label: String) {
        refreshItemContent()
        itemViews[projectId]?.menu = makeNoteMenu(projectId: projectId, label: label)
        if let hist = historicalRows.first(where: { $0.id == projectId }) {
            historicalViews[projectId]?.menu = makeHistoricalMenu(project: hist)
        }
    }

    private func presentNoteEditor(projectId: String, label: String) {
        let alert = NSAlert()
        alert.messageText = "项目备注"
        alert.informativeText = label
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.stringValue = Preferences.projectNote(for: projectId) ?? ""
        field.placeholderString = "例如：客户 A / 主站（留空清除）"
        alert.accessoryView = field
        guard let window = self.window else {
            let code = alert.runModal()
            if code == .alertFirstButtonReturn {
                Preferences.setProjectNote(field.stringValue, for: projectId)
                refreshMenusAfterNoteChange(projectId: projectId, label: label)
                onProjectNoteChanged?()
            }
            return
        }
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            guard response == .alertFirstButtonReturn else { return }
            Preferences.setProjectNote(field.stringValue, for: projectId)
            self.refreshMenusAfterNoteChange(projectId: projectId, label: label)
            self.onProjectNoteChanged?()
        }
        // Focus field after sheet presents
        DispatchQueue.main.async {
            window.makeFirstResponder(field)
        }
    }

    /// Border highlight on the mouse-down path — before ViewModel / AX / scan.
    private func applyOptimisticSelection(_ id: String) {
        let next = (selectedID == id) ? nil : id
        guard next != selectedID else { return }
        selectedID = next
        refreshItemContent()
    }

    private func applyContent(_ view: NSView, project: CursorProject) {
        let selected = selectedID == project.id
        let width = max(bounds.width, 1)
        let effMode = effectiveLayoutMode(for: width)
        let effDensity = effectiveDensity(for: width)
        let strip = width < Self.popupChromeWidth
        if let list = view as? ProjectListItemView {
            let compact = effDensity == .compact || strip
            list.apply(project, selected: selected, compact: compact, strip: strip)
        } else if let card = view as? ProjectCardItemView {
            card.apply(project, selected: selected)
        } else if let icon = view as? ProjectIconItemView {
            let tile = strip
                ? min(effDensity.iconTileSize, max(40, width - 8))
                : effDensity.iconTileSize
            icon.apply(project, selected: selected, tileSize: tile, hideName: strip)
        }
    }

    private func sessions(forLabel label: String) -> [TranscriptSession] {
        let lower = label.lowercased()
        return feedRows.filter {
            $0.projectLabel == label || $0.projectLabel.lowercased() == lower
        }
    }

    /// Visible clip width (prefer contentView — matches the drawable area).
    private func scrollClipWidth() -> CGFloat {
        let clipW = scroll.contentView.bounds.width
        if clipW > 1 { return clipW }
        return max(scroll.bounds.width, bounds.width, 1)
    }

    private func preferredScrollingInset(forClipWidth clipW: CGFloat) -> CGFloat {
        clipW < Self.popupChromeWidth ? Self.stripScrollingEdgeInset : Self.scrollingEdgeInset
    }

    /// - Parameter edgeInset: `nil` = auto (measure, then use symmetric inset if overflowing).
    private func relayoutItems(edgeInset: CGFloat? = nil) {
        let width = scrollClipWidth()
        guard width > 1 else { return }
        guard !rows.isEmpty || !historicalRows.isEmpty else { return }

        let viewH = max(scroll.contentView.bounds.height, 1)
        let insetOverride = edgeInset

        let effMode = effectiveLayoutMode(for: width)
        let effDensity = effectiveDensity(for: width)
        let effKey = "\(effMode.rawValue)|\(effDensity.rawValue)|\(Self.cellKind(for: effMode))"
        if effKey != lastEffectiveLayoutKey {
            lastEffectiveLayoutKey = effKey
            // Cell kind may change when strip forces icons — rebuild item views.
            let needed = Self.cellKind(for: effMode)
            let currentKind: CellKind? = {
                if itemViews.values.first is ProjectListItemView { return .list }
                if itemViews.values.first is ProjectCardItemView { return .card }
                if itemViews.values.first is ProjectIconItemView { return .icon }
                return nil
            }()
            if currentKind != needed, !rows.isEmpty {
                lastSignature = ""
                rebuildItems()
                return
            }
        }

        var openBottom: CGFloat = 8
        if !rows.isEmpty {
            let result = ProjectWallLayoutEngine.layout(
                projects: rows,
                width: width,
                mode: effMode,
                density: effDensity,
                edgeInset: insetOverride
            )

            for item in result.items {
                guard let view = itemViews[item.projectID],
                      let project = rows.first(where: { $0.id == item.projectID })
                else { continue }
                view.frame = item.frame
                view.layoutSubtreeIfNeeded()
                applyContent(view, project: project)
            }

            let visible = Set(result.items.map(\.projectID))
            for (id, view) in itemViews {
                view.isHidden = !visible.contains(id)
            }

            openBottom = result.documentSize.height
        } else {
            for view in itemViews.values {
                view.isHidden = true
            }

            if case .runningNoWorkspace = presence {
                // Keep a short hint above history when Cursor is up but no workspace.
                // (emptyLabel is hidden whenever history exists.)
            }
            openBottom = 8
        }

        var y = openBottom
        if !historicalRows.isEmpty {
            let strip = width < Self.popupChromeWidth
            if !rows.isEmpty {
                y += strip ? 4 : 10
            }
            let sectionInset = insetOverride ?? (strip ? 2 : 12)
            if let section = historySectionHeader {
                refreshHistoryHeader()
                section.frame = NSRect(
                    x: sectionInset,
                    y: y,
                    width: max(0, width - sectionInset * 2),
                    height: strip ? 16 : 20
                )
                y += strip ? 18 : 24
            }

            if historyCollapsed {
                for view in historicalViews.values {
                    view.isHidden = true
                }
                y += strip ? 2 : 4
            } else {
                let histMode: ProjectWallLayout = {
                    switch effMode {
                    case .cards: return .cards
                    case .icons: return .icons
                    case .list: return .list
                    }
                }()
                let histLayout = ProjectWallLayoutEngine.layoutHistorical(
                    ids: historicalRows.map(\.id),
                    width: width,
                    mode: histMode,
                    density: effDensity,
                    edgeInset: insetOverride
                )
                for item in histLayout.items {
                    guard let view = historicalViews[item.projectID],
                          let project = historicalRows.first(where: { $0.id == item.projectID })
                    else { continue }
                    var frame = item.frame
                    frame.origin.y += y
                    view.frame = frame
                    view.isHidden = false
                    view.layoutSubtreeIfNeeded()
                    applyHistoricalContent(view, project: project)
                }
                // layoutHistorical document height includes its own top/bottom pad (~8).
                y += max(histLayout.documentSize.height - 8, 0) + (strip ? 4 : 8)
            }
        }

        // Content overflows → bump *both* side insets equally so overlay scroller
        // eats padding, not card chrome, while left/right stay mirrored.
        if edgeInset == nil, y > viewH + 1 {
            let needed = preferredScrollingInset(forClipWidth: width)
            let defaultInset: CGFloat = width < Self.popupChromeWidth ? 2 : 12
            if needed > defaultInset {
                relayoutItems(edgeInset: needed)
                return
            }
        }

        document.frame = NSRect(
            x: 0,
            y: 0,
            width: width,
            height: max(y, viewH)
        )
    }
}

/// Clickable「历史项目」section header with disclosure chevron.
private final class HistorySectionHeaderView: NSView {
    var onToggle: (() -> Void)?

    private let chevron = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        chevron.imageScaling = .scaleProportionallyDown
        chevron.contentTintColor = Theme.secondaryText
        addSubview(chevron)

        titleLabel.font = Theme.monoFont(size: 11)
        titleLabel.textColor = Theme.secondaryText
        titleLabel.lineBreakMode = .byTruncatingTail
        addSubview(titleLabel)

        toolTip = "点击折叠 / 展开历史项目"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        onToggle?()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    func apply(title: String, collapsed: Bool, strip: Bool) {
        titleLabel.stringValue = title
        titleLabel.font = Theme.monoFont(size: strip ? 9 : 11)
        let symbol = collapsed ? "chevron.right" : "chevron.down"
        if #available(macOS 11.0, *) {
            let config = NSImage.SymbolConfiguration(pointSize: strip ? 8 : 9, weight: .semibold)
            chevron.image = NSImage(systemSymbolName: symbol, accessibilityDescription: collapsed ? "展开" : "折叠")?
                .withSymbolConfiguration(config)
        } else {
            chevron.image = nil
        }
        chevron.contentTintColor = Theme.secondaryText
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        let chevronSize: CGFloat = 10
        let hasChevron = chevron.image != nil
        let chevronW: CGFloat = hasChevron ? chevronSize : 0
        if hasChevron {
            chevron.frame = NSRect(
                x: 0,
                y: (h - chevronSize) / 2,
                width: chevronSize,
                height: chevronSize
            )
        } else {
            chevron.frame = .zero
        }
        let labelX = hasChevron ? chevronW + 4 : 0
        titleLabel.frame = NSRect(
            x: labelX,
            y: 0,
            width: max(0, bounds.width - labelX),
            height: h
        )
    }
}

final class FlippedClipView: NSView {
    override var isFlipped: Bool { true }
}
