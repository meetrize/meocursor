import AppKit

/// Frame-based activity list — same approach as ProjectWallView for reliable drawing.
final class ActivityFeedView: NSView {
    var onReveal: ((TranscriptSession) -> Void)?
    var onClearFilter: (() -> Void)?
    var onSubmitPrompt: ((String) -> Void)?

    let composer = PromptComposerView(frame: .zero)

    private let titleLabel = NSTextField(labelWithString: "最近活动")
    private let filterLabel = NSTextField(labelWithString: "")
    private let clearFilterButton = NSButton(title: "清除过滤", target: nil, action: nil)
    private let scroll = NSScrollView()
    private let document = FlippedClipView()
    private let emptyLabel = NSTextField(wrappingLabelWithString: "暂无会话记录")
    private var rowViews: [ActivityRowView] = []
    private var rows: [TranscriptSession] = []
    private var lastIDs: [String] = []
    private var promptTargetID: String?

    private static let composerHeight: CGFloat = 96

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Theme.background.cgColor

        titleLabel.font = Theme.monoFont(size: 11)
        titleLabel.textColor = Theme.secondaryText
        addSubview(titleLabel)

        filterLabel.font = Theme.monoFont(size: 11)
        filterLabel.textColor = Theme.busy
        filterLabel.alignment = .right
        addSubview(filterLabel)

        clearFilterButton.bezelStyle = .inline
        clearFilterButton.isHidden = true
        clearFilterButton.target = self
        clearFilterButton.action = #selector(clearFilterTapped)
        addSubview(clearFilterButton)

        document.wantsLayer = true
        document.layer?.backgroundColor = Theme.background.cgColor

        scroll.drawsBackground = true
        scroll.backgroundColor = Theme.background
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.borderType = .noBorder
        scroll.documentView = document
        addSubview(scroll)

        emptyLabel.font = Theme.bodyFont(size: 13)
        emptyLabel.textColor = Theme.secondaryText
        emptyLabel.alignment = .center
        emptyLabel.isHidden = true
        addSubview(emptyLabel)

        composer.onSubmit = { [weak self] text in
            self?.onSubmitPrompt?(text)
        }
        addSubview(composer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let composerH = Self.composerHeight
        composer.frame = NSRect(x: 0, y: 0, width: bounds.width, height: composerH)

        titleLabel.frame = NSRect(x: 16, y: bounds.height - 28, width: 140, height: 20)
        clearFilterButton.sizeToFit()
        let btnW = clearFilterButton.frame.width
        clearFilterButton.frame = NSRect(
            x: bounds.width - btnW - 16,
            y: bounds.height - 30,
            width: btnW,
            height: 22
        )
        filterLabel.frame = NSRect(
            x: 160,
            y: bounds.height - 28,
            width: max(0, bounds.width - 180 - (clearFilterButton.isHidden ? 0 : btnW + 8)),
            height: 20
        )
        let scrollH = max(0, bounds.height - 36 - composerH)
        scroll.frame = NSRect(x: 0, y: composerH, width: bounds.width, height: scrollH)
        emptyLabel.frame = NSRect(
            x: 24,
            y: composerH + 40,
            width: max(0, bounds.width - 48),
            height: max(0, scrollH - 80)
        )
        relayoutRows()
    }

    func apply(_ snapshot: PortalSnapshot) {
        rows = snapshot.feed
        let hasFilter = snapshot.filteredProjectID != nil
        filterLabel.stringValue = snapshot.filteredProjectID.map { "筛选：\($0)" } ?? ""
        clearFilterButton.isHidden = !hasFilter
        // Prefer explicit prompt target; fall back to feed filter.
        let target = snapshot.promptTargetProjectID ?? snapshot.filteredProjectID
        if target != promptTargetID {
            promptTargetID = target
            composer.updateTarget(target)
        }

        if rows.isEmpty {
            emptyLabel.isHidden = false
            scroll.isHidden = true
            document.subviews.forEach { $0.removeFromSuperview() }
            rowViews.removeAll()
            lastIDs = []
            return
        }

        emptyLabel.isHidden = true
        scroll.isHidden = false

        let ids = rows.map(\.id)
        if ids != lastIDs {
            rebuildRows()
            lastIDs = ids
        } else {
            for (view, session) in zip(rowViews, rows) {
                view.apply(session)
            }
        }
        needsLayout = true
    }

    @objc private func clearFilterTapped() {
        onClearFilter?()
    }

    private func rebuildRows() {
        document.subviews.forEach { $0.removeFromSuperview() }
        rowViews.removeAll()
        for session in rows {
            let row = ActivityRowView(frame: .zero)
            row.apply(session)
            let captured = session
            row.onClick = { [weak self] in self?.onReveal?(captured) }
            document.addSubview(row)
            rowViews.append(row)
        }
        relayoutRows()
    }

