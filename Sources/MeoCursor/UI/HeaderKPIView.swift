import AppKit
import QuartzCore

/// Compact titlebar strip. Leading inset clears the traffic lights under `fullSizeContentView`.
/// Narrow widths: captions → icons → numbers-only (no icons), with tighter spacing.
final class HeaderKPIView: NSView {
    /// Space reserved for close / minimize / zoom on the left.
    static let trafficLightClearance: CGFloat = 86
    static let preferredHeight: CGFloat = 36
    /// Extra row under traffic lights when the strip is too narrow for side-by-side metrics.
    static let numbersOnlyHeight: CGFloat = 54

    private static let compactWidth: CGFloat = 620
    private static let ultraCompactWidth: CGFloat = 420
    /// Numbers only (no icons / captions / action buttons).
    private static let numbersOnlyWidth: CGFloat = 280
    /// Stack numbers on a second row (window ≈ 100pt).
    private static let numbersStackedWidth: CGFloat = 160

    static func chromeHeight(forWidth width: CGFloat) -> CGFloat {
        width < numbersStackedWidth ? numbersOnlyHeight : preferredHeight
    }

    /// Invoked when the user toggles the pin (always-on-top) control.
    var onTogglePin: ((Bool) -> Void)?
    /// Invoked when the user toggles the right activity panel.
    var onToggleActivityPanel: ((Bool) -> Void)?
    /// Invoked when the user clicks the toolbar refresh control (or ⌘R).
    var onRefresh: (() -> Void)?
    /// Invoked when the user enters compact toolbar display mode.
    var onEnterToolbarMode: (() -> Void)?

    private let brandLabel = NSTextField(labelWithString: "MeoCursor")
    private let liveDot = PulseDotView()
    private let liveLabel = NSTextField(labelWithString: "在线")
    private let refreshLabel = NSTextField(labelWithString: "")
    private let refreshButton = NSButton()

    private let projectsValue = KPIDigitView()
    private let projectsCaption = NSTextField(labelWithString: "项目")
    private let projectsIcon = NSImageView()
    private let busyValue = KPIDigitView()
    private let busyCaption = NSTextField(labelWithString: "忙碌")
    private let busyIcon = NSImageView()
    private let sessionsValue = KPIDigitView()
    private let sessionsCaption = NSTextField(labelWithString: "会话")
    private let sessionsIcon = NSImageView()
    private var projectsMetric: NSStackView!
    private var busyMetric: NSStackView!
    private var sessionsMetric: NSStackView!

    private let activityPanelButton = NSButton()
    private let toolbarModeButton = NSButton()
    private let pinButton = NSButton()
    private var isPinned = false
    private var isActivityPanelVisible = true
    private var lastRefreshInterval: TimeInterval = MCConfig.refreshInterval

    private var brandSpacer: NSView!
    private var liveSpacer: NSView!
    private var metricSpacers: [NSView] = []
    private var trailingSpacer: NSView!
    private var chromeStack: NSStackView!
    private var stackLeadingConstraint: NSLayoutConstraint!
    private var stackTrailingConstraint: NSLayoutConstraint!
    private var chromeMode: ChromeMode = .regular

    private enum ChromeMode {
        case regular
        case compact
        case ultra
        /// Only the three KPI digits; no icons / captions / toolbar buttons.
        case numbers
        /// Digits on a second row under the traffic lights (~100pt strip).
        case numbersStacked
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

        for caption in [projectsCaption, busyCaption, sessionsCaption] {
            caption.font = Theme.monoFont(size: 11)
            caption.textColor = Theme.secondaryText
        }
        for value in [projectsValue, busyValue, sessionsValue] {
            value.setFontSize(13)
            value.textColor = Theme.primaryText
        }
        projectsValue.setTip("打开项目")
        busyValue.setTip("忙碌")
        sessionsValue.setTip("会话")

        configureRefreshButton()
        configureActivityPanelButton()
        configureToolbarModeButton()
        configurePinButton()

        brandSpacer = spacer(width: 14)
        liveSpacer = spacer(width: 6)
        let m1 = spacer(width: 18)
        let m2 = spacer(width: 18)
        trailingSpacer = spacer(width: 14)
        metricSpacers = [m1, m2]

        projectsMetric = metricInline(caption: projectsCaption, icon: projectsIcon, value: projectsValue)
        busyMetric = metricInline(caption: busyCaption, icon: busyIcon, value: busyValue)
        sessionsMetric = metricInline(caption: sessionsCaption, icon: sessionsIcon, value: sessionsValue)

