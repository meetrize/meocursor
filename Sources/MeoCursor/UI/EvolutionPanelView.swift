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

    private let fixedHeader = NSTextField(labelWithString: "① 固定提问")
    private let parsedHeader = NSTextField(labelWithString: "② 回答拆解（符合格式时自动解析）")
    private let fixedScroll = NSScrollView()
    private let parsedScroll = NSScrollView()
    private let fixedDoc = FlippedClipView()
    private let parsedDoc = FlippedClipView()
    private let parsedEmpty = NSTextField(wrappingLabelWithString: "")
    private let sectionDivider = HorizontalSplitDivider()
    private let tipOverlay = EvolutionTipOverlay()

    private var fixedChips: [EvolutionChipButton] = []
    private var parsedRows: [EvolutionRowView] = []
    private var fixedItems: [EvolutionSuggestion] = []
    private var parsedItems: [EvolutionSuggestion] = []
    private var lastFixedIDs: [String] = []
    private var lastParsedIDs: [String] = []
    private var isWaiting = false
    private weak var tipOwner: NSView?
    private var tipMouseInPanel: NSPoint?
    /// Locked when tip is shown; moveTip only repositions, never resizes.
    private var tipLockedSize: NSSize = .zero

    private static let toolbarH: CGFloat = 28
    private static let sectionHeaderH: CGFloat = 18
    private static let dividerH: CGFloat = 8
    private static let minFixedScrollH: CGFloat = 34
    private static let minParsedScrollH: CGFloat = 56
    private static let chipH: CGFloat = 26
    private static let chipGap: CGFloat = 6
    fileprivate static let chipMaxW: CGFloat = 280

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

        configureScroll(fixedScroll, document: fixedDoc, horizontal: true)
        configureScroll(parsedScroll, document: parsedDoc, horizontal: false)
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

    private func configureScroll(_ scroll: NSScrollView, document: FlippedClipView, horizontal: Bool) {
        document.wantsLayer = true
        document.layer?.backgroundColor = Theme.panel.cgColor
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = !horizontal
        scroll.hasHorizontalScroller = horizontal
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

        refreshSendButton.sizeToFit()
        autoSendButton.sizeToFit()
        parseButton.sizeToFit()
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

        // 「解析回答」 sits on the right of the 回答拆解 section header.
        let parseW = max(56, parseButton.fittingSize.width)
        let parsedHeaderY = cursor - headerH
        parseButton.frame = NSRect(
            x: w - inset - parseW,
            y: parsedHeaderY + (headerH - btnH) / 2,
            width: parseW,
            height: btnH
        )
        parsedHeader.frame = NSRect(
            x: inset,
            y: parsedHeaderY,
            width: max(0, w - inset * 2 - parseW - 8),
            height: headerH
        )
        cursor -= headerH
        parsedScroll.frame = NSRect(x: 0, y: 0, width: w, height: max(0, cursor))
        parsedEmpty.frame = NSRect(
            x: inset,
            y: 8,
            width: max(0, w - inset * 2),
            height: max(40, cursor - 16)
        )

        relayoutChips()
        relayoutParsedRows()
        layoutTipOverlay()
        addSubview(sectionDivider, positioned: .above, relativeTo: nil)
        addSubview(tipOverlay, positioned: .above, relativeTo: nil)
        window?.invalidateCursorRects(for: sectionDivider)
    }

    /// Heights of the two scroll viewports (not including section headers / divider).
    private func sectionScrollHeights(bodyTop: CGFloat) -> (fixed: CGFloat, parsed: CGFloat) {
        let headerH = Self.sectionHeaderH
        let divH = Self.dividerH
        let minFixed = Self.minFixedScrollH
        let minParsed = Self.minParsedScrollH
        let inner = max(0, bodyTop - headerH * 2 - divH)
        // Prefer a compact chip strip; ratio still allows dragging taller for wrap.
        let preferredCompact = Self.chipH + 12
        var fixed = floor(inner * Preferences.evolutionFixedSectionRatio)
        fixed = max(fixed, preferredCompact)
        fixed = min(max(fixed, minFixed), max(minFixed, inner - minParsed))
        let parsed = max(minParsed, inner - fixed)
        fixed = max(minFixed, inner - parsed)
        return (fixed, parsed)
    }

    private func handleSectionDividerDrag(_ yInPanel: CGFloat) {
        let bodyTop = bounds.height - Self.toolbarH
        let headerH = Self.sectionHeaderH
        let divH = Self.dividerH
        let minFixed = Self.minFixedScrollH
        let minParsed = Self.minParsedScrollH
        let inner = max(0, bodyTop - headerH * 2 - divH)
        guard inner > minFixed + minParsed else { return }

        let fixedScrollH = bodyTop - headerH - yInPanel - divH / 2
        let clamped = min(max(fixedScrollH, minFixed), inner - minParsed)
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

        syncFixedChips(items: fixedItems)
        syncParsedRows(items: parsedItems)

        let emptyParsed = parsedItems.isEmpty
        parsedEmpty.isHidden = !emptyParsed
        parsedScroll.isHidden = emptyParsed
        if emptyParsed {
            parsedEmpty.stringValue = emptyParsedMessage(for: state.status)
        }
        needsLayout = true
    }

    private func syncFixedChips(items: [EvolutionSuggestion]) {
        let newIDs = items.map(\.id)
        if newIDs != lastFixedIDs {
            fixedDoc.subviews.forEach { $0.removeFromSuperview() }
            fixedChips.removeAll()
            for item in items {
                let chip = EvolutionChipButton(frame: .zero)
                chip.panel = self
                chip.apply(item)
                fixedDoc.addSubview(chip)
                fixedChips.append(chip)
            }
            lastFixedIDs = newIDs
        } else {
            for (chip, item) in zip(fixedChips, items) {
                chip.apply(item)
            }
        }
    }

    private func syncParsedRows(items: [EvolutionSuggestion]) {
        let newIDs = items.map(\.id)
        if newIDs != lastParsedIDs {
            parsedDoc.subviews.forEach { $0.removeFromSuperview() }
            parsedRows.removeAll()
            for item in items {
                let row = EvolutionRowView(frame: .zero)
                row.panel = self
                row.apply(item)
                parsedDoc.addSubview(row)
                parsedRows.append(row)
            }
            lastParsedIDs = newIDs
        } else {
            for (row, item) in zip(parsedRows, items) {
                row.apply(item)
            }
        }
    }

    /// Compact chips: wrap horizontally within width; overflow → vertical scroll in fixed strip.
    private func relayoutChips() {
        let viewportW = max(fixedScroll.bounds.width, bounds.width)
        guard viewportW > 1 else { return }
        let inset: CGFloat = 8
        let chipH = Self.chipH
        let gap = Self.chipGap
        var x = inset
        var y: CGFloat = 6
        let maxX = viewportW - inset

        for chip in fixedChips {
            let w = chip.preferredWidth()
            if x > inset, x + w > maxX {
                x = inset
                y += chipH + gap
            }
            chip.frame = NSRect(x: x, y: y, width: w, height: chipH)
            x += w + gap
        }
        let contentH = y + chipH + 6
        fixedDoc.frame = NSRect(
            x: 0,
            y: 0,
            width: viewportW,
            height: max(contentH, fixedScroll.bounds.height)
        )
    }

    private func relayoutParsedRows() {
        let width = max(parsedScroll.contentSize.width, parsedScroll.bounds.width, bounds.width)
        guard width > 1 else { return }
        let rowH: CGFloat = 36
        let gap: CGFloat = 2
        var y: CGFloat = 4
        for row in parsedRows {
            row.frame = NSRect(x: 8, y: y, width: max(0, width - 16), height: rowH)
            y += rowH + gap
        }
        parsedDoc.frame = NSRect(x: 0, y: 0, width: width, height: max(y + 4, parsedScroll.bounds.height))
    }

    private func emptyParsedMessage(for status: EvolutionPanelStatus) -> String {
        switch status {
        case .needProject:
            return "先在左侧点选项目，再点上方固定提问。"
        case .waiting:
            return "已发送固定提问，等待 Cursor 结束后将自动拆解；也可手动点右侧「解析回答」。"
        case .metaFilled:
            return "提问已填入下方输入框。发送后等回答结束会自动拆解；也可手动点「解析回答」。"
        case .parseFailed(let msg):
            return "解析失败：\(msg)。可换一条固定提问重试，或检查回答是否含编号列表 / JSON。"
        case .busy:
            return "对话进行中…结束后若回答符合格式将自动拆解。"
        default:
            return "发送上方「固定提问」后，符合格式的回答会自动拆成可点选提示词；也可手动点「解析回答」。"
        }
    }

    // MARK: - Tip

    fileprivate func showTip(text: String, from owner: NSView, mouseInWindow: NSPoint) {
        tipOwner = owner
        tipMouseInPanel = convert(mouseInWindow, from: nil)
        tipOverlay.setText(text)
        tipOverlay.isHidden = false
        // Measure once on show; keep size fixed while moving / hovering.
        tipLockedSize = measureTipSize()
        layoutTipOverlay(remeasure: false)
        addSubview(tipOverlay, positioned: .above, relativeTo: nil)
    }

    fileprivate func moveTip(mouseInWindow: NSPoint) {
        guard !tipOverlay.isHidden else { return }
        tipMouseInPanel = convert(mouseInWindow, from: nil)
        layoutTipOverlay(remeasure: false)
    }

    fileprivate func hideTip(from owner: NSView? = nil) {
        if let owner, tipOwner != nil, tipOwner !== owner { return }
        tipOwner = nil
        tipMouseInPanel = nil
        tipLockedSize = .zero
        tipOverlay.isHidden = true
    }

    /// Default panel height; shrink only for short content; scroll when taller.
    private func measureTipSize() -> NSSize {
        let tipW = min(bounds.width - 16, max(380, bounds.width * 0.72))
        let defaultH = min(bounds.height - 16, max(280, bounds.height * 0.55))
        let tipH = tipOverlay.heightFitting(width: tipW, defaultHeight: defaultH, minHeight: 96)
        return NSSize(width: tipW, height: tipH)
    }

    private func layoutTipOverlay(remeasure: Bool = false) {
        guard !tipOverlay.isHidden else { return }
        if remeasure || tipLockedSize.width < 1 || tipLockedSize.height < 1 {
            tipLockedSize = measureTipSize()
        }
        let tipW = tipLockedSize.width
        let tipH = tipLockedSize.height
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
    private var contentHeight: CGFloat = 80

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
        textView.font = Theme.bodyFont(size: 13)
        textView.textColor = Theme.primaryText
        textView.textContainerInset = NSSize(width: 14, height: 12)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 0

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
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
            let inset = textView.textContainerInset
            contentHeight = ceil(used.height + inset.height * 2 + 4)
            // Document taller than viewport → vertical scroller; never resize the tip panel here.
            textView.frame = NSRect(x: 0, y: 0, width: w, height: max(contentHeight, bounds.height))
        }
        scroll.hasVerticalScroller = contentHeight > bounds.height + 1
    }

    func setText(_ text: String) {
        textView.string = text
        needsLayout = true
    }

    /// Prefer a fixed `defaultHeight`. Shrink only when content is shorter; never grow past default.
    func heightFitting(width: CGFloat, defaultHeight: CGFloat, minHeight: CGFloat) -> CGFloat {
        let w = max(1, width - 8)
        textView.textContainer?.containerSize = NSSize(width: w, height: .greatestFiniteMagnitude)
        textView.frame = NSRect(x: 0, y: 0, width: w, height: 10_000)
        if let lm = textView.layoutManager, let tc = textView.textContainer {
            lm.ensureLayout(for: tc)
            let used = lm.usedRect(for: tc)
            let inset = textView.textContainerInset
            contentHeight = ceil(used.height + inset.height * 2 + 4)
            if contentHeight <= defaultHeight {
                return max(minHeight, contentHeight)
            }
            return defaultHeight
        }
        return defaultHeight
    }
}

