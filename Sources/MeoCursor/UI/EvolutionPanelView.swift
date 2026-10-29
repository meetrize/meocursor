import AppKit

/// Two-part self-evolution panel: fixed asks (top) + parsed suggestions (bottom).
final class EvolutionPanelView: NSView {
    var onParse: (() -> Void)?
    var onCancelWait: (() -> Void)?
    var onSelectSuggestion: ((EvolutionSuggestion) -> Void)?
    var onAutoSendChanged: ((Bool) -> Void)?
    var onRefreshAutoSendChanged: ((Bool) -> Void)?

    private let topLine = HairlineView()
    private let titleLabel = NSTextField(labelWithString: "AI 自进化区")
    private let statusLabel = NSTextField(labelWithString: "")
    private let parseButton = NSButton(title: "解析回答", target: nil, action: nil)
    private let refreshSendButton = NSButton(checkboxWithTitle: "点选直发", target: nil, action: nil)
    private let autoSendButton = NSButton(checkboxWithTitle: "建议即发", target: nil, action: nil)

    private let fixedHeader = NSTextField(labelWithString: "① 固定提问（点选填入 → 发给 Cursor）")
    private let parsedHeader = NSTextField(labelWithString: "② 回答拆解（解析后可点选填入）")
    private let fixedScroll = NSScrollView()
    private let parsedScroll = NSScrollView()
    private let fixedDoc = FlippedClipView()
    private let parsedDoc = FlippedClipView()
    private let parsedEmpty = NSTextField(wrappingLabelWithString: "")
    private let sectionDivider = HorizontalSplitDivider()
    private let tipOverlay = EvolutionTipOverlay()

    private var fixedRows: [EvolutionRowView] = []
    private var parsedRows: [EvolutionRowView] = []
    private var fixedItems: [EvolutionSuggestion] = []
    private var parsedItems: [EvolutionSuggestion] = []
    private var lastFixedIDs: [String] = []
    private var lastParsedIDs: [String] = []
    private var isWaiting = false
    private weak var tipOwner: EvolutionRowView?
    private var tipMouseInPanel: NSPoint?

    private static let toolbarH: CGFloat = 28
    private static let sectionHeaderH: CGFloat = 18
    private static let dividerH: CGFloat = 8
    private static let minScrollH: CGFloat = 48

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
        refreshSendButton.toolTip = "开启后，点击「固定提问」会直接发送到 Cursor"
        addSubview(refreshSendButton)

        autoSendButton.font = Theme.monoFont(size: 11)
        autoSendButton.target = self
        autoSendButton.action = #selector(autoSendToggled)
        autoSendButton.state = Preferences.evolutionAutoSend ? .on : .off
        autoSendButton.toolTip = "开启后，点击「回答拆解」建议会直接发送"
        addSubview(autoSendButton)

        for header in [fixedHeader, parsedHeader] {
            header.font = Theme.monoFont(size: 10)
            header.textColor = Theme.secondaryText
            addSubview(header)
        }

        configureScroll(fixedScroll, document: fixedDoc)
        configureScroll(parsedScroll, document: parsedDoc)
        addSubview(fixedScroll)
        addSubview(parsedScroll)

        sectionDivider.onDrag = { [weak self] y in self?.handleSectionDividerDrag(y) }
        sectionDivider.onDragEnded = { [weak self] in
            // Ratio already written during drag; keep final clamped value.
            _ = self
        }
        addSubview(sectionDivider)

        parsedEmpty.font = Theme.bodyFont(size: 11)
        parsedEmpty.textColor = Theme.secondaryText
        addSubview(parsedEmpty)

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

