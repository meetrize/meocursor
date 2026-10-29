import AppKit

final class PortalRootView: NSView {
    let header = HeaderKPIView()
    let projects = ProjectWallView()
    let activity = ActivityFeedView()
    let footer = FooterStatusView()

    private let divider = SplitDividerView()
    private var projectsWidthConstraint: NSLayoutConstraint!
    private var isDraggingSplit = false

    private static let minProjectsWidth: CGFloat = 260
    private static let minActivityWidth: CGFloat = 320
    private static let dividerHitWidth: CGFloat = 8

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Theme.background.cgColor

        for view in [header, projects, activity, footer, divider] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }

        projectsWidthConstraint = projects.widthAnchor.constraint(equalToConstant: 420)

        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: trailingAnchor),
            header.topAnchor.constraint(equalTo: topAnchor),
            header.heightAnchor.constraint(equalToConstant: HeaderKPIView.preferredHeight),

            footer.leadingAnchor.constraint(equalTo: leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: bottomAnchor),
            footer.heightAnchor.constraint(equalToConstant: 30),

            projects.leadingAnchor.constraint(equalTo: leadingAnchor),
            projects.topAnchor.constraint(equalTo: header.bottomAnchor),
            projects.bottomAnchor.constraint(equalTo: footer.topAnchor),
            projectsWidthConstraint,

            divider.leadingAnchor.constraint(equalTo: projects.trailingAnchor),
            divider.topAnchor.constraint(equalTo: header.bottomAnchor),
            divider.bottomAnchor.constraint(equalTo: footer.topAnchor),
            divider.widthAnchor.constraint(equalToConstant: Self.dividerHitWidth),

            activity.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            activity.trailingAnchor.constraint(equalTo: trailingAnchor),
            activity.topAnchor.constraint(equalTo: header.bottomAnchor),
            activity.bottomAnchor.constraint(equalTo: footer.topAnchor),
        ])

        divider.onDrag = { [weak self] locationInRoot in
            self?.handleSplitDrag(locationInRoot.x)
        }
        divider.onDragEnded = { [weak self] in
            self?.isDraggingSplit = false
            self?.persistSplitRatio()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        guard !isDraggingSplit, bounds.width > 0 else { return }
        applyRatio(Preferences.projectsColumnRatio)
    }

    func apply(_ snapshot: PortalSnapshot) {
        header.apply(snapshot)
        projects.apply(snapshot)
        activity.apply(snapshot)
        footer.apply(snapshot)
    }

    // MARK: - Split

    private func handleSplitDrag(_ x: CGFloat) {
        isDraggingSplit = true
        let maxProjects = max(Self.minProjectsWidth, bounds.width - Self.minActivityWidth - Self.dividerHitWidth)
        let width = min(max(x, Self.minProjectsWidth), maxProjects)
        projectsWidthConstraint.constant = width
        needsLayout = true
        layoutSubtreeIfNeeded()
        window?.invalidateCursorRects(for: divider)
    }

    private func persistSplitRatio() {
        guard bounds.width > 0 else { return }
        let ratio = projectsWidthConstraint.constant / bounds.width
        Preferences.projectsColumnRatio = min(max(ratio, 0.2), 0.8)
    }

    private func applyRatio(_ ratio: CGFloat) {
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
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override func draw(_ dirtyRect: NSRect) {
        Theme.divider.setFill()
        let line = NSRect(x: bounds.midX - 0.5, y: bounds.minY, width: 1, height: bounds.height)
        line.fill()
    }

    override func mouseDown(with event: NSEvent) {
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
