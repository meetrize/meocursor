import AppKit

/// Project wall with list / cards / icons / board layouts, plus a「历史项目」section.
/// Narrow widths switch layout tabs to icons and restack the chrome so it does not crowd.
final class ProjectWallView: NSView {
    var onSelectProject: ((String) -> Void)?
    var onOpenHistoricalProject: ((HistoricalProject) -> Void)?

    private static let compactChromeWidth: CGFloat = 340
    private static let historyRowHeight: CGFloat = 52
    private static let historyGap: CGFloat = 6

    private let titleLabel = NSTextField(labelWithString: "项目")
    private let layoutControl = NSSegmentedControl()
    private let densityButton = NSPopUpButton(frame: .zero, pullsDown: false)
    private let scroll = NSScrollView()
    private let document = FlippedClipView()
    private let emptyLabel = NSTextField(wrappingLabelWithString: "")

    private var rows: [CursorProject] = []
    private var historicalRows: [HistoricalProject] = []
    private var selectedID: String?
    private var itemViews: [String: NSView] = [:]
    private var historicalViews: [String: HistoricalProjectItemView] = [:]
    private var headerLabels: [NSTextField] = []
    private var historySectionLabel: NSTextField?
    private var lastSignature: String = ""
    private var layoutMode: ProjectWallLayout = Preferences.projectWallLayout
    private var density: ProjectWallDensity = Preferences.projectWallDensity
    private var usesIconTabs = false
    private var presence: CursorPresence = .notRunning

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Theme.background.cgColor

        titleLabel.font = Theme.monoFont(size: 11)
        titleLabel.textColor = Theme.secondaryText
        addSubview(titleLabel)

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
        let compact = bounds.width < Self.compactChromeWidth
        if compact != usesIconTabs {
            usesIconTabs = compact
            applyTabChrome(iconMode: compact)
        }

        let pad: CGFloat = compact ? 10 : 16
        let chromeH: CGFloat
        if compact {
            // Two-row chrome: title + density on top, icon tabs below — avoids crowding.
            chromeH = 52
            let topY = bounds.height - 18
            titleLabel.font = Theme.monoFont(size: 10)
            titleLabel.sizeToFit()
            let titleW = max(28, titleLabel.fittingSize.width)
            titleLabel.frame = NSRect(x: pad, y: topY - 2, width: titleW, height: 14)

            let densityW: CGFloat = 56
            densityButton.frame = NSRect(
                x: bounds.width - pad - densityW,
                y: topY - 6,
                width: densityW,
                height: 22
            )

            let controlY = bounds.height - 46
            let controlX = pad
            let controlW = max(120, bounds.width - pad * 2)
            layoutControl.frame = NSRect(x: controlX, y: controlY, width: controlW, height: 24)
            let segW = max(28, floor((controlW - 8) / CGFloat(layoutControl.segmentCount)))
            for i in 0..<layoutControl.segmentCount {
                layoutControl.setWidth(segW, forSegment: i)
            }
        } else {
            chromeH = 36
            let topY = bounds.height - 30
            titleLabel.font = Theme.monoFont(size: 11)
            titleLabel.sizeToFit()
            let titleW = max(32, titleLabel.fittingSize.width)
            // Sit title left; tabs take remaining space before density.
            titleLabel.frame = NSRect(x: pad, y: topY + 2, width: titleW, height: 16)

            let densityW: CGFloat = 72
            densityButton.frame = NSRect(
                x: bounds.width - 12 - densityW,
                y: topY - 2,
                width: densityW,
                height: 24
            )

            let controlX = titleLabel.frame.maxX + 12
            let controlW = max(160, densityButton.frame.minX - controlX - 8)
            layoutControl.frame = NSRect(x: controlX, y: topY - 2, width: controlW, height: 24)
            let segW = max(40, floor((controlW - 8) / CGFloat(layoutControl.segmentCount)))
            for i in 0..<layoutControl.segmentCount {
                layoutControl.setWidth(segW, forSegment: i)
            }
        }

