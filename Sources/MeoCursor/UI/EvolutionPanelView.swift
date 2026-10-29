import AppKit

/// Mid panel between activity feed and prompt composer — AI self-evolution suggestions.
final class EvolutionPanelView: NSView {
    var onRefresh: (() -> Void)?
    var onParse: (() -> Void)?
    var onCancelWait: (() -> Void)?
    var onSelectSuggestion: ((EvolutionSuggestion) -> Void)?
    var onAutoSendChanged: ((Bool) -> Void)?
    var onRefreshAutoSendChanged: ((Bool) -> Void)?

    private let topLine = HairlineView()
    private let titleLabel = NSTextField(labelWithString: "AI 自进化区")
    private let statusLabel = NSTextField(labelWithString: "")
    private let refreshButton = NSButton(title: "刷新", target: nil, action: nil)
    private let parseButton = NSButton(title: "解析回答", target: nil, action: nil)
    private let refreshSendButton = NSButton(checkboxWithTitle: "刷新直发", target: nil, action: nil)
    private let autoSendButton = NSButton(checkboxWithTitle: "点选即发", target: nil, action: nil)
    private let scroll = NSScrollView()
    private let document = FlippedClipView()
    private let emptyLabel = NSTextField(wrappingLabelWithString: "")

    private var rowViews: [EvolutionRowView] = []
    private var suggestions: [EvolutionSuggestion] = []
    private var isWaiting = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Theme.panel.cgColor

        addSubview(topLine)

        titleLabel.font = Theme.monoFont(size: 11)
        titleLabel.textColor = Theme.secondaryText
        addSubview(titleLabel)

        statusLabel.font = Theme.monoFont(size: 10)
        statusLabel.textColor = Theme.secondaryText
        statusLabel.lineBreakMode = .byTruncatingTail
        addSubview(statusLabel)

        refreshButton.bezelStyle = .inline
        refreshButton.controlSize = .small
        refreshButton.font = Theme.monoFont(size: 11)
        refreshButton.target = self
        refreshButton.action = #selector(refreshTapped)
        addSubview(refreshButton)

        parseButton.bezelStyle = .inline
        parseButton.controlSize = .small
        parseButton.font = Theme.monoFont(size: 11)
        parseButton.target = self
        parseButton.action = #selector(parseOrCancelTapped)
        addSubview(parseButton)

        refreshSendButton.font = Theme.monoFont(size: 11)
        refreshSendButton.target = self
        refreshSendButton.action = #selector(refreshSendToggled)
        refreshSendButton.state = Preferences.evolutionRefreshAutoSend ? .on : .off
        refreshSendButton.toolTip = "开启后，「刷新」会直接发送进化元提示词到 Cursor，并等待回答后自动解析"
        addSubview(refreshSendButton)

        autoSendButton.font = Theme.monoFont(size: 11)
        autoSendButton.target = self
        autoSendButton.action = #selector(autoSendToggled)
        autoSendButton.state = Preferences.evolutionAutoSend ? .on : .off
        autoSendButton.toolTip = "开启后，点击建议列表项会填入并立即发送"
        addSubview(autoSendButton)

        document.wantsLayer = true
        document.layer?.backgroundColor = Theme.panel.cgColor

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.documentView = document
        addSubview(scroll)

        emptyLabel.font = Theme.bodyFont(size: 12)
        emptyLabel.textColor = Theme.secondaryText
        emptyLabel.alignment = .left
        addSubview(emptyLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { false }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        topLine.frame = NSRect(x: 0, y: h - 1, width: w, height: 1)

        let inset: CGFloat = 12
        titleLabel.frame = NSRect(x: inset, y: h - 22, width: 110, height: 16)

        refreshButton.sizeToFit()
        parseButton.sizeToFit()
        refreshSendButton.sizeToFit()
        autoSendButton.sizeToFit()
        let btnH: CGFloat = 20
        var x = w - inset
        let topY = h - 24

        let autoW = autoSendButton.fittingSize.width
        x -= autoW
        autoSendButton.frame = NSRect(x: x, y: topY, width: autoW, height: btnH)
        x -= 6

        let refreshSendW = refreshSendButton.fittingSize.width
        x -= refreshSendW
        refreshSendButton.frame = NSRect(x: x, y: topY, width: refreshSendW, height: btnH)
        x -= 8

        let parseW = max(56, parseButton.frame.width)
        x -= parseW
        parseButton.frame = NSRect(x: x, y: topY, width: parseW, height: btnH)
        x -= 6

        let refreshW = max(40, refreshButton.frame.width)
        x -= refreshW
        refreshButton.frame = NSRect(x: x, y: topY, width: refreshW, height: btnH)

        statusLabel.frame = NSRect(
            x: inset + 110,
            y: h - 22,
            width: max(40, x - inset - 118),
            height: 16
        )

        let listTop = h - 28
        scroll.frame = NSRect(x: 0, y: 0, width: w, height: max(0, listTop))
        emptyLabel.frame = NSRect(x: inset, y: 8, width: max(0, w - inset * 2), height: max(0, listTop - 16))
        relayoutRows()
    }

