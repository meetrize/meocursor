import AppKit

/// Project wall with list / cards / icons / board layouts.
final class ProjectWallView: NSView {
    var onSelectProject: ((String) -> Void)?

    private let titleLabel = NSTextField(labelWithString: "项目")
    private let layoutControl = NSSegmentedControl()
    private let densityButton = NSPopUpButton(frame: .zero, pullsDown: false)
    private let scroll = NSScrollView()
    private let document = FlippedClipView()
    private let emptyLabel = NSTextField(wrappingLabelWithString: "")

    private var rows: [CursorProject] = []
    private var selectedID: String?
    private var itemViews: [String: NSView] = [:]
    private var headerLabels: [NSTextField] = []
    private var lastSignature: String = ""
    private var layoutMode: ProjectWallLayout = Preferences.projectWallLayout
    private var density: ProjectWallDensity = Preferences.projectWallDensity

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
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let topY = bounds.height - 30
        titleLabel.frame = NSRect(x: 16, y: topY, width: 36, height: 20)

        let densityW: CGFloat = 72
        densityButton.frame = NSRect(
            x: bounds.width - 12 - densityW,
            y: topY - 2,
            width: densityW,
            height: 24
        )

        let controlX = titleLabel.frame.maxX + 10
        let controlW = max(160, densityButton.frame.minX - controlX - 8)
        layoutControl.frame = NSRect(x: controlX, y: topY - 2, width: controlW, height: 24)
        // Fit segment widths
        let segW = max(36, floor((controlW - 8) / CGFloat(layoutControl.segmentCount)))
        for i in 0..<layoutControl.segmentCount {
            layoutControl.setWidth(segW, forSegment: i)
        }

        scroll.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - 36))
        emptyLabel.frame = bounds.insetBy(dx: 24, dy: 80)
        relayoutItems()
    }

    func apply(_ snapshot: PortalSnapshot) {
        rows = snapshot.projects
        selectedID = snapshot.filteredProjectID

        if rows.isEmpty {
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
        headerLabels.removeAll()
    }

    private func rebuildItems() {
        clearItems()
        guard !rows.isEmpty else { return }

        let cellKind = Self.cellKind(for: layoutMode)
        for project in rows {
            let view = makeItemView(kind: cellKind)
            bind(view, project: project)
            document.addSubview(view)
            itemViews[project.id] = view
        }
        relayoutItems()
    }

    private func refreshItemContent() {
        for project in rows {
            guard let view = itemViews[project.id] else { continue }
            applyContent(view, project: project)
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
        guard width > 1, !rows.isEmpty else { return }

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

        // Hide items not in layout (shouldn't happen)
        let visible = Set(result.items.map(\.projectID))
        for (id, view) in itemViews {
            view.isHidden = !visible.contains(id)
        }

        document.frame = NSRect(
            x: 0,
            y: 0,
            width: width,
            height: max(result.documentSize.height, scroll.bounds.height)
        )
    }
}

final class FlippedClipView: NSView {
    override var isFlipped: Bool { true }
}
