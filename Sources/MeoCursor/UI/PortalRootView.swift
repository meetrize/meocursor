import AppKit

final class PortalRootView: NSView {
    let header = HeaderKPIView()
    let projects = ProjectWallView()
    let activity = ActivityFeedView()
    let footer = FooterStatusView()
    private let divider = HairlineView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Theme.background.cgColor

        for view in [header, projects, activity, footer, divider] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }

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
            projects.widthAnchor.constraint(equalTo: widthAnchor, multiplier: Preferences.projectsColumnRatio),

            divider.leadingAnchor.constraint(equalTo: projects.trailingAnchor),
            divider.topAnchor.constraint(equalTo: header.bottomAnchor),
            divider.bottomAnchor.constraint(equalTo: footer.topAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),

            activity.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            activity.trailingAnchor.constraint(equalTo: trailingAnchor),
            activity.topAnchor.constraint(equalTo: header.bottomAnchor),
            activity.bottomAnchor.constraint(equalTo: footer.topAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func apply(_ snapshot: PortalSnapshot) {
        header.apply(snapshot)
        projects.apply(snapshot)
        activity.apply(snapshot)
        footer.apply(snapshot)
    }
}