    func apply(state: EvolutionState) {
        suggestions = state.suggestions
        statusLabel.stringValue = state.statusDetail
        autoSendButton.state = Preferences.evolutionAutoSend ? .on : .off
        refreshSendButton.state = Preferences.evolutionRefreshAutoSend ? .on : .off

        isWaiting = (state.status == .waiting)
        parseButton.title = isWaiting ? "取消等待" : "解析回答"
        parseButton.sizeToFit()

        let enableActions = state.projectID != nil
        refreshButton.isEnabled = enableActions && !isWaiting
        parseButton.isEnabled = enableActions

        if suggestions.isEmpty {
            emptyLabel.isHidden = false
            scroll.isHidden = true
            emptyLabel.stringValue = emptyMessage(for: state.status)
            document.subviews.forEach { $0.removeFromSuperview() }
            rowViews.removeAll()
        } else {
            emptyLabel.isHidden = true
            scroll.isHidden = false
            rebuildRows()
        }
        needsLayout = true
    }

    // MARK: - Actions

    @objc private func refreshTapped() { onRefresh?() }

    @objc private func parseOrCancelTapped() {
        if isWaiting {
            onCancelWait?()
        } else {
            onParse?()
        }
    }

    @objc private func autoSendToggled() {
        let on = autoSendButton.state == .on
        Preferences.evolutionAutoSend = on
        onAutoSendChanged?(on)
    }

    @objc private func refreshSendToggled() {
        let on = refreshSendButton.state == .on
        Preferences.evolutionRefreshAutoSend = on
        onRefreshAutoSendChanged?(on)
    }

    // MARK: - Rows

    private func rebuildRows() {
        document.subviews.forEach { $0.removeFromSuperview() }
        rowViews.removeAll()
        for item in suggestions {
            let row = EvolutionRowView(frame: .zero)
            row.apply(item)
            let captured = item
            row.onSelect = { [weak self] in self?.onSelectSuggestion?(captured) }
            document.addSubview(row)
            rowViews.append(row)
        }
        relayoutRows()
    }

    private func relayoutRows() {
        let width = max(scroll.contentSize.width, scroll.bounds.width, bounds.width)
        guard width > 1 else { return }
        let rowH: CGFloat = 36
        let gap: CGFloat = 2
        var y: CGFloat = 4
        for row in rowViews {
            row.frame = NSRect(x: 8, y: y, width: max(0, width - 16), height: rowH)
            row.layoutSubtreeIfNeeded()
            y += rowH + gap
        }
        document.frame = NSRect(x: 0, y: 0, width: width, height: max(y + 4, scroll.bounds.height))
    }

    private func emptyMessage(for status: EvolutionPanelStatus) -> String {
        switch status {
        case .needProject:
            return "先在左侧点选一个项目，将根据该项目最近对话生成下一步提示词。"
        case .needConversation:
            return "该项目暂无可用对话。可点「刷新」生成基于项目要点的进化元提示词。"
        case .busy:
            return "目标项目对话进行中。结束后可点「解析回答」，或先用列表中的本地建议。"
        case .waiting:
            return "已发送进化元提示词，正在等待 Cursor 结束本轮（turn_ended）后自动解析 JSON 建议。"
        case .parseFailed(let msg):
            return "解析失败：\(msg)。可再点「刷新」重试，或检查 Agent 是否按 Skill 输出 JSON。"
        case .metaFilled:
            return "元提示词已填入下方。发送后将自动等待并解析；也可勾选「刷新直发」一键完成。"
        case .ready:
            return "暂无建议。点「刷新」生成进化元提示词。"
        }
    }
}

// MARK: - Row

private final class EvolutionRowView: NSView {
    var onSelect: (() -> Void)?