        let stack = NSStackView(views: [
            brandLabel,
            brandSpacer,
            liveDot,
            liveLabel,
            liveSpacer,
            refreshButton,
            refreshLabel,
            NSView(), // flexible middle
            projectsMetric,
            m1,
            busyMetric,
            m2,
            sessionsMetric,
            trailingSpacer,
            activityPanelButton,
            toolbarModeButton,
            pinButton,
        ])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.setContentCompressionResistancePriority(.fittingSizeCompression, for: .horizontal)
        chromeStack = stack
        addSubview(stack)

        // Text/buttons must not dictate the window's Auto Layout minimum width.
        for view in [
            brandLabel, liveLabel, refreshLabel,
            projectsCaption, projectsValue, projectsIcon,
            busyCaption, busyValue, busyIcon,
            sessionsCaption, sessionsValue, sessionsIcon,
            refreshButton, activityPanelButton, toolbarModeButton, pinButton, liveDot,
        ] as [NSView] {
            view.setContentCompressionResistancePriority(.fittingSizeCompression, for: .horizontal)
            view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        }

        let hairline = HairlineView()
        hairline.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hairline)

        stackLeadingConstraint = stack.leadingAnchor.constraint(
            equalTo: leadingAnchor,
            constant: Self.trafficLightClearance
        )
        stackTrailingConstraint = stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12)
        NSLayoutConstraint.activate([
            // Clear traffic lights; stay vertically centered in the slim bar.
            stackLeadingConstraint,
            stackTrailingConstraint,
            stack.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -0.5),
            liveDot.widthAnchor.constraint(equalToConstant: 8),
            liveDot.heightAnchor.constraint(equalToConstant: 8),
            refreshButton.widthAnchor.constraint(equalToConstant: 26),
            refreshButton.heightAnchor.constraint(equalToConstant: 26),
            activityPanelButton.widthAnchor.constraint(equalToConstant: 26),
            activityPanelButton.heightAnchor.constraint(equalToConstant: 26),
            toolbarModeButton.widthAnchor.constraint(equalToConstant: 26),
            toolbarModeButton.heightAnchor.constraint(equalToConstant: 26),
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
        if bounds.width < Self.numbersStackedWidth {
            mode = .numbersStacked
        } else if bounds.width < Self.numbersOnlyWidth {
            mode = .numbers
        } else if bounds.width < Self.ultraCompactWidth {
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
        lastRefreshInterval = snapshot.kpi.refreshInterval
        refreshLabel.stringValue = String(format: "· %.1f 秒", snapshot.kpi.refreshInterval)
        updateRefreshToolTip()
        projectsValue.stringValue = "\(snapshot.kpi.projectCount)"
        projectsValue.setTip("打开项目")
        busyValue.stringValue = "\(snapshot.kpi.busyCount)"
        busyValue.setTip("忙碌")
        busyValue.textColor = snapshot.kpi.busyCount > 0 ? Theme.busy : Theme.primaryText
        sessionsValue.stringValue = "\(snapshot.kpi.sessionCount)"
        sessionsValue.setTip("会话")
    }

    /// Brief highlight after a manual refresh is triggered.
    func flashRefresh() {
        refreshButton.contentTintColor = Theme.busy
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            self?.refreshButton.contentTintColor = Theme.secondaryText
        }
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
        let numbersOnly = mode == .numbers || mode == .numbersStacked
        let iconMetrics = mode == .compact || mode == .ultra
        let hideStatusText = mode != .regular
        let hideBrand = mode == .ultra || numbersOnly
        let tight = mode != .regular
        let stacked = mode == .numbersStacked

        chromeStack.isHidden = false
        stackLeadingConstraint.isActive = true
        stackTrailingConstraint.isActive = true

        if stacked {
            // Second row under traffic lights — full width, digits only, minimal gaps.
            stackLeadingConstraint.constant = 6
            stackTrailingConstraint.constant = -6
            chromeStack.spacing = 2
            chromeStack.edgeInsets = NSEdgeInsets(top: 16, left: 0, bottom: 0, right: 0)
        } else if numbersOnly {
            stackLeadingConstraint.constant = Self.trafficLightClearance
            stackTrailingConstraint.constant = -6
            chromeStack.spacing = 2
            chromeStack.edgeInsets = .init()
        } else {
            stackLeadingConstraint.constant = Self.trafficLightClearance
            stackTrailingConstraint.constant = -12
            chromeStack.spacing = tight ? 4 : 6
            chromeStack.edgeInsets = .init()
        }

        brandLabel.isHidden = hideBrand
        brandSpacer.isHidden = hideBrand
        liveLabel.isHidden = hideStatusText
        liveSpacer.isHidden = hideStatusText || numbersOnly
        refreshLabel.isHidden = hideStatusText
        liveDot.isHidden = numbersOnly
        refreshButton.isHidden = numbersOnly
        activityPanelButton.isHidden = numbersOnly
        toolbarModeButton.isHidden = numbersOnly
        pinButton.isHidden = numbersOnly
        trailingSpacer.isHidden = numbersOnly

        // Numbers-only / stacked: digits only — never icons or captions.
        projectsCaption.isHidden = iconMetrics || numbersOnly
        projectsIcon.isHidden = !iconMetrics || numbersOnly
        projectsValue.isHidden = false
        busyCaption.isHidden = iconMetrics || numbersOnly
        busyIcon.isHidden = !iconMetrics || numbersOnly
        busyValue.isHidden = false
        sessionsCaption.isHidden = iconMetrics || numbersOnly
        sessionsIcon.isHidden = !iconMetrics || numbersOnly
        sessionsValue.isHidden = false
        for s in metricSpacers {
            s.isHidden = false
        }

        let valueFontSize: CGFloat = numbersOnly ? (stacked ? 12 : 13) : 13
        for value in [projectsValue, busyValue, sessionsValue] {
            value.setFontSize(valueFontSize)
            value.setContentCompressionResistancePriority(
                numbersOnly ? .defaultHigh : .fittingSizeCompression,
                for: .horizontal
            )
        }

        setSpacerWidth(brandSpacer, tight ? 8 : 14)
        setSpacerWidth(liveSpacer, tight ? 4 : 6)
        let metricGap: CGFloat
        switch mode {
        case .numbersStacked: metricGap = 4
        case .numbers: metricGap = 6
        case .ultra, .compact: metricGap = 10
        case .regular: metricGap = 18
        }
        for s in metricSpacers {
            setSpacerWidth(s, metricGap)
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

    private func configureRefreshButton() {
        refreshButton.bezelStyle = .inline
        refreshButton.isBordered = false
        refreshButton.setButtonType(.momentaryChange)
        refreshButton.imagePosition = .imageOnly
        refreshButton.focusRingType = .none
        refreshButton.target = self
        refreshButton.action = #selector(refreshClicked(_:))
        refreshButton.contentTintColor = Theme.secondaryText
        if #available(macOS 11.0, *) {
            refreshButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            refreshButton.image = NSImage(
                systemSymbolName: "arrow.clockwise",
                accessibilityDescription: "立即刷新"
            )
        } else {
            refreshButton.title = "↻"
        }
        updateRefreshToolTip()
    }

    private func updateRefreshToolTip() {
        refreshButton.toolTip = String(
            format: "立即重新检测状态（⌘R）· 自动间隔 %.1f 秒",
            lastRefreshInterval
        )
    }

    @objc private func refreshClicked(_ sender: Any?) {
        onRefresh?()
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

    private func configureToolbarModeButton() {
        toolbarModeButton.bezelStyle = .inline
        toolbarModeButton.isBordered = false
        toolbarModeButton.setButtonType(.momentaryChange)
        toolbarModeButton.imagePosition = .imageOnly
        toolbarModeButton.focusRingType = .none
        toolbarModeButton.target = self
        toolbarModeButton.action = #selector(toolbarModeClicked(_:))
        toolbarModeButton.toolTip = "工具条模式（⌘⇧T）"
        toolbarModeButton.contentTintColor = Theme.secondaryText
        if #available(macOS 11.0, *) {
            toolbarModeButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            toolbarModeButton.image = NSImage(
                systemSymbolName: "rectangle.topthird.inset.filled",
                accessibilityDescription: "工具条模式"
            )
        } else {
            toolbarModeButton.title = "▬"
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

    @objc private func toolbarModeClicked(_ sender: Any?) {
        onEnterToolbarMode?()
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
    private func metricInline(caption: NSTextField, icon: NSImageView, value: KPIDigitView) -> NSStackView {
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
