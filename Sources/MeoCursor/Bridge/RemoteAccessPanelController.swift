import AppKit
import Darwin

/// Simple settings window for remote Bridge pairing / Relay URL.
final class RemoteAccessPanelController: NSWindowController {
    private weak var bridge: BridgeAgent?
    private let enableCheck = NSButton(checkboxWithTitle: "启用远程访问", target: nil, action: nil)
    private let sleepCheck = NSButton(checkboxWithTitle: "连接后防止 Mac 睡眠（caffeinate）", target: nil, action: nil)
    private let bodyCheck = NSButton(checkboxWithTitle: "同步会话提示词 / 回答摘要", target: nil, action: nil)
    private let fsCheck = NSButton(checkboxWithTitle: "允许手机浏览项目文件", target: nil, action: nil)
    private let gitStatusCheck = NSButton(checkboxWithTitle: "允许手机查看 Git 变更", target: nil, action: nil)
    private let gitCommitCheck = NSButton(checkboxWithTitle: "允许手机远程提交（默认关，有风险）", target: nil, action: nil)
    private let urlField = NSTextField(string: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private let codeLabel = NSTextField(labelWithString: "")
    private let hintLabel = NSTextField(wrappingLabelWithString: "")
    private let pairButton = NSButton(title: "生成配对码", target: nil, action: nil)
    private let saveButton = NSButton(title: "保存地址并重连", target: nil, action: nil)
    private var lastSavedURL: String = Preferences.relayBaseURL

    convenience init(bridge: BridgeAgent?) {
        let rect = NSRect(x: 0, y: 0, width: 480, height: 460)
        let window = NSWindow(
            contentRect: rect,
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "远程访问"
        window.isReleasedWhenClosed = false
        self.init(window: window)
        self.bridge = bridge
        buildUI()
        reloadFromPreferences()
        if let bridge {
            renderStatus(bridge.currentStatus)
        }
    }

    func attachBridge(_ bridge: BridgeAgent?) {
        self.bridge = bridge
        bridge?.onStatusChange = { [weak self] status in
            self?.renderStatus(status)
        }
        bridge?.onPairCode = { [weak self] code, ttl in
            self?.showPairCode(code, ttl: ttl)
        }
        if let bridge {
            renderStatus(bridge.currentStatus)
        }
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }
        content.wantsLayer = true
        content.layer?.backgroundColor = Theme.background.cgColor

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
        ])

        enableCheck.target = self
        enableCheck.action = #selector(toggleEnable)
        stack.addArrangedSubview(enableCheck)

        let urlCaption = NSTextField(labelWithString: "Relay 地址（公网或本机，须与手机一致）")
        urlCaption.font = Theme.monoFont(size: 11)
        urlCaption.textColor = Theme.secondaryText
        stack.addArrangedSubview(urlCaption)

        urlField.font = Theme.bodyFont(size: 13)
        urlField.placeholderString = "http://117.72.44.160:8787"
        stack.addArrangedSubview(urlField)
        urlField.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        sleepCheck.target = self
        sleepCheck.action = #selector(toggleSleep)
        stack.addArrangedSubview(sleepCheck)

        bodyCheck.target = self
        bodyCheck.action = #selector(toggleBody)
        stack.addArrangedSubview(bodyCheck)

        fsCheck.target = self
        fsCheck.action = #selector(toggleFS)
        stack.addArrangedSubview(fsCheck)

        gitStatusCheck.target = self
        gitStatusCheck.action = #selector(toggleGitStatus)
        stack.addArrangedSubview(gitStatusCheck)

        gitCommitCheck.target = self
        gitCommitCheck.action = #selector(toggleGitCommit)
        stack.addArrangedSubview(gitCommitCheck)

        statusLabel.font = Theme.monoFont(size: 12)
        statusLabel.textColor = Theme.secondaryText
        statusLabel.maximumNumberOfLines = 3
        stack.addArrangedSubview(statusLabel)

        codeLabel.font = Theme.monoFont(size: 13)
        codeLabel.textColor = Theme.primaryText
        codeLabel.maximumNumberOfLines = 5
        codeLabel.stringValue = "配对码：—（先点「生成配对码」，不要再点「保存并重连」）"
        stack.addArrangedSubview(codeLabel)

        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 8
        pairButton.target = self
        pairButton.action = #selector(pairTapped)
        saveButton.target = self
        saveButton.action = #selector(saveTapped)
        pairButton.bezelStyle = .rounded
        saveButton.bezelStyle = .rounded
        row.addArrangedSubview(pairButton)
        row.addArrangedSubview(saveButton)
        stack.addArrangedSubview(row)

