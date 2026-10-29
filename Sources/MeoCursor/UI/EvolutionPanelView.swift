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
    private let tipOverlay = EvolutionTipOverlay()

    private var rowViews: [EvolutionRowView] = []
    private var suggestions: [EvolutionSuggestion] = []
    private var lastSuggestionIDs: [String] = []
    private var isWaiting = false
    private weak var tipOwner: EvolutionRowView?
    /// Last mouse location in panel coords (for tip follow).
    private var tipMouseInPanel: NSPoint?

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

        tipOverlay.isHidden = true
        addSubview(tipOverlay)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.acceptsMouseMovedEvents = true
    }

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
        layoutTipOverlay()
        addSubview(tipOverlay, positioned: .above, relativeTo: nil)
    }

    func apply(state: EvolutionState) {
        suggestions = state.suggestions
        let count = suggestions.count
        let base = state.statusDetail
        statusLabel.stringValue = count > 0 ? "\(base) · \(count) 条" : base
        autoSendButton.state = Preferences.evolutionAutoSend ? .on : .off
        refreshSendButton.state = Preferences.evolutionRefreshAutoSend ? .on : .off

        isWaiting = (state.status == .waiting)
        parseButton.title = isWaiting ? "取消等待" : "解析回答"
        parseButton.sizeToFit()

        let enableActions = state.projectID != nil
        refreshButton.isEnabled = enableActions && !isWaiting
        parseButton.isEnabled = enableActions

        if suggestions.isEmpty {
            hideTip()
            emptyLabel.isHidden = false
            scroll.isHidden = true
            document.subviews.forEach { $0.removeFromSuperview() }
            rowViews.removeAll()
            lastSuggestionIDs = []
            emptyLabel.stringValue = emptyMessage(for: state.status)
        } else {
            emptyLabel.isHidden = true
            scroll.isHidden = false
            let ids = suggestions.map(\.id)
            if ids != lastSuggestionIDs {
                rebuildRows()
                lastSuggestionIDs = ids
            } else {
                for (view, item) in zip(rowViews, suggestions) {
                    view.apply(item)
                }
            }
        }
        needsLayout = true
    }

    // MARK: - Tip (follows mouse; never intercepts clicks)

    fileprivate func showTip(text: String, from row: EvolutionRowView, mouseInWindow: NSPoint) {
        tipOwner = row
        tipMouseInPanel = convert(mouseInWindow, from: nil)
        tipOverlay.setText(text)
        tipOverlay.isHidden = false
        layoutTipOverlay()
        addSubview(tipOverlay, positioned: .above, relativeTo: nil)
    }

    fileprivate func moveTip(mouseInWindow: NSPoint) {
        guard !tipOverlay.isHidden else { return }
        tipMouseInPanel = convert(mouseInWindow, from: nil)
        layoutTipOverlay()
    }

    fileprivate func hideTip(from row: EvolutionRowView? = nil) {
        if let row, tipOwner != nil, tipOwner !== row { return }
        tipOwner = nil
        tipMouseInPanel = nil
        tipOverlay.isHidden = true
    }

    private func hideTip() {
        tipOwner = nil
        tipMouseInPanel = nil
        tipOverlay.isHidden = true
    }

    private func layoutTipOverlay() {
        guard !tipOverlay.isHidden else { return }
        let tipW = min(340, max(200, bounds.width * 0.55))
        let tipH = tipOverlay.preferredHeight(forWidth: tipW)
        let mouse = tipMouseInPanel ?? NSPoint(x: bounds.midX, y: bounds.midY)

        // Prefer right-below the cursor so the tip does not cover the hovered row.
        var x = mouse.x + 16
        var y = mouse.y - tipH - 12
        if x + tipW > bounds.width - 6 {
            x = mouse.x - tipW - 16
        }
        if y < 4 {
            y = mouse.y + 18
        }
        x = min(max(6, x), max(6, bounds.width - tipW - 6))
        y = min(max(4, y), max(4, bounds.height - tipH - 4))
        tipOverlay.frame = NSRect(x: x, y: y, width: tipW, height: tipH)
    }

    fileprivate func selectSuggestion(_ item: EvolutionSuggestion) {
        hideTip()
        onSelectSuggestion?(item)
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
        hideTip()
        document.subviews.forEach { $0.removeFromSuperview() }
        rowViews.removeAll()
        for item in suggestions {
            let row = EvolutionRowView(frame: .zero)
            row.panel = self
            row.apply(item)
            document.addSubview(row)
            rowViews.append(row)
        }
        relayoutRows()
    }

    private func relayoutRows() {
        let width = max(scroll.contentSize.width, scroll.bounds.width, bounds.width)
        guard width > 1 else { return }
        let rowH: CGFloat = 40
        let gap: CGFloat = 3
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

// MARK: - Tip overlay (same window; ignores mouse)

private final class EvolutionTipOverlay: NSView {
    private let scroll = NSScrollView()
    private let textView = NSTextView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Theme.panel.cgColor
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        layer?.borderColor = Theme.divider.cgColor
        layer?.shadowOpacity = 0.2
        layer?.shadowRadius = 8
        layer?.shadowOffset = CGSize(width: 0, height: -2)

        textView.isEditable = false
        textView.isSelectable = false
        textView.drawsBackground = false
        textView.font = Theme.bodyFont(size: 12)
        textView.textColor = Theme.primaryText
        textView.textContainerInset = NSSize(width: 10, height: 8)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.documentView = textView
        addSubview(scroll)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        scroll.frame = bounds
        let w = max(1, bounds.width - 8)
        textView.textContainer?.containerSize = NSSize(width: w, height: .greatestFiniteMagnitude)
        if let lm = textView.layoutManager, let tc = textView.textContainer {
            lm.ensureLayout(for: tc)
            let used = lm.usedRect(for: tc)
            textView.frame = NSRect(x: 0, y: 0, width: w, height: max(bounds.height, used.height + 20))
        }
    }

    func setText(_ text: String) {
        textView.string = text
        needsLayout = true
    }

    func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        textView.textContainer?.containerSize = NSSize(width: max(1, width - 8), height: .greatestFiniteMagnitude)
        if let lm = textView.layoutManager, let tc = textView.textContainer {
            lm.ensureLayout(for: tc)
            let used = lm.usedRect(for: tc)
            return min(220, max(56, used.height + 24))
        }
        return 100
    }
}