// MARK: - Compact chip (fixed asks)

private final class EvolutionChipButton: NSView {
    weak var panel: EvolutionPanelView?

    private var suggestion: EvolutionSuggestion?
    private var titleText = ""
    private var titleColor: NSColor = Theme.primaryText
    private var tipText = ""
    private var trackingArea: NSTrackingArea?
    private var showTipWork: DispatchWorkItem?
    private var isHovering = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 13
        layer?.backgroundColor = Theme.background.cgColor
        layer?.borderWidth = 1
        layer?.borderColor = Theme.divider.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { false }
    override var isFlipped: Bool { true }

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

    override func draw(_ dirtyRect: NSRect) {
        // Draw title truly centered H+V (no NSTextField cell padding).
        let font = Theme.monoFont(size: 11)
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byClipping
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: titleColor,
            .paragraphStyle: style,
        ]
        let opts: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        let textSize = (titleText as NSString).boundingRect(
            with: NSSize(width: bounds.width, height: .greatestFiniteMagnitude),
            options: opts,
            attributes: attrs
        ).size
        let h = ceil(textSize.height)
        let y = ((bounds.height - h) / 2).rounded(.toNearestOrAwayFromZero)
        (titleText as NSString).draw(
            with: NSRect(x: 0, y: y, width: bounds.width, height: h),
            options: opts,
            attributes: attrs
        )
    }

    func preferredWidth() -> CGFloat {
        let font = Theme.monoFont(size: 11)
        let size = (titleText as NSString).size(withAttributes: [.font: font])
        return min(EvolutionPanelView.chipMaxW, max(52, ceil(size.width) + 24))
    }

    func apply(_ item: EvolutionSuggestion) {
        suggestion = item
        titleText = item.title
        titleColor = kindColor(item.kind)
        tipText = [
            "【\(item.kind.label)】\(item.title)",
            item.rationale.isEmpty ? nil : "依据：\(item.rationale)",
            "来源：固定提问",
            "",
            item.prompt,
        ].compactMap { $0 }.joined(separator: "\n")
        needsDisplay = true
    }

    override func mouseEntered(with event: NSEvent) {
        isHovering = true
        layer?.backgroundColor = Theme.divider.withAlphaComponent(0.55).cgColor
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
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
    }
}

// MARK: - Parsed row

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
