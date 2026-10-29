import AppKit

/// Bottom composer under the activity feed — sends prompts into the selected Cursor project.
final class PromptComposerView: NSView, NSTextViewDelegate {
    var onSubmit: ((String) -> Void)?

    private let topLine = HairlineView()
    private let targetLabel = NSTextField(labelWithString: "")
    private let hintLabel = NSTextField(labelWithString: "Return 发送 · Shift+Return 换行 · ⌘C/X/V 编辑")
    private let sendButton = NSButton(title: "发送", target: nil, action: nil)
    private let scroll = NSScrollView()
    private let textView = ComposerTextView()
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
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.usesFindBar = true
        textView.textContainerInset = NSSize(width: 6, height: 6)
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.onSubmitRequest = { [weak self] in
            self?.submitIfPossible()
        }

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
        // Prefer ⌘↩ via text view; avoid claiming bare Return on the button.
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
        targetLabel.frame = NSRect(x: inset, y: bounds.height - 22, width: max(0, bounds.width - 260), height: 16)
        hintLabel.frame = NSRect(x: bounds.width - 280, y: bounds.height - 22, width: 268, height: 16)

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
        textView.undoManager?.removeAllActions(withTarget: textView.textStorage as Any)
    }

    /// Replace composer text (e.g. from evolution suggestion). Does not submit.
    func setText(_ text: String) {
        if let storage = textView.textStorage {
            storage.beginEditing()
            storage.setAttributedString(NSAttributedString(
                string: text,
                attributes: [
                    .font: Theme.bodyFont(size: 13),
                    .foregroundColor: Theme.primaryText,
                ]
            ))
            storage.endEditing()
        } else {
            textView.string = text
        }
        textView.scrollToBeginningOfDocument(nil)
        window?.makeFirstResponder(textView)
        needsLayout = true
    }

    /// Fill text and submit if non-empty and a target project is selected.
    func fillAndSubmit(_ text: String) {
        setText(text)
        // Defer submit one turn so the text view has committed the string.
        DispatchQueue.main.async { [weak self] in
            self?.submitIfPossible()
        }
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

    // Return = send, Shift+Return = newline; let ⌘C / ⌘X / ⌘V / ⌘Z fall through.
    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            let flags = NSApp.currentEvent?.modifierFlags ?? []
            if flags.contains(.shift) {
                textView.insertNewlineIgnoringFieldEditor(nil)
                return true
            }
            if flags.contains(.command) {
                // ⌘Return also sends (menu/button may also fire).
                submitIfPossible()
                return true
            }
            submitIfPossible()
            return true
        }
        return false
    }
}

/// NSTextView that forwards standard edit key equivalents through the responder chain / menu.
private final class ComposerTextView: NSTextView {
    var onSubmitRequest: (() -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // Ensure ⌘C / ⌘X / ⌘V / ⌘A / ⌘Z reach Edit menu / text system even if
        // other controls registered overlapping equivalents.
        if event.type == .keyDown, event.modifierFlags.contains(.command) {
            let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
            switch chars {
            case "c", "x", "v", "a", "z":
                if NSApp.mainMenu?.performKeyEquivalent(with: event) == true {
                    return true
                }
            case "\r", "\n":
                // ⌘Return → send
                if event.modifierFlags.contains(.command) {
                    onSubmitRequest?()
                    return true
                }
            default:
                break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}