    private let kindLabel = NSTextField(labelWithString: "")
    private let titleLabel = NSTextField(labelWithString: "")
    private let summaryLabel = NSTextField(labelWithString: "")
    private var fullPrompt = ""
    private var trackingArea: NSTrackingArea?
    private var hoverPopover: NSPopover?
    private var hoverWorkItem: DispatchWorkItem?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 5
        layer?.backgroundColor = Theme.background.cgColor

        kindLabel.font = Theme.monoFont(size: 10)
        kindLabel.alignment = .center
        kindLabel.refusesFirstResponder = true
        titleLabel.font = Theme.bodyFont(size: 12)
        titleLabel.textColor = Theme.primaryText
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.refusesFirstResponder = true
        summaryLabel.font = Theme.bodyFont(size: 11)
        summaryLabel.textColor = Theme.secondaryText
        summaryLabel.lineBreakMode = .byTruncatingTail
        summaryLabel.refusesFirstResponder = true

        for v in [kindLabel, titleLabel, summaryLabel] as [NSView] {
            addSubview(v)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { false }

    /// Route all hits to the row so hover / click aren't stolen by NSTextField subviews.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0.01, bounds.contains(point) else { return nil }
        return self
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        kindLabel.frame = NSRect(x: 6, y: 8, width: 44, height: 20)
        titleLabel.frame = NSRect(x: 56, y: 16, width: max(40, w - 64), height: 16)
        summaryLabel.frame = NSRect(x: 56, y: 2, width: max(40, w - 64), height: 14)
    }

    override func mouseEntered(with event: NSEvent) {
        layer?.backgroundColor = Theme.divider.withAlphaComponent(0.45).cgColor
        scheduleHoverCard()
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = Theme.background.cgColor
        cancelHoverCard()
    }

    override func mouseDown(with event: NSEvent) {
        cancelHoverCard()
        onSelect?()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    func apply(_ item: EvolutionSuggestion) {
        kindLabel.stringValue = item.kind.label
        kindLabel.textColor = kindColor(item.kind)
        titleLabel.stringValue = item.title
        let oneLine = item.prompt
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        summaryLabel.stringValue = TranscriptPreviewReader.abbreviate(oneLine, limit: 72)
        fullPrompt = [
            "【\(item.kind.label)】\(item.title)",
            item.rationale.isEmpty ? nil : "依据：\(item.rationale)",
            "来源：\(item.source == .skill ? "Skill 解析" : "本地启发")",
            "",
            item.prompt,
        ].compactMap { $0 }.joined(separator: "\n")
        needsLayout = true
    }

    private func kindColor(_ kind: EvolutionKind) -> NSColor {
        switch kind {
        case .complete: return Theme.stale
        case .verify: return Theme.idle
        case .harden: return Theme.busy
        case .related: return Theme.primaryText
        case .explore: return Theme.secondaryText
        }
    }

    // MARK: - Hover card (AppKit tooltips fail for long multi-line prompts)

    private func scheduleHoverCard() {
        cancelHoverCard(closeOnly: false)
        let work = DispatchWorkItem { [weak self] in
            self?.showHoverCard()
        }
        hoverWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func cancelHoverCard(closeOnly: Bool = true) {
        hoverWorkItem?.cancel()
        hoverWorkItem = nil
        if closeOnly || hoverPopover?.isShown == true {
            hoverPopover?.performClose(nil)
            hoverPopover = nil
        }
    }

    private func showHoverCard() {
        guard window != nil, !fullPrompt.isEmpty else { return }
        if hoverPopover?.isShown == true { return }

        let width: CGFloat = 380
        let textHeight = min(320, max(80, CGFloat(fullPrompt.split(separator: "\n").count) * 16 + 40))

        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: width - 16, height: textHeight))
        textView.string = fullPrompt
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.font = Theme.bodyFont(size: 12)
        textView.textColor = Theme.primaryText
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: width - 16, height: .greatestFiniteMagnitude)

        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: textHeight))
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.borderType = .noBorder
        scroll.documentView = textView
        scroll.drawsBackground = false

        let vc = NSViewController()
        vc.view = scroll

        let pop = NSPopover()
        pop.contentSize = NSSize(width: width, height: textHeight)
        pop.behavior = .transient
        pop.animates = true
        pop.contentViewController = vc
        hoverPopover = pop
        pop.show(relativeTo: bounds, of: self, preferredEdge: .maxX)
    }
}
