import AppKit
import Carbon.HIToolbox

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

    /// Switch to strip-friendly layout / force compact density below this width.
    private static let popupChromeWidth: CGFloat = 180
    /// Hide search; keep icon controls only.
    private static let microChromeWidth: CGFloat = 110
    private static let historyRowHeight: CGFloat = 52
    private static let historyGap: CGFloat = 6
    /// Extra *symmetric* inset when content scrolls, so overlay scroller covers
    /// padding instead of card chrome — left/right margins stay equal.
    private static let scrollingEdgeInset: CGFloat = 16
    private static let stripScrollingEdgeInset: CGFloat = 8

    private let searchField = NSSearchField()
    private let layoutControl = NSSegmentedControl()
    private let densityControl = NSSegmentedControl()
    private let autoContinueIcon = NSImageView()
    private let autoContinueSwitch = NSSwitch()
    private let scroll = NSScrollView()
    private let document = FlippedClipView()
    private let emptyLabel = NSTextField(wrappingLabelWithString: "")

    private var allProjects: [CursorProject] = []
    private var allHistorical: [HistoricalProject] = []
    private var rows: [CursorProject] = []
    private var historicalRows: [HistoricalProject] = []
    private var feedRows: [TranscriptSession] = []
    private var searchQuery: String = ""
    private var selectedID: String?
    /// Keyboard highlight while navigating search results (independent of feed `selectedID`).
    private var keyboardFocus: KeyboardNavItem?
    private var itemViews: [String: NSView] = [:]
    private var historicalViews: [String: NSView] = [:]
    private var historySectionHeader: HistorySectionHeaderView?
    private var historyCollapsed: Bool = Preferences.historicalProjectsCollapsed
    private var lastSignature: String = ""
    private var layoutMode: ProjectWallLayout = Preferences.projectWallLayout
    private var density: ProjectWallDensity = Preferences.projectWallDensity
    private var presence: CursorPresence = .notRunning
    /// Last width used for effective layout mode/density (forces item rebuild when strip kicks in).
    private var lastEffectiveLayoutKey: String = ""

    private enum KeyboardNavItem: Equatable {
        case open(String)
        case historical(String)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Theme.background.cgColor

        searchField.placeholderString = "搜索项目"
        searchField.font = Theme.monoFont(size: 11)
        searchField.focusRingType = .exterior
        searchField.sendsSearchStringImmediately = true
        searchField.sendsWholeSearchString = false
        searchField.target = self
        searchField.action = #selector(searchChanged(_:))
        searchField.delegate = self
        searchField.toolTip = "按名称 / 路径 / 备注 / 分支模糊搜索；有结果时回车进入列表，↑↓ 选择，回车打开，Esc 回到搜索"
        addSubview(searchField)

        layoutControl.segmentCount = ProjectWallLayout.allCases.count
        layoutControl.selectedSegment = ProjectWallLayout.allCases.firstIndex(of: layoutMode) ?? 0
        layoutControl.segmentStyle = .rounded
        layoutControl.trackingMode = .selectOne
        layoutControl.controlSize = .small
        layoutControl.target = self
        layoutControl.action = #selector(layoutChanged(_:))
        layoutControl.toolTip = "布局"
        addSubview(layoutControl)

        densityControl.segmentCount = ProjectWallDensity.allCases.count
        densityControl.selectedSegment = ProjectWallDensity.allCases.firstIndex(of: density) ?? 1
        densityControl.segmentStyle = .rounded
        densityControl.trackingMode = .selectOne
        densityControl.controlSize = .small
        densityControl.target = self
        densityControl.action = #selector(densityChanged(_:))
        densityControl.toolTip = "显示密度"
        addSubview(densityControl)

        let autoTip = "开启后：对话失败时自动向该窗口发送「继续」（开发用）"
        autoContinueIcon.imageScaling = .scaleProportionallyDown
        autoContinueIcon.contentTintColor = Theme.secondaryText
        autoContinueIcon.toolTip = autoTip
        if #available(macOS 11.0, *) {
            let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
            autoContinueIcon.image = NSImage(
                systemSymbolName: "arrow.clockwise",
                accessibilityDescription: "自动继续"
            )?.withSymbolConfiguration(config)
        }
        addSubview(autoContinueIcon)

        autoContinueSwitch.controlSize = .mini
        autoContinueSwitch.state = Preferences.autoContinueOnError ? .on : .off
        autoContinueSwitch.target = self
        autoContinueSwitch.action = #selector(autoContinueToggled(_:))
        autoContinueSwitch.toolTip = autoTip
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

        applyIconChrome()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        guard keyboardFocus != nil || !navigableItems().isEmpty else {
            super.keyDown(with: event)
            return
        }
        switch Int(event.keyCode) {
        case kVK_DownArrow:
            moveKeyboardFocus(delta: 1)
        case kVK_UpArrow:
            moveKeyboardFocus(delta: -1)
        case kVK_Return, kVK_ANSI_KeypadEnter:
            activateKeyboardFocusedItem()
        case kVK_Escape:
            returnFocusToSearchField()
        default:
            super.keyDown(with: event)
        }
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        let micro = width < Self.microChromeWidth
        let narrow = width < Self.popupChromeWidth
        let pad: CGFloat = micro ? 4 : (narrow ? 6 : 10)
        let chromeH: CGFloat = 32
        let controlH: CGFloat = 22
        let gap: CGFloat = 4
        let y = bounds.height - chromeH + (chromeH - controlH) / 2

        // Right cluster: layout | density | auto icon + mini switch
        let switchSize = autoContinueSwitch.fittingSize
        let switchW = max(24, switchSize.width)
        let switchH = max(14, switchSize.height)
        let iconSize: CGFloat = 12
        let layoutSegW: CGFloat = micro ? 18 : 22
        let densitySegW: CGFloat = micro ? 18 : 22
        let layoutW = layoutSegW * CGFloat(layoutControl.segmentCount) + 4
        let densityW = densitySegW * CGFloat(densityControl.segmentCount) + 4

        let showAuto = !micro
        let showSearch = !micro
        autoContinueIcon.isHidden = !showAuto
        autoContinueSwitch.isHidden = !showAuto
        searchField.isHidden = !showSearch
        layoutControl.isHidden = false
        densityControl.isHidden = false

        var rightX = width - pad
        if showAuto {
            rightX -= switchW
            autoContinueSwitch.frame = NSRect(
                x: rightX,
                y: y + (controlH - switchH) / 2,
                width: switchW,
                height: switchH
            )
            rightX -= gap + iconSize
            autoContinueIcon.frame = NSRect(
                x: rightX,
                y: y + (controlH - iconSize) / 2,
                width: iconSize,
                height: iconSize
            )
            rightX -= gap
        }

        rightX -= densityW
        densityControl.frame = NSRect(x: rightX, y: y, width: densityW, height: controlH)
        for i in 0..<densityControl.segmentCount {
            densityControl.setWidth(densitySegW, forSegment: i)
        }
        rightX -= gap

        rightX -= layoutW
        layoutControl.frame = NSRect(x: rightX, y: y, width: layoutW, height: controlH)
        for i in 0..<layoutControl.segmentCount {
            layoutControl.setWidth(layoutSegW, forSegment: i)
        }

        if showSearch {
            let searchW = max(56, rightX - pad - gap)
            searchField.frame = NSRect(x: pad, y: y, width: searchW, height: controlH)
        }

        scroll.frame = NSRect(x: 0, y: 0, width: width, height: max(0, bounds.height - chromeH))
        let emptyInset: CGFloat = width < 120 ? 8 : 24
        emptyLabel.frame = bounds.insetBy(dx: emptyInset, dy: max(CGFloat(40), chromeH + 16))
        relayoutItems()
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
        allProjects = snapshot.projects
        allHistorical = snapshot.historicalProjects
        feedRows = snapshot.feed
        selectedID = snapshot.filteredProjectID
        presence = snapshot.presence
        historyCollapsed = Preferences.historicalProjectsCollapsed
        let wantOn: NSControl.StateValue = Preferences.autoContinueOnError ? .on : .off
        if autoContinueSwitch.state != wantOn {
            autoContinueSwitch.state = wantOn
        }

        applySearchFilter(preferSnapshotEmptyCopy: true)
        needsLayout = true
    }

    // MARK: - Controls

    private func applyIconChrome() {
        let config: NSImage.SymbolConfiguration?
        if #available(macOS 11.0, *) {
            config = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
        } else {
            config = nil
        }
        for (i, mode) in ProjectWallLayout.allCases.enumerated() {
            layoutControl.setToolTip(mode.title, forSegment: i)
            layoutControl.setLabel("", forSegment: i)
            if #available(macOS 11.0, *), let config {
                let image = NSImage(systemSymbolName: mode.symbolName, accessibilityDescription: mode.title)?
                    .withSymbolConfiguration(config)
                layoutControl.setImage(image, forSegment: i)
                layoutControl.setImageScaling(.scaleProportionallyDown, forSegment: i)
            }
        }
        for (i, d) in ProjectWallDensity.allCases.enumerated() {
            densityControl.setToolTip(d.title, forSegment: i)
            densityControl.setLabel("", forSegment: i)
            if #available(macOS 11.0, *), let config {
                let image = NSImage(systemSymbolName: d.symbolName, accessibilityDescription: d.title)?
                    .withSymbolConfiguration(config)
                densityControl.setImage(image, forSegment: i)
                densityControl.setImageScaling(.scaleProportionallyDown, forSegment: i)
            }
        }
    }

    private func setLayoutMode(_ mode: ProjectWallLayout) {
        layoutMode = mode
        Preferences.projectWallLayout = mode
        layoutControl.selectedSegment = ProjectWallLayout.allCases.firstIndex(of: mode) ?? 0
        lastSignature = ""
        rebuildItems()
        needsLayout = true
    }

    @objc private func layoutChanged(_ sender: NSSegmentedControl) {
        let idx = sender.selectedSegment
        guard idx >= 0, idx < ProjectWallLayout.allCases.count else { return }
        setLayoutMode(ProjectWallLayout.allCases[idx])
    }

    @objc private func autoContinueToggled(_ sender: NSSwitch) {
        Preferences.autoContinueOnError = (sender.state == .on)
        refreshItemContent()
        onAutoContinuePreferenceChanged?()
    }

    @objc private func densityChanged(_ sender: NSSegmentedControl) {
        let idx = sender.selectedSegment
        guard idx >= 0, idx < ProjectWallDensity.allCases.count else { return }
        density = ProjectWallDensity.allCases[idx]
        Preferences.projectWallDensity = density
        lastSignature = ""
        rebuildItems()
        needsLayout = true
    }

    @objc private func searchChanged(_ sender: NSSearchField) {
        applySearchFilter()
    }

    // MARK: - Search

    private func applySearchFilter(preferSnapshotEmptyCopy: Bool = false) {
        searchQuery = searchField.stringValue
        rows = allProjects.filter { Self.projectMatches($0, query: searchQuery) }
        historicalRows = allHistorical.filter { Self.historicalMatches($0, query: searchQuery) }

        let hasSource = !allProjects.isEmpty || !allHistorical.isEmpty
        let hasVisible = !rows.isEmpty || !historicalRows.isEmpty
        let queryActive = !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        if !hasSource {
            emptyLabel.isHidden = false
            scroll.isHidden = true
            if preferSnapshotEmptyCopy {
                switch presence {
                case .notRunning:
                    emptyLabel.stringValue = "暂无历史项目"
                case .runningNoWorkspace:
                    emptyLabel.stringValue = "正在扫描工作区…"
                case .running:
                    emptyLabel.stringValue = "暂无打开的项目"
                }
            }
            clearKeyboardFocus(refresh: false)
            clearItems()
            lastSignature = ""
            return
        }

        if !hasVisible && queryActive {
            emptyLabel.isHidden = false
            scroll.isHidden = true
            emptyLabel.stringValue = "无匹配项目"
            clearKeyboardFocus(refresh: false)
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
            + "#q:\(searchQuery.lowercased())"
        if signature != lastSignature {
            rebuildItems()
            lastSignature = signature
        } else {
            refreshItemContent()
        }
        revalidateKeyboardFocus()
    }

    private static func projectMatches(_ project: CursorProject, query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return true }
        var fields: [String] = [
            project.label,
            project.id,
            Preferences.projectDisplayTitle(label: project.label, projectId: project.id),
        ]
        if let note = Preferences.projectNote(for: project.id) {
            fields.append(note)
        }
        if let git = project.git {
            fields.append(git.branch)
            fields.append(contentsOf: git.recentCommits.prefix(5).map(\.subject))
        }
        return fields.contains { fuzzyMatch(haystack: $0, needle: q) }
    }

    private static func historicalMatches(_ project: HistoricalProject, query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return true }
        var fields: [String] = [project.label, project.path, project.id]
        if let note = Preferences.projectNote(for: project.id) {
            fields.append(note)
        }
        fields.append(Preferences.projectDisplayTitle(label: project.label, projectId: project.id))
        return fields.contains { fuzzyMatch(haystack: $0, needle: q) }
    }

    /// Case-insensitive substring, else ordered subsequence (typo-tolerant fuzzy).
    private static func fuzzyMatch(haystack: String, needle: String) -> Bool {
        let h = haystack.lowercased()
        let n = needle.lowercased()
        if h.isEmpty { return n.isEmpty }
        if h.contains(n) { return true }
        var idx = h.startIndex
        for ch in n {
            guard let found = h[idx...].firstIndex(of: ch) else { return false }
            idx = h.index(after: found)
        }
        return true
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
                        self?.clearKeyboardFocus(refresh: false)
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
        revalidateKeyboardFocus()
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
        let focused = isKeyboardFocused(.historical(project.id))
        if let list = view as? HistoricalProjectItemView {
            list.apply(project, selected: focused)
        } else if let card = view as? ProjectCardItemView {
            card.applyHistorical(project, selected: focused)
        } else if let icon = view as? ProjectIconItemView {
            let dens = effectiveDensity(for: width)
            let tile = strip
                ? min(dens.iconTileSize, max(40, width - 8))
                : dens.iconTileSize
            icon.applyHistorical(project, tileSize: tile, hideName: strip, selected: focused)
        }
    }

    private func bind(_ view: NSView, project: CursorProject) {
        let id = project.id
        let click: () -> Void = { [weak self] in
            self?.clearKeyboardFocus(refresh: false)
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
        let selected: Bool
        if keyboardFocus != nil {
            selected = isKeyboardFocused(.open(project.id))
        } else {
            selected = selectedID == project.id
        }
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

    // MARK: - Keyboard search navigation

    private func navigableItems() -> [KeyboardNavItem] {
        var items = rows.map { KeyboardNavItem.open($0.id) }
        if !historyCollapsed {
            items += historicalRows.map { KeyboardNavItem.historical($0.id) }
        }
        return items
    }

    private func isKeyboardFocused(_ item: KeyboardNavItem) -> Bool {
        keyboardFocus == item
    }

    private func clearKeyboardFocus(refresh: Bool) {
        guard keyboardFocus != nil else { return }
        keyboardFocus = nil
        if refresh { refreshItemContent() }
    }

    private func revalidateKeyboardFocus() {
        guard let focus = keyboardFocus else { return }
        if !navigableItems().contains(focus) {
            keyboardFocus = nil
            refreshItemContent()
        }
    }

    @discardableResult
    private func focusFirstSearchResult() -> Bool {
        if rows.isEmpty, !historicalRows.isEmpty, historyCollapsed {
            toggleHistoryCollapsed()
        }
        let items = navigableItems()
        guard let first = items.first else { return false }
        setKeyboardFocus(first)
        window?.makeFirstResponder(self)
        return true
    }

    private func setKeyboardFocus(_ item: KeyboardNavItem) {
        guard keyboardFocus != item else {
            scrollKeyboardFocusIntoView()
            return
        }
        keyboardFocus = item
        refreshItemContent()
        scrollKeyboardFocusIntoView()
    }

    private func moveKeyboardFocus(delta: Int) {
        let items = navigableItems()
        guard !items.isEmpty else { return }
        if let focus = keyboardFocus, let idx = items.firstIndex(of: focus) {
            if delta < 0, idx == 0 {
                returnFocusToSearchField()
                return
            }
            let next = min(max(idx + delta, 0), items.count - 1)
            setKeyboardFocus(items[next])
        } else {
            setKeyboardFocus(delta >= 0 ? items[0] : items[items.count - 1])
        }
        window?.makeFirstResponder(self)
    }

    private func activateKeyboardFocusedItem() {
        guard let focus = keyboardFocus else {
            _ = focusFirstSearchResult()
            return
        }
        switch focus {
        case .open(let id):
            clearKeyboardFocus(refresh: false)
            applyOptimisticSelection(id)
            onSelectProject?(id)
        case .historical(let id):
            guard let project = historicalRows.first(where: { $0.id == id }) else { return }
            clearKeyboardFocus(refresh: true)
            onOpenHistoricalProject?(project)
        }
    }

    private func returnFocusToSearchField() {
        clearKeyboardFocus(refresh: true)
        window?.makeFirstResponder(searchField)
    }

    private func scrollKeyboardFocusIntoView() {
        guard let focus = keyboardFocus else { return }
        let view: NSView?
        switch focus {
        case .open(let id):
            view = itemViews[id]
        case .historical(let id):
            view = historicalViews[id]
        }
        guard let view, !view.isHidden else { return }
        let pad = view.bounds.insetBy(dx: -4, dy: -8)
        view.scrollToVisible(pad)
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

extension ProjectWallView: NSSearchFieldDelegate {
    func controlTextDidChange(_ obj: Notification) {
        guard obj.object as? NSSearchField === searchField else { return }
        // Typing refinements drop list focus; Enter can re-enter results.
        clearKeyboardFocus(refresh: false)
        applySearchFilter()
    }

    func control(
        _ control: NSControl,
        textView: NSTextView,
        doCommandBy commandSelector: Selector
    ) -> Bool {
        guard control === searchField else { return false }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            let queryActive = !searchField.stringValue
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .isEmpty
            guard queryActive else { return false }
            return focusFirstSearchResult()
        }
        if commandSelector == #selector(NSResponder.moveDown(_:)) {
            let queryActive = !searchField.stringValue
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .isEmpty
            guard queryActive else { return false }
            return focusFirstSearchResult()
        }
        return false
    }
}
