import AppKit

final class PortalRootView: NSView {
    let header = HeaderKPIView()
    let projects = ProjectWallView()
    let activity = ActivityFeedView()
    let footer = FooterStatusView()

    private let divider = SplitDividerView()
    private var projectsWidthConstraint: NSLayoutConstraint!
    private var projectsTrailingConstraint: NSLayoutConstraint!
    private var dividerWidthConstraint: NSLayoutConstraint!
    private var activityLeadingConstraint: NSLayoutConstraint!
    private var activityTrailingConstraint: NSLayoutConstraint!
    private var activityZeroWidthConstraint: NSLayoutConstraint!
    private var footerHeightConstraint: NSLayoutConstraint!
    private var headerHeightConstraint: NSLayoutConstraint!
    private var isDraggingSplit = false
    private var isActivityPanelVisible = true

    /// Fits a single compact icon column when the activity panel is hidden.
    private static let minProjectsWidth: CGFloat = 48
    private static let minActivityWidth: CGFloat = 100
    private static let dividerHitWidth: CGFloat = 8
    /// Below this width, auto-collapse the activity column so the window can become a strip.
    private static let toolbarCollapseWidth: CGFloat = 200

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Theme.background.cgColor

        for view in [header, projects, activity, footer, divider] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            // Never let subviews' intrinsic widths raise the window's Auto Layout minimum.
            view.setContentCompressionResistancePriority(.fittingSizeCompression, for: .horizontal)
            view.setContentHuggingPriority(.defaultLow, for: .horizontal)
            addSubview(view)
        }

        projectsWidthConstraint = projects.widthAnchor.constraint(equalToConstant: 420)
        projectsWidthConstraint.priority = NSLayoutConstraint.Priority(rawValue: 750)
        projectsTrailingConstraint = projects.trailingAnchor.constraint(equalTo: trailingAnchor)
        projectsTrailingConstraint.priority = .required
        projectsTrailingConstraint.isActive = false
        dividerWidthConstraint = divider.widthAnchor.constraint(equalToConstant: Self.dividerHitWidth)
        activityLeadingConstraint = activity.leadingAnchor.constraint(equalTo: divider.trailingAnchor)
        activityTrailingConstraint = activity.trailingAnchor.constraint(equalTo: trailingAnchor)
        activityZeroWidthConstraint = activity.widthAnchor.constraint(equalToConstant: 0)
        activityZeroWidthConstraint.priority = .required
        activityZeroWidthConstraint.isActive = false

        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: trailingAnchor),
            header.topAnchor.constraint(equalTo: topAnchor),

            footer.leadingAnchor.constraint(equalTo: leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: bottomAnchor),


            projects.leadingAnchor.constraint(equalTo: leadingAnchor),
            projects.topAnchor.constraint(equalTo: header.bottomAnchor),
            projects.bottomAnchor.constraint(equalTo: footer.topAnchor),
            projectsWidthConstraint,

            divider.leadingAnchor.constraint(equalTo: projects.trailingAnchor),
            divider.topAnchor.constraint(equalTo: header.bottomAnchor),
            divider.bottomAnchor.constraint(equalTo: footer.topAnchor),
            dividerWidthConstraint,

            activityLeadingConstraint,
            activityTrailingConstraint,
            activity.topAnchor.constraint(equalTo: header.bottomAnchor),
            activity.bottomAnchor.constraint(equalTo: footer.topAnchor),
        ])
        headerHeightConstraint = header.heightAnchor.constraint(
            equalToConstant: HeaderKPIView.preferredHeight
        )
        headerHeightConstraint.isActive = true
        footerHeightConstraint = footer.heightAnchor.constraint(equalToConstant: 30)
        footerHeightConstraint.isActive = true

        divider.onDrag = { [weak self] locationInRoot in
            self?.handleSplitDrag(locationInRoot.x)
        }
        divider.onDragEnded = { [weak self] in
            self?.isDraggingSplit = false
            self?.persistSplitRatio()
        }

        header.onToggleActivityPanel = { [weak self] visible in
            self?.setActivityPanelVisible(visible, persist: true)
        }
        setActivityPanelVisible(Preferences.activityPanelVisible, persist: false)
        header.setActivityPanelVisible(Preferences.activityPanelVisible, notify: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        guard !isDraggingSplit, bounds.width > 0 else { return }
        // Dragging to a toolbar strip: drop the right column so Auto Layout cannot block resize.
        if bounds.width < Self.toolbarCollapseWidth, isActivityPanelVisible {
            setActivityPanelVisible(false, persist: false)
            header.setActivityPanelVisible(false, notify: false)
        }
        let headerH = HeaderKPIView.chromeHeight(forWidth: bounds.width)
        if abs(headerHeightConstraint.constant - headerH) > 0.5 {
            headerHeightConstraint.constant = headerH
        }
        let stripFooter: CGFloat = bounds.width < 200 ? 1 : 30
        if abs(footerHeightConstraint.constant - stripFooter) > 0.5 {
            footerHeightConstraint.constant = stripFooter
        }
        if isActivityPanelVisible {
            applyRatio(Preferences.projectsColumnRatio)
        }
    }

    func apply(_ snapshot: PortalSnapshot) {
        header.apply(snapshot)
        projects.apply(snapshot)
        activity.apply(snapshot)
        footer.apply(snapshot)
    }

    func setActivityPanelVisible(_ visible: Bool, persist: Bool) {
        if persist {
            Preferences.activityPanelVisible = visible
        }
        isActivityPanelVisible = visible
        activity.isHidden = !visible
        divider.isHidden = !visible

        if visible {
            activityZeroWidthConstraint.isActive = false
            projectsTrailingConstraint.isActive = false
            projectsWidthConstraint.isActive = true
            dividerWidthConstraint.constant = Self.dividerHitWidth
            activityLeadingConstraint.isActive = true
            activityTrailingConstraint.isActive = true
            applyRatio(Preferences.projectsColumnRatio)
        } else {
            // Detach activity from the horizontal chain and force width 0 so its
            // intrinsic size cannot raise the window's Auto Layout minimum.
            activityLeadingConstraint.isActive = false
            activityTrailingConstraint.isActive = false
            activityZeroWidthConstraint.isActive = true
            dividerWidthConstraint.constant = 0
            projectsWidthConstraint.isActive = false
            projectsTrailingConstraint.isActive = true
        }
        needsLayout = true
        layoutSubtreeIfNeeded()
        window?.invalidateCursorRects(for: divider)
    }

    // MARK: - Split

    private func handleSplitDrag(_ x: CGFloat) {
        guard isActivityPanelVisible else { return }
        isDraggingSplit = true
        let maxProjects = max(Self.minProjectsWidth, bounds.width - Self.minActivityWidth - Self.dividerHitWidth)
        let width = min(max(x, Self.minProjectsWidth), maxProjects)
        projectsWidthConstraint.constant = width
        needsLayout = true
        layoutSubtreeIfNeeded()
        window?.invalidateCursorRects(for: divider)
    }

    private func persistSplitRatio() {
        guard isActivityPanelVisible, bounds.width > 0 else { return }
        let ratio = projectsWidthConstraint.constant / bounds.width
        Preferences.projectsColumnRatio = min(max(ratio, 0.2), 0.8)
    }

    private func applyRatio(_ ratio: CGFloat) {
        guard isActivityPanelVisible else { return }
        let maxProjects = max(Self.minProjectsWidth, bounds.width - Self.minActivityWidth - Self.dividerHitWidth)
        let width = min(max(bounds.width * ratio, Self.minProjectsWidth), maxProjects)
        if abs(projectsWidthConstraint.constant - width) > 0.5 {
            projectsWidthConstraint.constant = width
        }
    }
}