        scroll.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - chromeH))
        emptyLabel.frame = bounds.insetBy(dx: 24, dy: max(60, chromeH + 24))
        relayoutItems()
    }

    func apply(_ snapshot: PortalSnapshot) {
        rows = snapshot.projects
        historicalRows = snapshot.historicalProjects
        selectedID = snapshot.filteredProjectID
        presence = snapshot.presence

        if rows.isEmpty && historicalRows.isEmpty {
            emptyLabel.isHidden = false
            scroll.isHidden = true
            switch snapshot.presence {
            case .notRunning:
                emptyLabel.stringValue = "未检测到 Cursor"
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

        let signature = rows.map(\.id).joined(separator: "|")
            + "##"
            + historicalRows.map(\.id).joined(separator: "|")
            + "#\(layoutMode.rawValue)#\(density.rawValue)"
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
                let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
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

    @objc private func layoutChanged(_ sender: NSSegmentedControl) {
        let idx = sender.selectedSegment
        guard idx >= 0, idx < ProjectWallLayout.allCases.count else { return }
        layoutMode = ProjectWallLayout.allCases[idx]
        Preferences.projectWallLayout = layoutMode
        lastSignature = ""
        rebuildItems()
        needsLayout = true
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
        headerLabels.removeAll()
        historySectionLabel = nil
    }

    private func rebuildItems() {
        clearItems()

        let cellKind = Self.cellKind(for: layoutMode)
        for project in rows {
            let view = makeItemView(kind: cellKind)
            bind(view, project: project)
            document.addSubview(view)
            itemViews[project.id] = view
        }

        if !historicalRows.isEmpty {
            let label = NSTextField(labelWithString: "历史项目")
            label.font = Theme.monoFont(size: 11)
            label.textColor = Theme.secondaryText
            document.addSubview(label)
            historySectionLabel = label

            for project in historicalRows {
                let view = HistoricalProjectItemView(frame: .zero)
                let captured = project
                view.onClick = { [weak self] in
                    self?.onOpenHistoricalProject?(captured)
                }
                view.apply(project)
                document.addSubview(view)
                historicalViews[project.id] = view
            }
        }

        relayoutItems()
    }

    private func refreshItemContent() {
        for project in rows {
            guard let view = itemViews[project.id] else { continue }
            applyContent(view, project: project)
        }
        for project in historicalRows {
            historicalViews[project.id]?.apply(project)
        }
    }

    private enum CellKind { case list, card, icon }

    private static func cellKind(for mode: ProjectWallLayout) -> CellKind {
        switch mode {
        case .list, .board: return .list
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

    private func bind(_ view: NSView, project: CursorProject) {
        let id = project.id
        if let list = view as? ProjectListItemView {
            list.onClick = { [weak self] in self?.onSelectProject?(id) }
        } else if let card = view as? ProjectCardItemView {
            card.onClick = { [weak self] in self?.onSelectProject?(id) }
        } else if let icon = view as? ProjectIconItemView {
            icon.onClick = { [weak self] in self?.onSelectProject?(id) }
        }
        applyContent(view, project: project)
    }

    private func applyContent(_ view: NSView, project: CursorProject) {
        let selected = selectedID == project.id
        if let list = view as? ProjectListItemView {
            let compact = density == .compact || layoutMode == .board
            list.apply(project, selected: selected, compact: compact)
        } else if let card = view as? ProjectCardItemView {
            card.apply(project, selected: selected)
        } else if let icon = view as? ProjectIconItemView {
            icon.apply(project, selected: selected, tileSize: density.iconTileSize)
        }
    }

    private func relayoutItems() {
        let width = max(scroll.contentSize.width, scroll.bounds.width, bounds.width)
        guard width > 1 else { return }
        guard !rows.isEmpty || !historicalRows.isEmpty else { return }

        var openBottom: CGFloat = 8
        if !rows.isEmpty {
            let result = ProjectWallLayoutEngine.layout(
                projects: rows,
                width: width,
                mode: layoutMode,
                density: density
            )

            // Headers
            while headerLabels.count < result.headers.count {
                let label = NSTextField(labelWithString: "")
                label.font = Theme.monoFont(size: 11)
                label.textColor = Theme.secondaryText
                document.addSubview(label)
                headerLabels.append(label)
            }
            while headerLabels.count > result.headers.count {
                headerLabels.removeLast().removeFromSuperview()
            }
            for (i, header) in result.headers.enumerated() {
                let label = headerLabels[i]
                label.stringValue = header.title
                label.frame = header.frame
            }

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
            // No open projects — drop board/list headers if any linger after rebuild.
            for label in headerLabels {
                label.removeFromSuperview()
            }
            headerLabels.removeAll()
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
            if !rows.isEmpty {
                y += 10
            }
            let inset: CGFloat = 12
            if let section = historySectionLabel {
                section.frame = NSRect(x: inset, y: y, width: max(0, width - inset * 2), height: 18)
                y += 22
            }
            for project in historicalRows {
                guard let view = historicalViews[project.id] else { continue }
                view.frame = NSRect(
                    x: inset,
                    y: y,
                    width: max(0, width - inset * 2),
                    height: Self.historyRowHeight
                )
                view.layoutSubtreeIfNeeded()
                view.apply(project)
                y += Self.historyRowHeight + Self.historyGap
            }
            y += 8
        }

        document.frame = NSRect(
            x: 0,
            y: 0,
            width: width,
            height: max(y, scroll.bounds.height)
        )
    }
}

final class FlippedClipView: NSView {
    override var isFlipped: Bool { true }
}
