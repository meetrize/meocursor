import AppKit
import Carbon.HIToolbox

/// App settings window. Currently hosts global hotkey preferences.
final class SettingsPanelController: NSWindowController {
    private let hotkeyButton = NSButton(title: "", target: nil, action: nil)
    private let resetButton = NSButton(title: "恢复默认", target: nil, action: nil)
    private let hintLabel = NSTextField(wrappingLabelWithString: "")
    private var isRecording = false
    private var localMonitor: Any?

    convenience init() {
        let rect = NSRect(x: 0, y: 0, width: 440, height: 180)
        let window = NSWindow(
            contentRect: rect,
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "设置"
        window.isReleasedWhenClosed = false
        self.init(window: window)
        buildUI()
        reloadHotkeyDisplay()
    }

    deinit {
        stopRecording()
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }
        content.wantsLayer = true
        content.layer?.backgroundColor = Theme.background.cgColor

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
        ])

        let title = NSTextField(labelWithString: "快捷键")
        title.font = Theme.titleFont(size: 13)
        title.textColor = Theme.primaryText
        stack.addArrangedSubview(title)

        let caption = NSTextField(labelWithString: "显示 / 隐藏窗口")
        caption.font = Theme.monoFont(size: 11)
        caption.textColor = Theme.secondaryText
        stack.addArrangedSubview(caption)

        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 8
        row.alignment = .centerY

        hotkeyButton.bezelStyle = .rounded
        hotkeyButton.font = Theme.monoFont(size: 13)
        hotkeyButton.target = self
        hotkeyButton.action = #selector(hotkeyButtonClicked)
        hotkeyButton.toolTip = "点击后按下新的快捷键；Esc 取消"
        hotkeyButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
        row.addArrangedSubview(hotkeyButton)

        resetButton.bezelStyle = .rounded
        resetButton.font = Theme.monoFont(size: 12)
        resetButton.target = self
        resetButton.action = #selector(resetClicked)
        row.addArrangedSubview(resetButton)

        stack.addArrangedSubview(row)

        hintLabel.stringValue = "全局生效：隐藏→显示置前；可见但在后方→置前；已在最前→隐藏。默认 ⌘⌥1。需包含 ⌘ / ⌥ / ⌃ 之一。"
        hintLabel.font = Theme.monoFont(size: 10)
        hintLabel.textColor = Theme.secondaryText
        hintLabel.preferredMaxLayoutWidth = 400
        hintLabel.maximumNumberOfLines = 3
        stack.addArrangedSubview(hintLabel)
    }

    private func reloadHotkeyDisplay() {
        let chord = Preferences.toggleWindowHotkey
        if isRecording {
            hotkeyButton.title = "按下新快捷键…"
        } else {
            hotkeyButton.title = chord.displayString
        }
    }

    @objc private func hotkeyButtonClicked() {
        if isRecording {
            stopRecording()
            reloadHotkeyDisplay()
            return
        }
        startRecording()
    }

    @objc private func resetClicked() {
        stopRecording()
        Preferences.toggleWindowHotkey = .defaultToggleWindow
        reloadHotkeyDisplay()
    }

    private func startRecording() {
        stopRecording()
        isRecording = true
        reloadHotkeyDisplay()
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == UInt16(kVK_Escape) {
                self.stopRecording()
                self.reloadHotkeyDisplay()
                return nil
            }
            guard let chord = KeyChord.from(event: event) else { return nil }
            Preferences.toggleWindowHotkey = chord
            self.stopRecording()
            self.reloadHotkeyDisplay()
            return nil
        }
    }

    private func stopRecording() {
        isRecording = false
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
    }
}
