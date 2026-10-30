import AppKit
import QuartzCore

/// Compact titlebar strip. Leading inset clears the traffic lights under `fullSizeContentView`.
final class HeaderKPIView: NSView {
    /// Space reserved for close / minimize / zoom on the left.
    static let trafficLightClearance: CGFloat = 86
    static let preferredHeight: CGFloat = 36

    /// Invoked when the user toggles the pin (always-on-top) control.
    var onTogglePin: ((Bool) -> Void)?
    /// Invoked when the user toggles the right activity panel.
    var onToggleActivityPanel: ((Bool) -> Void)?

    private let brandLabel = NSTextField(labelWithString: "MeoCursor")
    private let liveDot = PulseDotView()
    private let liveLabel = NSTextField(labelWithString: "在线")
    private let refreshLabel = NSTextField(labelWithString: "")
    private let projectsValue = NSTextField(labelWithString: "0")
    private let projectsCaption = NSTextField(labelWithString: "项目")
    private let busyValue = NSTextField(labelWithString: "0")
    private let busyCaption = NSTextField(labelWithString: "忙碌")
    private let sessionsValue = NSTextField(labelWithString: "0")
    private let sessionsCaption = NSTextField(labelWithString: "会话")
    private let activityPanelButton = NSButton()
    private let pinButton = NSButton()
    private var isPinned = false
    private var isActivityPanelVisible = true

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Theme.background.cgColor

        brandLabel.font = Theme.titleFont(size: 14)
        brandLabel.textColor = Theme.primaryText
        liveLabel.font = Theme.monoFont(size: 11)
        liveLabel.textColor = Theme.secondaryText
        refreshLabel.font = Theme.monoFont(size: 11)
        refreshLabel.textColor = Theme.secondaryText

        for (value, caption) in [
            (projectsValue, projectsCaption),
            (busyValue, busyCaption),
            (sessionsValue, sessionsCaption),
        ] {
            caption.font = Theme.monoFont(size: 11)
            caption.textColor = Theme.secondaryText
            value.font = Theme.titleFont(size: 13)
            value.textColor = Theme.primaryText
        }

        configureActivityPanelButton()
        configurePinButton()