// MARK: - Row

private final class EvolutionRowView: NSView {
    weak var panel: EvolutionPanelView?

    private let kindLabel = NSTextField(labelWithString: "")
    private let titleLabel = NSTextField(labelWithString: "")
    private let summaryLabel = NSTextField(labelWithString: "")
    private var suggestion: EvolutionSuggestion?
    private var tipText = ""
    private var trackingArea: NSTrackingArea?
    private var showTipWork: DispatchWorkItem?
    private var isHovering = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 5
        layer?.backgroundColor = Theme.background.cgColor

        for label in [kindLabel, titleLabel, summaryLabel] {
            label.isEditable = false
            label.isSelectable = false
            label.isBezeled = false
            label.drawsBackground = false
            label.refusesFirstResponder = true
            addSubview(label)
        }
        kindLabel.font = Theme.monoFont(size: 10)
        kindLabel.alignment = .center
        titleLabel.font = Theme.bodyFont(size: 12)
        titleLabel.textColor = Theme.primaryText
        titleLabel.lineBreakMode = .byTruncatingTail
        summaryLabel.font = Theme.bodyFont(size: 11)
        summaryLabel.textColor = Theme.secondaryText
        summaryLabel.lineBreakMode = .byTruncatingTail
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { false }

    /// `point` is in the **superview** coordinate system — must test `frame`, not `bounds`.
    /// Using bounds made only the y≈0…rowH band clickable (looked like “only first row works”).
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0.01, frame.contains(point) else { return nil }
        return self
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        kindLabel.frame = NSRect(x: 6, y: 10, width: 44, height: 20)
        titleLabel.frame = NSRect(x: 56, y: 18, width: max(40, w - 64), height: 16)
        summaryLabel.frame = NSRect(x: 56, y: 3, width: max(40, w - 64), height: 14)
    }

    override func mouseEntered(with event: NSEvent) {
        isHovering = true
        layer?.backgroundColor = Theme.divider.withAlphaComponent(0.45).cgColor
        scheduleTip(at: event.locationInWindow)
    }

    override func mouseMoved(with event: NSEvent) {
        guard isHovering else { return }
        panel?.moveTip(mouseInWindow: event.locationInWindow)
    }

    override func mouseExited(with event: NSEvent) {
        isHovering = false
        layer?.backgroundColor = Theme.background.cgColor
        showTipWork?.cancel()
        showTipWork = nil
        panel?.hideTip(from: self)
    }

    override func mouseDown(with event: NSEvent) {
        guard let suggestion else { return }
        showTipWork?.cancel()
        showTipWork = nil
        // Capture prompt now — panel may refresh rows on the next tick.
        let item = suggestion
        panel?.selectSuggestion(item)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    func apply(_ item: EvolutionSuggestion) {
        suggestion = item
        kindLabel.stringValue = item.kind.label
        kindLabel.textColor = kindColor(item.kind)
        titleLabel.stringValue = item.title
        let oneLine = item.prompt
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        summaryLabel.stringValue = TranscriptPreviewReader.abbreviate(oneLine, limit: 72)
        tipText = [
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

    private func scheduleTip(at mouseInWindow: NSPoint) {
        showTipWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isHovering else { return }
            self.panel?.showTip(text: self.tipText, from: self, mouseInWindow: mouseInWindow)
        }
        showTipWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }
}