/// Wide hit-target between columns; draws a 1pt hairline and shows ↔ cursor.
private final class SplitDividerView: NSView {
    var onDrag: ((NSPoint) -> Void)?
    var onDragEnded: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        // Opaque-enough so AppKit doesn't treat us as "window background".
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Window has `isMovableByWindowBackground`; without this, drag moves the window.
    override var mouseDownCanMoveWindow: Bool { false }

    override func resetCursorRects() {
        guard !isHidden else { return }
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !isHidden, bounds.width > 0 else { return }
        Theme.divider.setFill()
        let line = NSRect(x: bounds.midX - 0.5, y: bounds.minY, width: 1, height: bounds.height)
        line.fill()
    }

    override func mouseDown(with event: NSEvent) {
        guard !isHidden else { return }
        guard let window else {
            emitDrag(event)
            return
        }
        // Modal tracking so window-background move cannot steal the gesture.
        window.disableCursorRects()
        NSCursor.resizeLeftRight.set()
        emitDrag(event)

        var tracking = true
        while tracking {
            guard let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) else {
                break
            }
            switch next.type {
            case .leftMouseDragged:
                emitDrag(next)
            case .leftMouseUp:
                emitDrag(next)
                onDragEnded?()
                tracking = false
            default:
                break
            }
        }
        window.enableCursorRects()
        window.invalidateCursorRects(for: self)
    }

    private func emitDrag(_ event: NSEvent) {
        guard let root = superview else { return }
        let point = root.convert(event.locationInWindow, from: nil)
        onDrag?(point)
    }
}