        let stack = NSStackView(views: [
            brandLabel,
            spacer(width: 14),
            liveDot,
            liveLabel,
            refreshLabel,
            NSView(), // flexible middle
            metricInline(projectsCaption, projectsValue),
            spacer(width: 18),
            metricInline(busyCaption, busyValue),
            spacer(width: 18),
            metricInline(sessionsCaption, sessionsValue),
            spacer(width: 14),
            activityPanelButton,
            pinButton,
        ])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        let hairline = HairlineView()
        hairline.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hairline)

        NSLayoutConstraint.activate([
            // Clear traffic lights; stay vertically centered in the slim bar.
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.trafficLightClearance),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -0.5),
            liveDot.widthAnchor.constraint(equalToConstant: 8),
            liveDot.heightAnchor.constraint(equalToConstant: 8),
            activityPanelButton.widthAnchor.constraint(equalToConstant: 26),
            activityPanelButton.heightAnchor.constraint(equalToConstant: 26),
            pinButton.widthAnchor.constraint(equalToConstant: 26),
            pinButton.heightAnchor.constraint(equalToConstant: 26),
            hairline.leadingAnchor.constraint(equalTo: leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: trailingAnchor),
            hairline.bottomAnchor.constraint(equalTo: bottomAnchor),
            hairline.heightAnchor.constraint(equalToConstant: 1),
        ])

        setActivityPanelVisible(Preferences.activityPanelVisible, notify: false)
        setPinned(Preferences.windowPinnedOnTop, notify: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func apply(_ snapshot: PortalSnapshot) {
        let live = snapshot.kpi.liveOK && snapshot.presence != .notRunning
        liveDot.setActive(live, color: live ? Theme.liveGreen : Theme.liveRed)
        liveLabel.stringValue = live ? "在线" : "离线"
        liveLabel.textColor = live ? Theme.liveGreen : Theme.liveRed
        refreshLabel.stringValue = String(format: "· 刷新 %.1f 秒", snapshot.kpi.refreshInterval)
        projectsValue.stringValue = "\(snapshot.kpi.projectCount)"
        busyValue.stringValue = "\(snapshot.kpi.busyCount)"
        busyValue.textColor = snapshot.kpi.busyCount > 0 ? Theme.busy : Theme.primaryText
        sessionsValue.stringValue = "\(snapshot.kpi.sessionCount)"
    }

    func setPinned(_ pinned: Bool, notify: Bool = true) {
        isPinned = pinned
        refreshPinAppearance()
        if notify {
            onTogglePin?(pinned)
        }
    }

    func setActivityPanelVisible(_ visible: Bool, notify: Bool = true) {
        isActivityPanelVisible = visible
        refreshActivityPanelAppearance()
        if notify {
            onToggleActivityPanel?(visible)
        }
    }

    private func configureActivityPanelButton() {
        activityPanelButton.bezelStyle = .inline
        activityPanelButton.isBordered = false
        activityPanelButton.setButtonType(.toggle)
        activityPanelButton.imagePosition = .imageOnly
        activityPanelButton.focusRingType = .none
        activityPanelButton.target = self
        activityPanelButton.action = #selector(activityPanelClicked(_:))
        activityPanelButton.toolTip = "隐藏右侧面板"
        if #available(macOS 11.0, *) {
            activityPanelButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        }
    }

    private func configurePinButton() {
        pinButton.bezelStyle = .inline
        pinButton.isBordered = false
        pinButton.setButtonType(.toggle)
        pinButton.imagePosition = .imageOnly
        pinButton.focusRingType = .none
        pinButton.target = self
        pinButton.action = #selector(pinClicked(_:))
        pinButton.toolTip = "钉在最上层"
        if #available(macOS 11.0, *) {
            pinButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        }
    }

    @objc private func activityPanelClicked(_ sender: NSButton) {
        setActivityPanelVisible(!isActivityPanelVisible, notify: true)
    }

    @objc private func pinClicked(_ sender: NSButton) {
        setPinned(!isPinned, notify: true)
    }

    private func refreshActivityPanelAppearance() {
        if #available(macOS 11.0, *) {
            let label = isActivityPanelVisible ? "隐藏右侧面板" : "显示右侧面板"
            activityPanelButton.image = NSImage(systemSymbolName: "sidebar.right", accessibilityDescription: label)
        } else {
            activityPanelButton.title = isActivityPanelVisible ? "▷" : "◁"
        }
        activityPanelButton.contentTintColor = isActivityPanelVisible ? Theme.busy : Theme.secondaryText
        activityPanelButton.state = isActivityPanelVisible ? .on : .off
        activityPanelButton.toolTip = isActivityPanelVisible ? "隐藏右侧面板" : "显示右侧面板"
    }

    private func refreshPinAppearance() {
        let symbol = isPinned ? "pin.fill" : "pin"
        if #available(macOS 11.0, *) {
            pinButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: isPinned ? "取消钉住" : "钉在最上层")
        } else {
            pinButton.title = isPinned ? "●" : "○"
        }
        pinButton.contentTintColor = isPinned ? Theme.busy : Theme.secondaryText
        pinButton.state = isPinned ? .on : .off
        pinButton.toolTip = isPinned ? "取消钉住（恢复普通层级）" : "钉在最上层"
    }

    /// Horizontal metric: `项目  5`
    private func metricInline(_ caption: NSTextField, _ value: NSTextField) -> NSStackView {
        let s = NSStackView(views: [caption, value])
        s.orientation = .horizontal
        s.alignment = .lastBaseline
        s.spacing = 6
        return s
    }

    private func spacer(width: CGFloat) -> NSView {
        let v = NSView()
        v.translatesAutoresizingMaskIntoConstraints = false
        v.widthAnchor.constraint(equalToConstant: width).isActive = true
        return v
    }
}

final class PulseDotView: NSView {
    private var active = false
    private var color: NSColor = Theme.liveGreen

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 4
        layer?.backgroundColor = color.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func setActive(_ on: Bool, color: NSColor) {
        self.color = color
        layer?.backgroundColor = color.cgColor
        if on && !active {
            active = true
            startBreathing()
        } else if !on {
            active = false
            layer?.removeAnimation(forKey: "breathe")
            layer?.opacity = 1
        }
    }

    private func startBreathing() {
        let anim = CABasicAnimation(keyPath: "opacity")
        anim.fromValue = 1.0
        anim.toValue = 0.45
        anim.duration = 1.2
        anim.autoreverses = true
        anim.repeatCount = .infinity
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer?.add(anim, forKey: "breathe")
    }
}

final class HairlineView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Theme.divider.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