    private func configureScroll(_ scroll: NSScrollView, document: FlippedClipView) {
        document.wantsLayer = true
        document.layer?.backgroundColor = Theme.panel.cgColor
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        // Show scroller when content overflows; hide when it fits.
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder
        scroll.documentView = document
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        topLine.frame = NSRect(x: 0, y: h - 1, width: w, height: 1)

        let inset: CGFloat = 12
        titleLabel.frame = NSRect(x: inset, y: h - 22, width: 110, height: 16)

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
        let rsW = refreshSendButton.fittingSize.width
        x -= rsW
        refreshSendButton.frame = NSRect(x: x, y: topY, width: rsW, height: btnH)
        x -= 8
        let parseW = max(56, parseButton.frame.width)
        x -= parseW
        parseButton.frame = NSRect(x: x, y: topY, width: parseW, height: btnH)

        statusLabel.frame = NSRect(x: inset + 110, y: h - 22, width: max(40, x - inset - 118), height: 16)

        let sizes = sectionScrollHeights(bodyTop: h - Self.toolbarH)
        let headerH = Self.sectionHeaderH
        let divH = Self.dividerH

        // Top → bottom (non-flipped: high y is top).
        var cursor = h - Self.toolbarH
        fixedHeader.frame = NSRect(x: inset, y: cursor - headerH, width: max(0, w - inset * 2), height: headerH)
        cursor -= headerH
        fixedScroll.frame = NSRect(x: 0, y: cursor - sizes.fixed, width: w, height: sizes.fixed)
        cursor -= sizes.fixed
        sectionDivider.frame = NSRect(x: 0, y: cursor - divH, width: w, height: divH)
        cursor -= divH
        parsedHeader.frame = NSRect(x: inset, y: cursor - headerH, width: max(0, w - inset * 2), height: headerH)
        cursor -= headerH
        parsedScroll.frame = NSRect(x: 0, y: 0, width: w, height: max(0, cursor))
        parsedEmpty.frame = NSRect(
            x: inset,
            y: 8,
            width: max(0, w - inset * 2),
            height: max(40, cursor - 16)
        )

        relayout(rows: fixedRows, in: fixedDoc, scroll: fixedScroll)
        relayout(rows: parsedRows, in: parsedDoc, scroll: parsedScroll)
        layoutTipOverlay()
        addSubview(sectionDivider, positioned: .above, relativeTo: nil)
        addSubview(tipOverlay, positioned: .above, relativeTo: nil)
        window?.invalidateCursorRects(for: sectionDivider)
    }

    /// Heights of the two scroll viewports (not including section headers / divider).
    private func sectionScrollHeights(bodyTop: CGFloat) -> (fixed: CGFloat, parsed: CGFloat) {
        let headerH = Self.sectionHeaderH
        let divH = Self.dividerH
        let minS = Self.minScrollH
        let inner = max(0, bodyTop - headerH * 2 - divH)
        var fixed = floor(inner * Preferences.evolutionFixedSectionRatio)
        fixed = min(max(fixed, minS), max(minS, inner - minS))
        let parsed = max(minS, inner - fixed)
        // Re-clamp fixed if parsed ate the min.
        fixed = max(minS, inner - parsed)
        return (fixed, parsed)
    }

    private func handleSectionDividerDrag(_ yInPanel: CGFloat) {
        let bodyTop = bounds.height - Self.toolbarH
        let headerH = Self.sectionHeaderH
        let divH = Self.dividerH
        let minS = Self.minScrollH
        let inner = max(0, bodyTop - headerH * 2 - divH)
        guard inner > minS * 2 else { return }

        // Divider sits just below fixed scroll. Space above divider (excl. toolbar + fixed header)
        // is the fixed scroll height.
        let fixedScrollH = bodyTop - headerH - yInPanel - divH / 2
        let clamped = min(max(fixedScrollH, minS), inner - minS)
        Preferences.evolutionFixedSectionRatio = clamped / inner
        needsLayout = true
        layoutSubtreeIfNeeded()
        window?.invalidateCursorRects(for: sectionDivider)
    }

    func apply(state: EvolutionState) {
        fixedItems = state.fixedPrompts
        parsedItems = state.parsedSuggestions
        statusLabel.stringValue = state.statusDetail
        autoSendButton.state = Preferences.evolutionAutoSend ? .on : .off
        refreshSendButton.state = Preferences.evolutionRefreshAutoSend ? .on : .off

        isWaiting = (state.status == .waiting)
        parseButton.title = isWaiting ? "取消等待" : "解析回答"
        parseButton.sizeToFit()
        parseButton.isEnabled = state.projectID != nil

        syncRows(
            items: fixedItems,
            ids: &lastFixedIDs,
            rows: &fixedRows,
            document: fixedDoc,
            section: .fixed
        )
        syncRows(
            items: parsedItems,
            ids: &lastParsedIDs,
            rows: &parsedRows,
            document: parsedDoc,
            section: .parsed
        )

        let emptyParsed = parsedItems.isEmpty
        parsedEmpty.isHidden = !emptyParsed
        parsedScroll.isHidden = emptyParsed
        if emptyParsed {
            parsedEmpty.stringValue = emptyParsedMessage(for: state.status)
        }
        needsLayout = true
    }

    private enum Section { case fixed, parsed }