        hintLabel.stringValue = """
        正确步骤：① Relay 填 http://117.72.44.160:8787 并勾选启用 → 等状态「在线」→ ②生成配对码 → ③手机填同一地址并输入配对码。
        「保存地址并重连」仅在改了上面 URL 时才需要点；生成配对码后不要再点它。
        """
        hintLabel.font = Theme.monoFont(size: 10)
        hintLabel.textColor = Theme.secondaryText
        hintLabel.maximumNumberOfLines = 6
        hintLabel.preferredMaxLayoutWidth = 440
        stack.addArrangedSubview(hintLabel)
    }

    private func reloadFromPreferences() {
        enableCheck.state = Preferences.remoteEnabled ? .on : .off
        sleepCheck.state = Preferences.remotePreventSleep ? .on : .off
        bodyCheck.state = Preferences.remoteSyncTranscriptBody ? .on : .off
        fsCheck.state = Preferences.remoteAllowFSBrowse ? .on : .off
        gitStatusCheck.state = Preferences.remoteAllowGitStatus ? .on : .off
        gitCommitCheck.state = Preferences.remoteAllowGitCommit ? .on : .off
        urlField.stringValue = Preferences.relayBaseURL
        lastSavedURL = Preferences.relayBaseURL
    }

    private func renderStatus(_ status: BridgeAgent.Status) {
        switch status {
        case .disabled:
            statusLabel.stringValue = "状态：已关闭"
        case .registering:
            statusLabel.stringValue = "状态：正在向 Relay 注册…"
        case .connecting:
            statusLabel.stringValue = "状态：连接中…"
        case .online:
            statusLabel.stringValue = "状态：● 在线（可生成配对码）"
        case .offline(let reason):
            statusLabel.stringValue = "状态：离线\(reason.map { " — \($0)" } ?? "")"
        }
    }

    private func showPairCode(_ code: String, ttl: Int) {
        codeLabel.stringValue = """
        配对码：\(code)（\(ttl) 秒内有效，已复制到剪贴板）
        手机 Relay：http://117.72.44.160:8787
        注意：每点一次「生成」会作废旧码；请用最新这一串
        """
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(code, forType: .string)
    }

    @objc private func toggleEnable() {
        Preferences.remoteEnabled = enableCheck.state == .on
        NotificationCenter.default.post(
            name: .meoRemotePrefsChanged,
            object: nil,
            userInfo: ["restart": false]
        )
    }

    @objc private func toggleSleep() {
        Preferences.remotePreventSleep = sleepCheck.state == .on
        bridge?.applySleepPreferenceChanged()
    }

    @objc private func toggleBody() {
        Preferences.remoteSyncTranscriptBody = bodyCheck.state == .on
    }

    @objc private func toggleFS() {
        Preferences.remoteAllowFSBrowse = fsCheck.state == .on
    }

    @objc private func toggleGitStatus() {
        Preferences.remoteAllowGitStatus = gitStatusCheck.state == .on
    }

    @objc private func toggleGitCommit() {
        Preferences.remoteAllowGitCommit = gitCommitCheck.state == .on
    }

    @objc private func saveTapped() {
        let newURL = urlField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !newURL.isEmpty else {
            statusLabel.stringValue = "状态：请先填写 Relay 地址"
            return
        }
        let urlChanged = newURL != lastSavedURL
        Preferences.relayBaseURL = newURL
        // Saving always means user wants a live connection.
        Preferences.remoteEnabled = true
        enableCheck.state = .on
        lastSavedURL = Preferences.relayBaseURL
        statusLabel.stringValue = urlChanged
            ? "状态：正在按新地址重连…"
            : "状态：正在重新连接…"
        codeLabel.stringValue = "配对码：—（连上后再点「生成配对码」）"
        // Always force restart so offline / stuck-connecting can recover.
        NotificationCenter.default.post(
            name: .meoRemotePrefsChanged,
            object: nil,
            userInfo: ["restart": true, "urlChanged": urlChanged]
        )
    }

    @objc private func pairTapped() {
        // Persist URL without forcing reconnect storm.
        Preferences.relayBaseURL = urlField.stringValue
        lastSavedURL = Preferences.relayBaseURL
        if !Preferences.remoteEnabled {
            Preferences.remoteEnabled = true
            enableCheck.state = .on
            NotificationCenter.default.post(
                name: .meoRemotePrefsChanged,
                object: nil,
                userInfo: ["restart": false]
            )
        }
        codeLabel.stringValue = "正在生成配对码…"
        // Prefer existing bridge; wait a bit only if just enabled.
        let delay: TimeInterval = (bridge == nil) ? 1.0 : 0.05
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            guard let bridge = self.bridge else {
                self.codeLabel.stringValue = "生成失败：Bridge 未启动，请确认已勾选「启用」且 Relay 在跑"
                return
            }
            bridge.refreshPairCode { result in
                switch result {
                case .success(let pair):
                    self.showPairCode(pair.0, ttl: pair.1)
                case .failure(let err):
                    self.codeLabel.stringValue = "生成失败：\(err.localizedDescription)\n请确认 Relay 已启动：cd meocursor_app/relay && npm start"
                }
            }
        }
    }

    private static func guessLANAddress() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let p = ptr {
            defer { ptr = p.pointee.ifa_next }
            let iface = p.pointee
            guard iface.ifa_addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: iface.ifa_name)
            guard name == "en0" || name == "en1" else { continue }
            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(
                iface.ifa_addr,
                socklen_t(iface.ifa_addr.pointee.sa_len),
                &hostname,
                socklen_t(hostname.count),
                nil,
                0,
                NI_NUMERICHOST
            )
            let ip = String(cString: hostname)
            if ip.hasPrefix("127.") { continue }
            address = ip
            if name == "en0" { break }
        }
        return address
    }
}

extension Notification.Name {
    static let meoRemotePrefsChanged = Notification.Name("meocursor.remotePrefsChanged")
    static let meoProjectNotesChanged = Notification.Name("meocursor.projectNotesChanged")
    static let meoHiddenHistoricalChanged = Notification.Name("meocursor.hiddenHistoricalChanged")
    static let meoHotkeyPrefsChanged = Notification.Name("meocursor.hotkeyPrefsChanged")
}