    private func relayoutRows() {
        let width = max(scroll.contentSize.width, scroll.bounds.width, bounds.width)
        guard width > 1 else { return }
        let rowHeight: CGFloat = 58
        let gap: CGFloat = 4
        var y: CGFloat = 4
        for row in rowViews {
            row.frame = NSRect(x: 0, y: y, width: width, height: rowHeight)
            row.layoutSubtreeIfNeeded()
            y += rowHeight + gap
        }
        document.frame = NSRect(x: 0, y: 0, width: width, height: max(y + 4, scroll.bounds.height))
    }
}

final class ActivityRowView: NSView {
    var onClick: (() -> Void)?

    private let dot = PulseDotView()
    private let projectLabel = NSTextField(labelWithString: "")
    private let timeLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private let closedTag = NSTextField(labelWithString: "未打开")
    private let promptLabel = NSTextField(labelWithString: "")
    private let answerLabel = NSTextField(labelWithString: "")
    private let hairline = HairlineView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        projectLabel.font = Theme.bodyFont(size: 13)
        projectLabel.textColor = Theme.primaryText
        timeLabel.font = Theme.monoFont(size: 11)
        timeLabel.textColor = Theme.secondaryText
        statusLabel.font = Theme.monoFont(size: 11)
        closedTag.font = Theme.monoFont(size: 10)
        closedTag.textColor = Theme.secondaryText

        promptLabel.font = Theme.bodyFont(size: 12)
        promptLabel.textColor = Theme.primaryText
        promptLabel.lineBreakMode = .byTruncatingTail
        answerLabel.font = Theme.bodyFont(size: 12)
        answerLabel.textColor = Theme.secondaryText
        answerLabel.lineBreakMode = .byTruncatingTail

        for v in [dot, projectLabel, closedTag, timeLabel, statusLabel, promptLabel, answerLabel, hairline] as [NSView] {
            addSubview(v)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let w = bounds.width
        let topY = bounds.height - 22
        dot.frame = NSRect(x: 12, y: topY + 6, width: 8, height: 8)
        projectLabel.frame = NSRect(x: 28, y: topY, width: 110, height: 20)
        closedTag.frame = NSRect(x: 140, y: topY, width: 48, height: 20)
        let closedWidth: CGFloat = closedTag.isHidden ? 0 : 52
        timeLabel.frame = NSRect(x: 140 + closedWidth, y: topY, width: 64, height: 20)
        statusLabel.frame = NSRect(x: w - 100, y: topY, width: 88, height: 20)

        let textLeft: CGFloat = 28
        let textWidth = max(40, w - textLeft - 16)
        promptLabel.frame = NSRect(x: textLeft, y: 18, width: textWidth, height: 16)
        answerLabel.frame = NSRect(x: textLeft, y: 2, width: textWidth, height: 16)
        hairline.frame = NSRect(x: 12, y: 0, width: max(0, w - 24), height: 1)
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    func apply(_ session: TranscriptSession) {
        projectLabel.stringValue = session.projectLabel
        timeLabel.stringValue = RelativeTime.clock(session.modifiedAt)
        statusLabel.stringValue = session.turnStatus.shortLabel
        statusLabel.textColor = Theme.turnColor(session.turnStatus)

        let promptFull = session.lastPrompt
        let answerFull = session.lastAnswer
        let promptShort = TranscriptPreviewReader.abbreviate(promptFull, limit: MCConfig.promptAbbrevLimit)
        let answerShort = TranscriptPreviewReader.abbreviate(answerFull, limit: MCConfig.answerAbbrevLimit)

        promptLabel.stringValue = "你：\(promptShort)"
        answerLabel.stringValue = "AI：\(answerShort)"
        promptLabel.toolTip = "提示词\n\n" + TranscriptPreviewReader.tooltipText(promptFull)
        answerLabel.toolTip = "AI 回答\n\n" + TranscriptPreviewReader.tooltipText(answerFull)
        toolTip = [
            "项目：\(session.projectLabel)",
            "会话：\(session.id)",
            "",
            "提示词：",
            TranscriptPreviewReader.tooltipText(promptFull),
            "",
            "AI 回答：",
            TranscriptPreviewReader.tooltipText(answerFull),
            "",
            "文件：\(session.fileURL.path)",
        ].joined(separator: "\n")

        let streaming = session.turnStatus == .streaming
        dot.setActive(streaming, color: Theme.turnColor(session.turnStatus))
        if !streaming {
            dot.layer?.backgroundColor = Theme.turnColor(session.turnStatus).cgColor
            dot.layer?.opacity = 1
        }

        closedTag.isHidden = session.projectCurrentlyOpen
        let alpha: CGFloat = session.projectCurrentlyOpen ? 1.0 : 0.55
        projectLabel.alphaValue = alpha
        timeLabel.alphaValue = alpha
        promptLabel.alphaValue = alpha
        answerLabel.alphaValue = alpha
        needsLayout = true
    }
}
