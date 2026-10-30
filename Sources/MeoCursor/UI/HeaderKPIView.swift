import AppKit
import QuartzCore

/// Compact titlebar strip. Leading inset clears the traffic lights under `fullSizeContentView`.
/// Narrow widths switch metric captions / status text to icons so the bar stays uncrowded.
final class HeaderKPIView: NSView {
    /// Space reserved for close / minimize / zoom on the left.
    static let trafficLightClearance: CGFloat = 86
    static let preferredHeight: CGFloat = 36

    private static let compactWidth: CGFloat = 620
    private static let ultraCompactWidth: CGFloat = 420

    /// Invoked when the user toggles the pin (always-on-top) control.
    var onTogglePin: ((Bool) -> Void)?
    /// Invoked when the user toggles the right activity panel.
    var onToggleActivityPanel: ((Bool) -> Void)?

    private let brandLabel = NSTextField(labelWithString: "MeoCursor")
    private let liveDot = PulseDotView()
    private let liveLabel = NSTextField(labelWithString: "在线")
    private let refreshLabel = NSTextField(labelWithString: "")
    private let refreshIcon = NSImageView()

    private let projectsValue = NSTextField(labelWithString: "0")
    private let projectsCaption = NSTextField(labelWithString: "项目")
    private let projectsIcon = NSImageView()
    private let busyValue = NSTextField(labelWithString: "0")
    private let busyCaption = NSTextField(labelWithString: "忙碌")
    private let busyIcon = NSImageView()
    private let sessionsValue = NSTextField(labelWithString: "0")
    private let sessionsCaption = NSTextField(labelWithString: "会话")
    private let sessionsIcon = NSImageView()

    private let activityPanelButton = NSButton()
    private let pinButton = NSButton()
    private var isPinned = false
    private var isActivityPanelVisible = true

    private var brandSpacer: NSView!
    private var liveSpacer: NSView!
    private var metricSpacers: [NSView] = []
    private var trailingSpacer: NSView!
    private var chromeMode: ChromeMode = .regular

    private enum ChromeMode {
        case regular
        case compact
        case ultra
    }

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

        configureMetricIcon(projectsIcon, symbol: "folder", tip: "项目")
        configureMetricIcon(busyIcon, symbol: "bolt.fill", tip: "忙碌")
        configureMetricIcon(sessionsIcon, symbol: "bubble.left.and.bubble.right", tip: "会话")
        configureMetricIcon(refreshIcon, symbol: "arrow.clockwise", tip: "刷新间隔")
        refreshIcon.contentTintColor = Theme.secondaryText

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

        brandSpacer = spacer(width: 14)
        liveSpacer = spacer(width: 6)
        let m1 = spacer(width: 18)
        let m2 = spacer(width: 18)
        trailingSpacer = spacer(width: 14)
        metricSpacers = [m1, m2]

        let stack = NSStackView(views: [
            brandLabel,
            brandSpacer,
            liveDot,
            liveLabel,
            liveSpacer,
            refreshIcon,
            refreshLabel,
            NSView(), // flexible middle
            metricInline(caption: projectsCaption, icon: projectsIcon, value: projectsValue),
            m1,
            metricInline(caption: busyCaption, icon: busyIcon, value: busyValue),
            m2,
            metricInline(caption: sessionsCaption, icon: sessionsIcon, value: sessionsValue),
            trailingSpacer,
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
        applyChromeMode(.regular)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let mode: ChromeMode
        if bounds.width < Self.ultraCompactWidth {
            mode = .ultra
        } else if bounds.width < Self.compactWidth {
            mode = .compact
        } else {
            mode = .regular
        }
        if mode != chromeMode {
            chromeMode = mode
            applyChromeMode(mode)
        }
    }

    func apply(_ snapshot: PortalSnapshot) {
        let live = snapshot.kpi.liveOK && snapshot.presence != .notRunning
        liveDot.setActive(live, color: live ? Theme.liveGreen : Theme.liveRed)
        liveLabel.stringValue = live ? "在线" : "离线"
        liveLabel.textColor = live ? Theme.liveGreen : Theme.liveRed
        liveDot.toolTip = live ? "在线" : "离线"
        refreshLabel.stringValue = String(format: "· 刷新 %.1f 秒", snapshot.kpi.refreshInterval)
        refreshIcon.toolTip = String(format: "刷新间隔 %.1f 秒", snapshot.kpi.refreshInterval)
        projectsValue.stringValue = "\(snapshot.kpi.projectCount)"
        projectsValue.toolTip = "项目 \(snapshot.kpi.projectCount)"
        busyValue.stringValue = "\(snapshot.kpi.busyCount)"
        busyValue.toolTip = "忙碌 \(snapshot.kpi.busyCount)"
        busyValue.textColor = snapshot.kpi.busyCount > 0 ? Theme.busy : Theme.primaryText
        sessionsValue.stringValue = "\(snapshot.kpi.sessionCount)"
        sessionsValue.toolTip = "会话 \(snapshot.kpi.sessionCount)"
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

    // MARK: - Chrome density

    private func applyChromeMode(_ mode: ChromeMode) {
        let iconMetrics = mode != .regular
        let hideStatusText = mode != .regular
        let hideBrand = mode == .ultra
        let tight = mode != .regular

        brandLabel.isHidden = hideBrand
        brandSpacer.isHidden = hideBrand
        liveLabel.isHidden = hideStatusText
        liveSpacer.isHidden = hideStatusText
        refreshLabel.isHidden = hideStatusText
        refreshIcon.isHidden = !hideStatusText

        projectsCaption.isHidden = iconMetrics
        projectsIcon.isHidden = !iconMetrics
        busyCaption.isHidden = iconMetrics
        busyIcon.isHidden = !iconMetrics
        sessionsCaption.isHidden = iconMetrics
        sessionsIcon.isHidden = !iconMetrics

        setSpacerWidth(brandSpacer, tight ? 8 : 14)
        setSpacerWidth(liveSpacer, tight ? 4 : 6)
        for s in metricSpacers {
            setSpacerWidth(s, tight ? 10 : 18)
        }
        setSpacerWidth(trailingSpacer, tight ? 8 : 14)
    }

    private func setSpacerWidth(_ view: NSView, _ width: CGFloat) {
        for c in view.constraints where c.firstAttribute == .width && c.firstItem as? NSView == view {
            c.constant = width
            return
        }
    }

    private func configureMetricIcon(_ view: NSImageView, symbol: String, tip: String) {
        view.imageScaling = .scaleProportionallyDown
        view.toolTip = tip
        if #available(macOS 11.0, *) {
            view.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
            view.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
        }
        view.contentTintColor = Theme.secondaryText
        view.translatesAutoresizingMaskIntoConstraints = false
        view.widthAnchor.constraint(equalToConstant: 14).isActive = true
        view.heightAnchor.constraint(equalToConstant: 14).isActive = true
        view.isHidden = true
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

    /// Horizontal metric: caption/icon + value.
    private func metricInline(caption: NSTextField, icon: NSImageView, value: NSTextField) -> NSStackView {
        let s = NSStackView(views: [caption, icon, value])
        s.orientation = .horizontal
        s.alignment = .centerY
        s.spacing = 5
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
