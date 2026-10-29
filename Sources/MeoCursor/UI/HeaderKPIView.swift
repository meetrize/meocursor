import AppKit
import QuartzCore

final class HeaderKPIView: NSView {
    private let brandLabel = NSTextField(labelWithString: "MeoCursor")
    private let liveDot = PulseDotView()
    private let liveLabel = NSTextField(labelWithString: "LIVE")
    private let refreshLabel = NSTextField(labelWithString: "")
    private let projectsValue = NSTextField(labelWithString: "0")
    private let projectsCaption = NSTextField(labelWithString: "项目")
    private let busyValue = NSTextField(labelWithString: "0")
    private let busyCaption = NSTextField(labelWithString: "忙碌")
    private let sessionsValue = NSTextField(labelWithString: "0")
    private let sessionsCaption = NSTextField(labelWithString: "会话")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Theme.background.cgColor

        brandLabel.font = Theme.titleFont(size: 22)
        brandLabel.textColor = Theme.primaryText
        liveLabel.font = Theme.monoFont(size: 12)
        liveLabel.textColor = Theme.secondaryText
        refreshLabel.font = Theme.monoFont(size: 12)
        refreshLabel.textColor = Theme.secondaryText

        for (value, caption) in [
            (projectsValue, projectsCaption),
            (busyValue, busyCaption),
            (sessionsValue, sessionsCaption),
        ] {
            value.font = Theme.kpiFont(size: 28)
            value.textColor = Theme.primaryText
            value.alignment = .right
            caption.font = Theme.monoFont(size: 11)
            caption.textColor = Theme.secondaryText
            caption.alignment = .right
        }

        let stack = NSStackView(views: [
            brandLabel,
            spacer(width: 20),
            liveDot,
            liveLabel,
            refreshLabel,
            NSView(), // flexible
            metricStack(projectsValue, projectsCaption),
            spacer(width: 28),
            metricStack(busyValue, busyCaption),
            spacer(width: 28),
            metricStack(sessionsValue, sessionsCaption),
        ])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        let hairline = HairlineView()
        hairline.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hairline)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            liveDot.widthAnchor.constraint(equalToConstant: 10),
            liveDot.heightAnchor.constraint(equalToConstant: 10),
            hairline.leadingAnchor.constraint(equalTo: leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: trailingAnchor),
            hairline.bottomAnchor.constraint(equalTo: bottomAnchor),
            hairline.heightAnchor.constraint(equalToConstant: 1),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func apply(_ snapshot: PortalSnapshot) {
        let live = snapshot.kpi.liveOK && snapshot.presence != .notRunning
        liveDot.setActive(live, color: live ? Theme.liveGreen : Theme.liveRed)
        liveLabel.stringValue = live ? "LIVE" : "OFF"
        liveLabel.textColor = live ? Theme.liveGreen : Theme.liveRed
        refreshLabel.stringValue = String(format: "刷新 %.1fs", snapshot.kpi.refreshInterval)
        projectsValue.stringValue = "\(snapshot.kpi.projectCount)"
        busyValue.stringValue = "\(snapshot.kpi.busyCount)"
        busyValue.textColor = snapshot.kpi.busyCount > 0 ? Theme.busy : Theme.primaryText
        sessionsValue.stringValue = "\(snapshot.kpi.sessionCount)"
    }

    private func metricStack(_ value: NSTextField, _ caption: NSTextField) -> NSStackView {
        let s = NSStackView(views: [value, caption])
        s.orientation = .vertical
        s.alignment = .trailing
        s.spacing = 0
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
        layer?.cornerRadius = 5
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