    private func syncRows(
        items: [EvolutionSuggestion],
        ids: inout [String],
        rows: inout [EvolutionRowView],
        document: FlippedClipView,
        section: Section
    ) {
        let newIDs = items.map(\.id)
        if newIDs != ids {
            document.subviews.forEach { $0.removeFromSuperview() }
            rows.removeAll()
            for item in items {
                let row = EvolutionRowView(frame: .zero)
                row.panel = self
                row.apply(item)
                document.addSubview(row)
                rows.append(row)
            }
            ids = newIDs
        } else {
            for (row, item) in zip(rows, items) {
                row.apply(item)
            }
        }
    }

    private func relayout(rows: [EvolutionRowView], in document: FlippedClipView, scroll: NSScrollView) {
        let width = max(scroll.contentSize.width, scroll.bounds.width, bounds.width)
        guard width > 1 else { return }
        let rowH: CGFloat = 36
        let gap: CGFloat = 2
        var y: CGFloat = 4
        for row in rows {
            row.frame = NSRect(x: 8, y: y, width: max(0, width - 16), height: rowH)
            y += rowH + gap
        }
        document.frame = NSRect(x: 0, y: 0, width: width, height: max(y + 4, scroll.bounds.height))
    }

    private func emptyParsedMessage(for status: EvolutionPanelStatus) -> String {
        switch status {
        case .needProject:
            return "先在左侧点选项目，再点上方固定提问。"
        case .waiting:
            return "已发送固定提问，等待 Cursor 结束后将自动拆解；也可手动点「解析回答」。"
        case .metaFilled:
            return "提问已填入下方输入框。发送后等回答结束，再点「解析回答」。"
        case .parseFailed(let msg):
            return "解析失败：\(msg)。可换一条固定提问重试，或检查回答是否含编号列表 / JSON。"
        case .busy:
            return "对话进行中…结束后点「解析回答」。"
        default:
            return "发送上方「固定提问」后，把 Cursor 的建议拆成可点选提示词列表。"
        }
    }

    // MARK: - Tip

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

    private func layoutTipOverlay() {
        guard !tipOverlay.isHidden else { return }
        let tipW = min(340, max(200, bounds.width * 0.55))
        let tipH = tipOverlay.preferredHeight(forWidth: tipW)
        let mouse = tipMouseInPanel ?? NSPoint(x: bounds.midX, y: bounds.midY)
        var x = mouse.x + 16
        var y = mouse.y - tipH - 12
        if x + tipW > bounds.width - 6 { x = mouse.x - tipW - 16 }
        if y < 4 { y = mouse.y + 18 }
        x = min(max(6, x), max(6, bounds.width - tipW - 6))
        y = min(max(4, y), max(4, bounds.height - tipH - 4))
        tipOverlay.frame = NSRect(x: x, y: y, width: tipW, height: tipH)
    }

    fileprivate func selectSuggestion(_ item: EvolutionSuggestion) {
        hideTip()
        onSelectSuggestion?(item)
    }

    // MARK: - Actions

    @objc private func parseOrCancelTapped() {
        if isWaiting { onCancelWait?() } else { onParse?() }
    }

    @objc private func autoSendToggled() {
        Preferences.evolutionAutoSend = autoSendButton.state == .on
        onAutoSendChanged?(Preferences.evolutionAutoSend)
    }

    @objc private func refreshSendToggled() {
        Preferences.evolutionRefreshAutoSend = refreshSendButton.state == .on
        onRefreshAutoSendChanged?(Preferences.evolutionRefreshAutoSend)
    }
}

// MARK: - Tip overlay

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
            return min(200, max(56, lm.usedRect(for: tc).height + 24))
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
        kindLabel.frame = NSRect(x: 6, y: 8, width: 44, height: 20)
        titleLabel.frame = NSRect(x: 56, y: 16, width: max(40, w - 64), height: 16)
        summaryLabel.frame = NSRect(x: 56, y: 2, width: max(40, w - 64), height: 14)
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
        summaryLabel.stringValue = TranscriptPreviewReader.abbreviate(oneLine, limit: 64)
        tipText = [
            "【\(item.kind.label)】\(item.title)",
            item.rationale.isEmpty ? nil : "依据：\(item.rationale)",
            "来源：\(sourceLabel(item.source))",
            "",
            item.prompt,
        ].compactMap { $0 }.joined(separator: "\n")
        needsLayout = true
    }

    private func sourceLabel(_ s: EvolutionSuggestion.Source) -> String {
        switch s {
        case .fixed: return "固定提问"
        case .parsed: return "回答拆解"
        case .skill: return "Skill JSON"
        case .heuristic: return "本地启发"
        case .demo: return "示例"
        }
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
