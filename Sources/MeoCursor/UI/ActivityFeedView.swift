import AppKit

/// Frame-based activity list — same approach as ProjectWallView for reliable drawing.
final class ActivityFeedView: NSView {
    var onReveal: ((TranscriptSession) -> Void)?
    var onClearFilter: (() -> Void)?
    var onSubmitPrompt: ((String) -> Void)?

    let composer = PromptComposerView(frame: .zero)
    let evolution = EvolutionPanelView(frame: .zero)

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
    private var lastSnapshot: PortalSnapshot?
    private var metaFilled = false
    private var parseError: String?

    private let composerDivider = HorizontalSplitDivider()
    private let evolutionDivider = HorizontalSplitDivider()

    private static let dividerHit: CGFloat = 8
    private static let headerH: CGFloat = 36
    private static let minFeedH: CGFloat = 80
    private static let minComposerH: CGFloat = 72
    private static let maxComposerH: CGFloat = 360
    private static let minEvolutionH: CGFloat = 80
    private static let maxEvolutionH: CGFloat = 480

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

        evolution.onParse = { [weak self] in self?.handleEvolutionParse() }
        evolution.onCancelWait = { [weak self] in self?.handleEvolutionCancelWait() }
        evolution.onSelectSuggestion = { [weak self] item in self?.handleEvolutionSelect(item) }
        addSubview(evolution)

        composer.onSubmit = { [weak self] text in
            self?.noteComposerSubmitted(text)
            self?.onSubmitPrompt?(text)
        }
        addSubview(composer)

        // Between composer (bottom) and evolution.
        composerDivider.onDrag = { [weak self] y in self?.handleComposerDividerDrag(y) }
        composerDivider.onDragEnded = { [weak self] in self?.endSplitDrag() }
        addSubview(composerDivider)

        // Between evolution and activity feed.
        evolutionDivider.onDrag = { [weak self] y in self?.handleEvolutionDividerDrag(y) }
        evolutionDivider.onDragEnded = { [weak self] in self?.endSplitDrag() }
        addSubview(evolutionDivider)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let sizes = clampedPanelHeights()
        let composerH = sizes.composer
        let evolutionH = sizes.evolution
        let div = Self.dividerHit

        // Dividers sit in the seams between panels so they don't steal list clicks.
        composer.frame = NSRect(x: 0, y: 0, width: bounds.width, height: composerH)
        composerDivider.frame = NSRect(x: 0, y: composerH, width: bounds.width, height: div)

