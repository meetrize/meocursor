import AppKit

/// Digit label with DSEG font, optical vertical centering, and a reliable custom tooltip
/// (AppKit `toolTip` often fails on borderless HUD panels / NSTextField labels).
final class KPIDigitView: NSView {
    private let label = NSTextField(labelWithString: "0")
    private var tracking: NSTrackingArea?
    private var tipText: String = ""

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        label.isEditable = false
        label.isBordered = false
        label.isSelectable = false
        label.drawsBackground = false
        label.refusesFirstResponder = true
        label.alignment = .center
        label.maximumNumberOfLines = 1
        label.font = Theme.kpiFont(size: 13)
        label.textColor = Theme.primaryText
        label.translatesAutoresizingMaskIntoConstraints = true
        addSubview(label)
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        label.sizeToFit()
        let w = max(14, label.fittingSize.width + 2)
        return NSSize(width: w, height: 24)
    }

    override var mouseDownCanMoveWindow: Bool { true }

    var stringValue: String {
        get { label.stringValue }
        set {
            label.stringValue = newValue
            invalidateIntrinsicContentSize()
            needsLayout = true
        }
    }

    var textColor: NSColor {
        get { label.textColor ?? Theme.primaryText }
        set { label.textColor = newValue }
    }

    func setFontSize(_ size: CGFloat) {
        label.font = Theme.kpiFont(size: size)
        invalidateIntrinsicContentSize()
        needsLayout = true
    }

    func setTip(_ text: String) {
        tipText = text
        // Keep AppKit tip as a secondary path (works in titled portal window).
        toolTip = text
        label.toolTip = text
    }

    override func layout() {
        super.layout()
        guard let font = label.font else { return }
        label.sizeToFit()
        let glyphH = max(1, font.ascender - font.descender)
        // DSEG has descender≈0 and a tall em-box; center the glyph box, then
        // nudge down slightly so digits read as vertically centered in the bar.
        let opticalNudge: CGFloat = 2.0
        var y = ((bounds.height - glyphH) * 0.5) - font.descender - opticalNudge
        y = y.rounded(.toNearestOrAwayFromZero)
        let w = max(label.fittingSize.width, 10)
        let x = ((bounds.width - w) * 0.5).rounded(.toNearestOrAwayFromZero)
        label.frame = NSRect(x: x, y: y, width: w, height: glyphH)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        tracking = area
        addTrackingArea(area)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0.01, bounds.contains(point) else { return nil }
        return self
    }

    override func mouseEntered(with event: NSEvent) {
        guard !tipText.isEmpty else { return }
        KPITooltipController.shared.show(tipText, relativeTo: self)
    }

    override func mouseExited(with event: NSEvent) {
        KPITooltipController.shared.hide(for: self)
    }
}

// MARK: - Custom tooltip (works on borderless floating panels)

private final class KPITooltipController {
    static let shared = KPITooltipController()

    private var panel: NSPanel?
    private var label: NSTextField?
    private weak var owner: NSView?

    func show(_ text: String, relativeTo view: NSView) {
        owner = view
        guard let window = view.window else { return }
        let tip = ensurePanel()
        label?.stringValue = text
        label?.sizeToFit()
        let pad: CGFloat = 8
        let size = NSSize(
            width: (label?.fittingSize.width ?? 40) + pad * 2,
            height: (label?.fittingSize.height ?? 14) + pad
        )
        tip.setContentSize(size)
        label?.frame = NSRect(
            x: pad,
            y: (size.height - (label?.fittingSize.height ?? 14)) * 0.5,
            width: size.width - pad * 2,
            height: label?.fittingSize.height ?? 14
        )

        let viewRect = view.convert(view.bounds, to: nil)
        let screenRect = window.convertToScreen(viewRect)
        var origin = NSPoint(
            x: screenRect.midX - size.width * 0.5,
            y: screenRect.minY - size.height - 6
        )
        if let screen = window.screen ?? NSScreen.main {
            let visible = screen.visibleFrame
            origin.x = min(max(origin.x, visible.minX + 4), visible.maxX - size.width - 4)
            if origin.y < visible.minY + 4 {
                origin.y = screenRect.maxY + 6
            }
        }
        tip.setFrameOrigin(origin)
        tip.orderFront(nil)
    }

    func hide(for view: NSView) {
        guard owner === view else { return }
        owner = nil
        panel?.orderOut(nil)
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let tip = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 80, height: 28),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        tip.isOpaque = false
        tip.backgroundColor = .clear
        tip.hasShadow = true
        tip.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 2)
        tip.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        tip.hidesOnDeactivate = false
        tip.isReleasedWhenClosed = false
        tip.ignoresMouseEvents = true

        let chrome = NSView(frame: tip.contentView?.bounds ?? .zero)
        chrome.wantsLayer = true
        chrome.layer?.backgroundColor = NSColor(calibratedWhite: 0.12, alpha: 0.92).cgColor
        chrome.layer?.cornerRadius = 6
        chrome.autoresizingMask = [.width, .height]
        tip.contentView = chrome

        let field = NSTextField(labelWithString: "")
        field.font = Theme.bodyFont(size: 11)
        field.textColor = .white
        field.drawsBackground = false
        field.isBordered = false
        field.alignment = .center
        chrome.addSubview(field)
        label = field
        panel = tip
        return tip
    }
}
