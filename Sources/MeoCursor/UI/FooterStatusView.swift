import AppKit

final class FooterStatusView: NSView {
    private let statusLabel = NSTextField(labelWithString: "")
    private let sourceLabel = NSTextField(labelWithString: "数据源：进程环境变量 + 会话记录")
    private let scanLabel = NSTextField(labelWithString: "")
    private let errorLabel = NSTextField(labelWithString: "")
    private var chromeStack: NSStackView!
    private var isStrip = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Theme.background.cgColor
        setContentCompressionResistancePriority(.fittingSizeCompression, for: .horizontal)

        for label in [statusLabel, sourceLabel, scanLabel, errorLabel] {
            label.font = Theme.monoFont(size: 11)
            label.textColor = Theme.secondaryText
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.fittingSizeCompression, for: .horizontal)
            label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        }
        errorLabel.textColor = Theme.busy

        let hairline = HairlineView()
        hairline.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hairline)

        let stack = NSStackView(views: [statusLabel, sourceLabel, NSView(), errorLabel, scanLabel])
        stack.orientation = .horizontal
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.setContentCompressionResistancePriority(.fittingSizeCompression, for: .horizontal)
        chromeStack = stack
        addSubview(stack)

        NSLayoutConstraint.activate([
            hairline.leadingAnchor.constraint(equalTo: leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: trailingAnchor),
            hairline.topAnchor.constraint(equalTo: topAnchor),
            hairline.heightAnchor.constraint(equalToConstant: 1),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let strip = bounds.width < 200
        if strip != isStrip {
            isStrip = strip
            // Collapse footer chrome in strip mode so long status strings cannot block resize.
            chromeStack.isHidden = strip
        }
    }

    func apply(_ snapshot: PortalSnapshot) {
        switch snapshot.presence {
        case .notRunning:
            statusLabel.stringValue = "Cursor 未运行"
        case .runningNoWorkspace:
            statusLabel.stringValue = "Cursor 运行中 · 无工作区"
        case .running(let n):
            statusLabel.stringValue = "Cursor 运行中 · \(n) 个项目"
        }
        scanLabel.stringValue = "上次扫描 \(RelativeTime.clock(snapshot.lastScanAt))"
        if let err = snapshot.errorMessage, !err.isEmpty {
            errorLabel.stringValue = err
            errorLabel.isHidden = false
        } else {
            errorLabel.stringValue = ""
            errorLabel.isHidden = true
        }
    }

    /// Transient hint while a manual refresh is in flight (overwritten by next `apply`).
    func setScanningHint(_ text: String) {
        scanLabel.stringValue = text
    }
}
