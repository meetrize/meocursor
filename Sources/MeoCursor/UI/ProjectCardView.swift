import AppKit

final class ProjectCardView: NSView {
    var onClick: (() -> Void)?

    private let nameLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private let metaLabel = NSTextField(labelWithString: "")
    private let dot = PulseDotView()
    private var projectID: String = ""
    private var selected = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Theme.panel.cgColor
        layer?.cornerRadius = 6
        layer?.borderWidth = 1
        layer?.borderColor = Theme.divider.cgColor

        nameLabel.font = Theme.titleFont(size: 16)
        nameLabel.textColor = Theme.primaryText
        statusLabel.font = Theme.monoFont(size: 12)
        metaLabel.font = Theme.monoFont(size: 11)
        metaLabel.textColor = Theme.secondaryText

        let top = NSStackView(views: [nameLabel, NSView(), dot, statusLabel])
        top.orientation = .horizontal
        top.alignment = .centerY
        top.spacing = 8

        let stack = NSStackView(views: [top, metaLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            dot.widthAnchor.constraint(equalToConstant: 10),
            dot.heightAnchor.constraint(equalToConstant: 10),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 72),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func apply(_ project: CursorProject, selected: Bool) {
        projectID = project.id
        self.selected = selected
        nameLabel.stringValue = project.label
        toolTip = "点击切换到 Cursor 窗口「\(project.label)」"
        statusLabel.stringValue = project.activity.shortLabel
        statusLabel.textColor = Theme.activityColor(project.activity)

        let last: String
        if let at = project.lastActivityAt {
            last = RelativeTime.format(at)
        } else {
            last = "无"
        }
        metaLabel.stringValue = "会话 \(project.sessionCount)  ·  最近 \(last)"

        let busy = project.activity.isBusy
        dot.setActive(busy, color: Theme.activityColor(project.activity))
        if !busy {
            dot.layer?.backgroundColor = Theme.activityColor(project.activity).cgColor
            dot.layer?.opacity = 1
        }

        layer?.borderColor = selected ? Theme.busy.withAlphaComponent(0.7).cgColor : Theme.divider.cgColor
        layer?.borderWidth = selected ? 1.5 : 1
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}

enum RelativeTime {
    static func format(_ date: Date, now: Date = Date()) -> String {
        let s = now.timeIntervalSince(date)
        if s < 1 { return "刚刚" }
        if s < 60 { return String(format: "%.0f 秒前", s) }
        if s < 3600 { return String(format: "%.0f 分钟前", s / 60) }
        if s < 86_400 { return String(format: "%.0f 小时前", s / 3600) }
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日"
        return f.string(from: date)
    }

    static func clock(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f.string(from: date)
    }
}