        let evolutionY = composerH + div
        evolution.frame = NSRect(x: 0, y: evolutionY, width: bounds.width, height: evolutionH)
        evolutionDivider.frame = NSRect(
            x: 0,
            y: evolutionY + evolutionH,
            width: bounds.width,
            height: div
        )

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
        let bottomStack = composerH + div + evolutionH + div
        let scrollH = max(0, bounds.height - Self.headerH - bottomStack)
        scroll.frame = NSRect(x: 0, y: bottomStack, width: bounds.width, height: scrollH)
        emptyLabel.frame = NSRect(
            x: 24,
            y: bottomStack + 40,
            width: max(0, bounds.width - 48),
            height: max(0, scrollH - 80)
        )
        // Keep dividers above panels for hit-testing.
        addSubview(composerDivider, positioned: .above, relativeTo: nil)
        addSubview(evolutionDivider, positioned: .above, relativeTo: nil)
        relayoutRows()
    }

    // MARK: - Vertical split

    private func clampedPanelHeights() -> (composer: CGFloat, evolution: CGFloat) {
        var composerH = Preferences.composerPanelHeight
        var evolutionH = Preferences.evolutionPanelHeight
        let available = max(0, bounds.height - Self.headerH - Self.minFeedH - Self.dividerHit * 2)
        if composerH + evolutionH > available, available > 0 {
            let scale = available / (composerH + evolutionH)
            composerH = max(Self.minComposerH, floor(composerH * scale))
            evolutionH = max(Self.minEvolutionH, available - composerH)
        }
        return (composerH, evolutionH)
    }

    private func handleComposerDividerDrag(_ yInFeed: CGFloat) {
        let sizes = clampedPanelHeights()
        let maxComposer = min(
            Self.maxComposerH,
            max(
                Self.minComposerH,
                bounds.height - Self.headerH - Self.minFeedH - sizes.evolution - Self.dividerHit * 2
            )
        )
        let next = min(max(yInFeed, Self.minComposerH), maxComposer)
        Preferences.composerPanelHeight = next
        needsLayout = true
        layoutSubtreeIfNeeded()
        window?.invalidateCursorRects(for: composerDivider)
    }

    private func handleEvolutionDividerDrag(_ yInFeed: CGFloat) {
        let composerH = Preferences.composerPanelHeight
        let maxTop = bounds.height - Self.headerH - Self.minFeedH - Self.dividerHit
        let rawEvolution = yInFeed - composerH - Self.dividerHit
        let maxEvolution = min(
            Self.maxEvolutionH,
            max(Self.minEvolutionH, maxTop - composerH - Self.dividerHit)
        )
        let next = min(max(rawEvolution, Self.minEvolutionH), maxEvolution)
        Preferences.evolutionPanelHeight = next
        needsLayout = true
        layoutSubtreeIfNeeded()
        window?.invalidateCursorRects(for: evolutionDivider)
    }

    private func endSplitDrag() {
        let sizes = clampedPanelHeights()
        Preferences.composerPanelHeight = sizes.composer
        Preferences.evolutionPanelHeight = sizes.evolution
    }

    func apply(_ snapshot: PortalSnapshot) {
        lastSnapshot = snapshot
        rows = snapshot.feed
        let hasFilter = snapshot.filteredProjectID != nil
        filterLabel.stringValue = snapshot.filteredProjectID.map { "筛选：\($0)" } ?? ""
        clearFilterButton.isHidden = !hasFilter
        // Prefer explicit prompt target; fall back to feed filter.
        let target = snapshot.promptTargetProjectID ?? snapshot.filteredProjectID
        if target != promptTargetID {
            promptTargetID = target
            composer.updateTarget(target)
            metaFilled = false
            // Keep wait if same wait project; cancel if target changed away from wait.
            if let wait = EvolutionStore.currentWait(), wait.projectID != target {
                EvolutionStore.clearWait()
            }
            parseError = nil
        }

        processEvolutionWait(snapshot)
        // Monitor every new assistant answer: auto-split when it matches fixed-ask format.
        if EvolutionPresenter.autoParseIfFormattedAnswer(snapshot: snapshot) {
            parseError = nil
            metaFilled = false
        }
        refreshEvolutionPanel()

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

    // MARK: - Evolution

    private func refreshEvolutionPanel() {
        guard let snapshot = lastSnapshot else {
            evolution.apply(state: .empty)
            return
        }
        let state = EvolutionPresenter.state(
            from: snapshot,
            metaFilled: metaFilled,
            parseError: parseError
        )
        evolution.apply(state: state)
    }

    private func handleEvolutionParse() {
        guard let snapshot = lastSnapshot else { return }
        metaFilled = false
        EvolutionStore.clearWait()
        let (state, err) = EvolutionPresenter.parseLatestAnswer(snapshot: snapshot)
        parseError = err
        evolution.apply(state: state)
    }

    private func handleEvolutionCancelWait() {
        EvolutionStore.clearWait()
        metaFilled = false
        parseError = nil
        refreshEvolutionPanel()
    }

    private func handleEvolutionSelect(_ item: EvolutionSuggestion) {
        let prompt = item.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }

        let shouldSend: Bool
        switch item.source {
        case .fixed:
            // 「点选直发」controls fixed asks.
            shouldSend = Preferences.evolutionRefreshAutoSend
            if !shouldSend { metaFilled = true }
        case .parsed, .skill, .heuristic, .demo:
            // 「建议即发」controls parsed suggestion rows.
            shouldSend = Preferences.evolutionAutoSend
        }

        if shouldSend {
            composer.fillAndSubmit(prompt)
        } else {
            composer.setText(prompt)
        }
        refreshEvolutionPanel()
    }

    /// Fixed ask / skill meta → arm wait-for-turn so we auto-split the answer.
    private func noteComposerSubmitted(_ text: String) {
        guard EvolutionFixedPrompts.looksLikeFixedPrompt(text) else { return }
        guard let snapshot = lastSnapshot,
              let context = EvolutionContextBuilder.build(snapshot: snapshot) else { return }
        metaFilled = false
        parseError = nil
        EvolutionStore.clearSkillSuggestions(for: context.projectID)
        EvolutionStore.beginWait(from: snapshot, context: context)
        refreshEvolutionPanel()
    }

    private func processEvolutionWait(_ snapshot: PortalSnapshot) {
        switch EvolutionPresenter.tickWait(snapshot: snapshot) {
        case .idle, .stillWaiting:
            break
        case .parsed:
            metaFilled = false
            parseError = nil
        case .failed(let msg):
            metaFilled = false
            parseError = msg
        case .timedOut:
            metaFilled = false
            parseError = "等待超时（\(Int(MCConfig.evolutionWaitTimeout / 60)) 分钟）；回答到位后会自动拆解，也可点「解析回答」"
        }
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

    private let statusMark = BusyStatusView()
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

        for v in [statusMark, projectLabel, closedTag, timeLabel, statusLabel, promptLabel, answerLabel, hairline] as [NSView] {
            addSubview(v)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let w = bounds.width
        let topY = bounds.height - 22
        statusMark.frame = NSRect(x: 10, y: topY + 4, width: 12, height: 12)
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

    override var mouseDownCanMoveWindow: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0.01, frame.contains(point) else { return nil }
        return self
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

        let errored = session.endedWithError && session.turnStatus == .ended
        if errored {
            statusLabel.stringValue = "异常"
            statusLabel.textColor = Theme.alert
        } else {
            statusLabel.stringValue = session.turnStatus.shortLabel
            statusLabel.textColor = Theme.turnColor(session.turnStatus)
        }

        let promptFull = session.lastPrompt
        let answerFull = session.lastAnswer
        let promptShort = TranscriptPreviewReader.abbreviate(promptFull, limit: MCConfig.promptAbbrevLimit)
        let answerShort = TranscriptPreviewReader.abbreviate(answerFull, limit: MCConfig.answerAbbrevLimit)
        let errorFull = session.endedError ?? ""

        promptLabel.stringValue = "你：\(promptShort)"
        if errored, !errorFull.isEmpty {
            let errShort = TranscriptPreviewReader.abbreviate(errorFull, limit: MCConfig.answerAbbrevLimit)
            answerLabel.stringValue = "异常：\(errShort)"
            answerLabel.textColor = Theme.alert
        } else {
            answerLabel.stringValue = "AI：\(answerShort)"
            answerLabel.textColor = Theme.secondaryText
        }
        promptLabel.toolTip = "提示词\n\n" + TranscriptPreviewReader.tooltipText(promptFull)
        answerLabel.toolTip = errored && !errorFull.isEmpty
            ? "异常\n\n" + TranscriptPreviewReader.tooltipText(errorFull)
            : "AI 回答\n\n" + TranscriptPreviewReader.tooltipText(answerFull)
        var tipLines = [
            "项目：\(session.projectLabel)",
            "会话：\(session.id)",
            "",
            "提示词：",
            TranscriptPreviewReader.tooltipText(promptFull),
        ]
        if errored, !errorFull.isEmpty {
            tipLines += ["", "异常：", TranscriptPreviewReader.tooltipText(errorFull)]
        } else {
            tipLines += ["", "AI 回答：", TranscriptPreviewReader.tooltipText(answerFull)]
        }
        tipLines += ["", "文件：\(session.fileURL.path)"]
        toolTip = tipLines.joined(separator: "\n")

        let streaming = session.turnStatus == .streaming
        if errored {
            statusMark.apply(activity: .alert(message: errorFull.isEmpty ? "对话异常结束" : errorFull))
        } else {
            statusMark.setActive(streaming, color: Theme.turnColor(session.turnStatus))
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
