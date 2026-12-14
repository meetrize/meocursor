import AppKit

/// Lightweight floating session list for toolbar project chips.
/// Reuses one panel; data comes from the already-scanned feed (no disk I/O on hover).
final class ToolbarSessionHoverPanel {
    static let shared = ToolbarSessionHoverPanel()
    static let maxSessions = 5

    private var panel: NSPanel?
    private var stack: NSStackView?
    private var titleLabel: NSTextField?
    private weak var anchorView: NSView?
    private var showWorkItem: DispatchWorkItem?
    private var hideWorkItem: DispatchWorkItem?

    private init() {}

    /// Schedule show after a short delay so quick mouse travel / clicks stay snappy.
    func scheduleShow(sessions: [TranscriptSession], projectLabel: String, relativeTo view: NSView) {
        hideWorkItem?.cancel()
        hideWorkItem = nil
        showWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self, weak view] in
            guard let self, let view, view.window != nil else { return }
            self.present(sessions: sessions, projectLabel: projectLabel, relativeTo: view)
        }
        showWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: item)
    }

    func scheduleHide(for view: NSView) {
        showWorkItem?.cancel()
        showWorkItem = nil
        guard anchorView === view || anchorView == nil else { return }
        hideWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.orderOut()
        }
        hideWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: item)
    }

    func hideImmediately() {
        showWorkItem?.cancel()
        hideWorkItem?.cancel()
        showWorkItem = nil
        hideWorkItem = nil
        orderOut()
    }

    private func orderOut() {
        anchorView = nil
        panel?.orderOut(nil)
    }

    private func present(sessions: [TranscriptSession], projectLabel: String, relativeTo view: NSView) {
        guard let window = view.window else { return }
        let tip = ensurePanel()
        anchorView = view

        titleLabel?.stringValue = sessions.isEmpty
            ? "\(projectLabel) · 暂无会话"
            : "\(projectLabel) · 最近会话"
        rebuildRows(sessions)

        tip.layoutIfNeeded()
        let fitting = tip.contentView?.fittingSize
            ?? NSSize(width: 280, height: 40)
        let size = NSSize(
            width: min(320, max(220, fitting.width + 4)),
            height: min(220, max(36, fitting.height + 4))
        )
        tip.setContentSize(size)

        let viewRect = view.convert(view.bounds, to: nil)
        let screenRect = window.convertToScreen(viewRect)
        var origin = NSPoint(
            x: screenRect.minX,
            y: screenRect.minY - size.height - 6
        )
        if let screen = window.screen ?? NSScreen.main {
            let visible = screen.visibleFrame
            origin.x = min(max(origin.x, visible.minX + 4), visible.maxX - size.width - 4)
            if origin.y < visible.minY + 4 {
                origin.y = screenRect.maxY + 6
            }
        }
        tip.setFrame(NSRect(origin: origin, size: size), display: true)
        tip.orderFront(nil)
    }

    private func rebuildRows(_ sessions: [TranscriptSession]) {
        guard let stack else { return }
        for view in stack.arrangedSubviews where view !== titleLabel {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        let rows = Array(sessions.prefix(Self.maxSessions))
        if rows.isEmpty {
            let empty = makeSecondaryLabel("悬停预览 · 点击芯片切换窗口")
            stack.addArrangedSubview(empty)
            return
        }
        for session in rows {
            stack.addArrangedSubview(makeRow(session))
        }
    }

    private func makeRow(_ session: TranscriptSession) -> NSView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        row.edgeInsets = NSEdgeInsets(top: 2, left: 0, bottom: 2, right: 0)

        let mark = BusyStatusView(frame: NSRect(x: 0, y: 0, width: 12, height: 12))
        let errored = session.endedWithError && session.turnStatus == .ended
        if errored {
            mark.apply(activity: .alert(message: session.endedError ?? "对话异常结束"))
        } else {
            mark.setActive(session.turnStatus == .streaming, color: Theme.turnColor(session.turnStatus))
        }
        mark.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            mark.widthAnchor.constraint(equalToConstant: 12),
            mark.heightAnchor.constraint(equalToConstant: 12),
        ])

        let time = makeSecondaryLabel(RelativeTime.clock(session.modifiedAt))
        time.setContentHuggingPriority(.required, for: .horizontal)

        let prompt: String
        if errored, let err = session.endedError, !err.isEmpty {
            prompt = "异常：" + TranscriptPreviewReader.abbreviate(err, limit: 36)
        } else if session.lastPrompt.isEmpty {
            prompt = session.turnStatus.shortLabel
        } else {
            prompt = TranscriptPreviewReader.abbreviate(session.lastPrompt, limit: 42)
        }
        let body = makePrimaryLabel(prompt)
        if errored { body.textColor = Theme.alert }
        body.lineBreakMode = .byTruncatingTail
        body.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        row.addArrangedSubview(mark)
        row.addArrangedSubview(time)
        row.addArrangedSubview(body)
        row.toolTip = [
            errored ? "异常" : session.turnStatus.shortLabel,
            RelativeTime.format(session.modifiedAt),
            errored ? session.endedError : (session.lastPrompt.isEmpty ? nil : session.lastPrompt),
        ].compactMap { $0 }.joined(separator: "\n")
        return row
    }

    private func makePrimaryLabel(_ text: String) -> NSTextField {
        let f = NSTextField(labelWithString: text)
        f.font = Theme.bodyFont(size: 11)
        f.textColor = Theme.primaryText
        f.maximumNumberOfLines = 1
        return f
    }

    private func makeSecondaryLabel(_ text: String) -> NSTextField {
        let f = NSTextField(labelWithString: text)
        f.font = Theme.monoFont(size: 10)
        f.textColor = Theme.secondaryText
        f.maximumNumberOfLines = 1
        return f
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let tip = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 280, height: 80),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        tip.isOpaque = false
        tip.backgroundColor = .clear
        tip.hasShadow = true
        tip.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 3)
        tip.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        tip.hidesOnDeactivate = true
        tip.isReleasedWhenClosed = false
        tip.ignoresMouseEvents = true
        tip.animationBehavior = .utilityWindow

        let chrome = NSView(frame: .zero)
        chrome.wantsLayer = true
        chrome.layer?.backgroundColor = Theme.panel.cgColor
        chrome.layer?.cornerRadius = 8
        chrome.layer?.borderWidth = 1
        chrome.layer?.borderColor = Theme.divider.cgColor
        if #available(macOS 10.15, *) {
            chrome.layer?.cornerCurve = .continuous
        }
        tip.contentView = chrome

        let title = NSTextField(labelWithString: "")
        title.font = Theme.monoFont(size: 10)
        title.textColor = Theme.secondaryText
        titleLabel = title

        let col = NSStackView()
        col.orientation = .vertical
        col.alignment = .leading
        col.spacing = 4
        col.edgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
        col.translatesAutoresizingMaskIntoConstraints = false
        col.addArrangedSubview(title)
        chrome.addSubview(col)
        NSLayoutConstraint.activate([
            col.leadingAnchor.constraint(equalTo: chrome.leadingAnchor),
            col.trailingAnchor.constraint(equalTo: chrome.trailingAnchor),
            col.topAnchor.constraint(equalTo: chrome.topAnchor),
            col.bottomAnchor.constraint(equalTo: chrome.bottomAnchor),
            col.widthAnchor.constraint(greaterThanOrEqualToConstant: 220),
            col.widthAnchor.constraint(lessThanOrEqualToConstant: 320),
        ])
        stack = col
        panel = tip
        return tip
    }
}
