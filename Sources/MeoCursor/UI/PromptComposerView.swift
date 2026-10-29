import AppKit

/// Bottom composer under the activity feed — sends prompts into the selected Cursor project.
final class PromptComposerView: NSView, NSTextViewDelegate {
    var onSubmit: ((String) -> Void)?

    private let topLine = HairlineView()
    private let targetLabel = NSTextField(labelWithString: "")
    private let hintLabel = NSTextField(labelWithString: "Return 发送 · Shift+Return 换行")
    private let sendButton = NSButton(title: "发送", target: nil, action: nil)
    private let scroll = NSScrollView()
    private let textView = NSTextView()
    private var targetProjectID: String?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Theme.panel.cgColor

        addSubview(topLine)

        targetLabel.font = Theme.monoFont(size: 11)
        targetLabel.textColor = Theme.secondaryText
        targetLabel.lineBreakMode = .byTruncatingTail
        addSubview(targetLabel)

        hintLabel.font = Theme.monoFont(size: 10)
        hintLabel.textColor = Theme.secondaryText
        hintLabel.alignment = .right
        addSubview(hintLabel)

        textView.delegate = self
        textView.font = Theme.bodyFont(size: 13)
        textView.textColor = Theme.primaryText
        textView.backgroundColor = Theme.background
        textView.insertionPointColor = Theme.primaryText
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.textContainerInset = NSSize(width: 6, height: 6)
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)

        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = true
        scroll.backgroundColor = Theme.background
        scroll.documentView = textView
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = 6
        scroll.layer?.borderWidth = 1
        scroll.layer?.borderColor = Theme.divider.cgColor
        addSubview(scroll)

        sendButton.bezelStyle = .rounded
        sendButton.controlSize = .small
        sendButton.font = Theme.monoFont(size: 11)
        sendButton.target = self
        sendButton.action = #selector(sendTapped)
        sendButton.keyEquivalent = "\r"
        sendButton.keyEquivalentModifierMask = [.command]
        addSubview(sendButton)

        updateTarget(nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { false }

    override func layout() {
        super.layout()
        topLine.frame = NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1)
        let inset: CGFloat = 12
        targetLabel.frame = NSRect(x: inset, y: bounds.height - 22, width: max(0, bounds.width - 200), height: 16)
        hintLabel.frame = NSRect(x: bounds.width - 180, y: bounds.height - 22, width: 168, height: 16)

        sendButton.sizeToFit()
        let btnW = max(56, sendButton.frame.width + 8)
        let btnH: CGFloat = 24
        sendButton.frame = NSRect(
            x: bounds.width - inset - btnW,
            y: 10,
            width: btnW,
            height: btnH
        )

        let textBottom: CGFloat = 10
        let textTop = bounds.height - 28
        scroll.frame = NSRect(
            x: inset,
            y: textBottom,
            width: max(0, bounds.width - inset * 2 - btnW - 8),
            height: max(0, textTop - textBottom)
        )
        textView.minSize = NSSize(width: 0, height: scroll.contentSize.height)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        if let container = textView.textContainer {
            container.size = NSSize(width: scroll.contentSize.width, height: CGFloat.greatestFiniteMagnitude)
        }
    }

    func updateTarget(_ projectID: String?) {
        targetProjectID = projectID
        if let projectID, !projectID.isEmpty {
            targetLabel.stringValue = "发送到：\(projectID)"
            targetLabel.textColor = Theme.primaryText
            sendButton.isEnabled = true
            textView.isEditable = true
        } else {
            targetLabel.stringValue = "先在左侧点选一个项目，再输入提示词"
            targetLabel.textColor = Theme.secondaryText
            sendButton.isEnabled = false
            textView.isEditable = true
        }
    }

    func clearText() {
        textView.string = ""
    }

    // MARK: - Actions

    @objc private func sendTapped() {
        submitIfPossible()
    }

    private func submitIfPossible() {
        let text = textView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard targetProjectID != nil else { return }
        onSubmit?(text)
        clearText()
    }

    // Return = send, Shift+Return = newline
    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            let shift = NSApp.currentEvent?.modifierFlags.contains(.shift) == true
            if shift {
                textView.insertNewlineIgnoringFieldEditor(nil)
                return true
            }
            submitIfPossible()
            return true
        }
        return false
    }
}
