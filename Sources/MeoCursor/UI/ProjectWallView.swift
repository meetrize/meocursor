import AppKit

/// Frame-based project list — avoids NSTableView/AutoLayout document-view blank issues.
final class ProjectWallView: NSView {
    var onSelectProject: ((String) -> Void)?

    private let titleLabel = NSTextField(labelWithString: "PROJECTS")
    private let scroll = NSScrollView()
    private let document = FlippedClipView()
    private let emptyLabel = NSTextField(wrappingLabelWithString: "")
    private var cards: [ProjectCardView] = []
    private var rows: [CursorProject] = []
    private var selectedID: String?
    private var lastIDs: [String] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Theme.background.cgColor

        titleLabel.font = Theme.monoFont(size: 11)
        titleLabel.textColor = Theme.secondaryText
        addSubview(titleLabel)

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
        titleLabel.frame = NSRect(x: 16, y: bounds.height - 28, width: max(0, bounds.width - 32), height: 20)
        scroll.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - 36))
        emptyLabel.frame = bounds.insetBy(dx: 24, dy: 80)
        relayoutCards()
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
            document.subviews.forEach { $0.removeFromSuperview() }
            cards.removeAll()
            lastIDs = []
            return
        }

        emptyLabel.isHidden = true
        scroll.isHidden = false

        let ids = rows.map(\.id)
        if ids != lastIDs {
            rebuildCards()
            lastIDs = ids
        } else {
            for (card, project) in zip(cards, rows) {
                card.apply(project, selected: selectedID == project.id)
            }
        }
        needsLayout = true
    }

    private func rebuildCards() {
        document.subviews.forEach { $0.removeFromSuperview() }
        cards.removeAll()
        for project in rows {
            let card = ProjectCardView(frame: .zero)
            card.apply(project, selected: selectedID == project.id)
            let id = project.id
            card.onClick = { [weak self] in self?.onSelectProject?(id) }
            document.addSubview(card)
            cards.append(card)
        }
        relayoutCards()
    }

    private func relayoutCards() {
        let width = max(scroll.contentSize.width, scroll.bounds.width, bounds.width)
        guard width > 1 else { return }
        let cardHeight: CGFloat = 76
        let gap: CGFloat = 8
        let inset: CGFloat = 12
        var y: CGFloat = 8
        for card in cards {
            card.frame = NSRect(x: inset, y: y, width: max(0, width - inset * 2), height: cardHeight)
            card.layoutSubtreeIfNeeded()
            y += cardHeight + gap
        }
        document.frame = NSRect(x: 0, y: 0, width: width, height: max(y + 8, scroll.bounds.height))
    }
}

final class FlippedClipView: NSView {
    override var isFlipped: Bool { true }
}
