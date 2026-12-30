import AppKit

// MARK: - Clickable cell base

/// Project wall cells: capture all hits (labels/spacers don't steal clicks) and never
/// start a window drag via `isMovableByWindowBackground`.
class ProjectClickableView: NSView {
    var onClick: (() -> Void)?
    var onContinue: (() -> Void)?
    var onClose: (() -> Void)?
    var onGenerateCommit: (() -> Void)?
    var onCommitOnly: (() -> Void)?
    var onCommitPush: (() -> Void)?
    /// Generate → commit → push (sequential).
    var onGenerateCommitPushAll: (() -> Void)?
    /// Open quick prompt composer for this project (text → Cursor chat).
    var onComposePrompt: (() -> Void)?
    /// Show AI chat history for this project.
    var onShowChatHistory: (() -> Void)?
    /// Latest git summary for the SCM group’s first segment (commit history).
    var displayedGit: ProjectGitSummary?

    override var mouseDownCanMoveWindow: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0.01, frame.contains(point) else { return nil }
        // Prefer NSControl subviews (e.g. 「继续」/关闭) so the cell click does not swallow them.
        let local = convert(point, from: superview)
        if let control = deepHitControl(in: self, localInSelf: local) {
            return control
        }
        return self
    }

    override func mouseDown(with event: NSEvent) { onClick?() }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    @objc func continueTapped() {
        onContinue?()
    }

    @objc func closeTapped() {
        onClose?()
    }

    @objc func generateCommitTapped() {
        onGenerateCommit?()
    }

    @objc func commitOnlyTapped() {
        onCommitOnly?()
    }

    @objc func commitPushTapped() {
        onCommitPush?()
    }

    @objc func generateCommitPushAllTapped() {
        onGenerateCommitPushAll?()
    }

    @objc func composePromptTapped() {
        onComposePrompt?()
    }

    /// Chat group: 对话图标 | 历史.
    @objc func chatSplitClicked(_ sender: NSSegmentedControl) {
        switch sender.selectedSegment {
        case 0:
            onComposePrompt?()
        case 1:
            onShowChatHistory?()
        default:
            break
        }
    }

    /// SCM group: Git 图标 | 一键git | ▾.
    @objc func scmSplitClicked(_ sender: NSSegmentedControl) {
        switch sender.selectedSegment {
        case 0:
            guard let git = displayedGit else { return }
            GitHistoryPopover.show(from: sender, summary: git)
        case 1:
            onGenerateCommitPushAll?()
        case 2:
            showSCMMoreMenu(from: sender)
        default:
            break
        }
    }

    func showSCMMoreMenu(from control: NSView) {
        let menu = NSMenu()
        let items: [(String, Selector)] = [
            ("继续", #selector(continueTapped)),
            ("生成", #selector(generateCommitTapped)),
            ("提交", #selector(commitOnlyTapped)),
            ("推送", #selector(commitPushTapped)),
        ]
        for (title, action) in items {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
            if title == "继续" {
                menu.addItem(.separator())
            }
        }
        // Anchor under the chevron (right edge).
        let point = NSPoint(x: max(0, control.bounds.width - 8), y: 0)
        menu.popUp(positioning: nil, at: point, in: control)
    }

    /// 对话图标 | 历史图标 — compose + project chat history.
    static func makeChatSplitControl() -> NSSegmentedControl {
        let control = NSSegmentedControl(
            labels: ["", ""],
            trackingMode: .momentary,
            target: nil,
            action: nil
        )
        control.segmentStyle = .rounded
        control.controlSize = .small
        control.font = Theme.monoFont(size: 11)
        control.setToolTip("向该项目发送提示词（回车或点发送）", forSegment: 0)
        control.setToolTip("本项目 AI 对话历史", forSegment: 1)
        control.setWidth(26, forSegment: 0)
        control.setWidth(26, forSegment: 1)
        if #available(macOS 11.0, *) {
            let compose = NSImage(
                systemSymbolName: "bubble.left",
                accessibilityDescription: "对话"
            )
            let history = NSImage(
                systemSymbolName: "clock.arrow.circlepath",
                accessibilityDescription: "对话历史"
            )
            let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
            control.setImage(compose?.withSymbolConfiguration(config), forSegment: 0)
            control.setImage(history?.withSymbolConfiguration(config), forSegment: 1)
            control.setLabel("", forSegment: 0)
            control.setLabel("", forSegment: 1)
        } else {
            control.setLabel("对话", forSegment: 0)
            control.setLabel("历史", forSegment: 1)
        }
        control.setContentHuggingPriority(.required, for: .horizontal)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)
        return control
    }

    /// Git 图标 | 一键git | ▾ — history / pipeline / more menu.
    static func makeSCMSplitControl() -> NSSegmentedControl {
        let control = NSSegmentedControl(
            labels: ["", "一键git", ""],
            trackingMode: .momentary,
            target: nil,
            action: nil
        )
        control.segmentStyle = .rounded
        control.controlSize = .small
        control.font = Theme.monoFont(size: 11)
        control.setToolTip("点击查看提交历史", forSegment: 0)
        control.setToolTip(
            "串行：生成 → 等待填入 → 提交 → 推送（上一步完成才做下一步）",
            forSegment: 1
        )
        control.setToolTip("更多：继续 / 生成 / 提交 / 推送", forSegment: 2)
        control.setWidth(24, forSegment: 0)
        control.setWidth(56, forSegment: 1)
        control.setWidth(20, forSegment: 2)
        if #available(macOS 11.0, *) {
            let gitBase = NSImage(
                systemSymbolName: "arrow.triangle.branch",
                accessibilityDescription: "Git"
            )
            let gitConfig = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
            control.setImage(gitBase?.withSymbolConfiguration(gitConfig), forSegment: 0)
            control.setLabel("", forSegment: 0)

            let chevron = NSImage(
                systemSymbolName: "chevron.down",
                accessibilityDescription: "更多"
            )
            let chevronConfig = NSImage.SymbolConfiguration(pointSize: 8, weight: .bold)
            control.setImage(chevron?.withSymbolConfiguration(chevronConfig), forSegment: 2)
            control.setLabel("", forSegment: 2)
        } else {
            control.setLabel("G", forSegment: 0)
            control.setLabel("▾", forSegment: 2)
        }
        control.setContentHuggingPriority(.required, for: .horizontal)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)
        return control
    }

    /// Tint SCM group’s Git segment icon from status (clean / dirty / conflict).
    static func applySCMGitAppearance(_ control: NSSegmentedControl, git: ProjectGitSummary?) {
        let color: NSColor
        let tip: String
        if let git {
            color = gitBadgeStatusColor(git)
            let status: String
            if git.hasConflict {
                status = "冲突"
            } else if git.dirty {
                status = "有变更"
            } else {
                status = "干净"
            }
            let branch = git.branch.isEmpty ? "HEAD" : git.branch
            tip = "\(branch) · \(status)\n点击查看提交历史"
            control.setEnabled(true, forSegment: 0)
        } else {
            color = Theme.secondaryText
            tip = "未检测到 Git 仓库"
            control.setEnabled(false, forSegment: 0)
        }
        control.setToolTip(tip, forSegment: 0)
        if #available(macOS 11.0, *) {
            let base = NSImage(
                systemSymbolName: "arrow.triangle.branch",
                accessibilityDescription: "Git"
            )
            let config = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
            control.setImage(base?.withSymbolConfiguration(config), forSegment: 0)
        }
    }

    /// Icon-only close control shared by list / card / icon cells.
    /// Use a larger `pointSize` (e.g. 18) when the button spans two content rows.
    static func makeCloseIconButton(pointSize: CGFloat = 14) -> NSButton {
        let btn = NSButton(frame: .zero)
        btn.bezelStyle = .inline
        btn.isBordered = false
        btn.imagePosition = .imageOnly
        btn.toolTip = "关闭该项目的 Cursor 窗口"
        btn.focusRingType = .none
        btn.setContentHuggingPriority(.required, for: .horizontal)
        btn.setContentCompressionResistancePriority(.required, for: .horizontal)
        if #available(macOS 11.0, *) {
            let base = NSImage(systemSymbolName: "xmark", accessibilityDescription: "关闭")
            let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [Theme.secondaryText]))
            btn.image = base?.withSymbolConfiguration(config)
        } else {
            btn.title = "×"
            btn.font = Theme.monoFont(size: pointSize)
        }
        return btn
    }

    private func deepHitControl(in view: NSView, localInSelf: NSPoint) -> NSControl? {
        for sub in view.subviews.reversed() {
            let frameInSelf = convert(sub.bounds, from: sub)
            guard frameInSelf.contains(localInSelf) else { continue }
            if let control = sub as? NSControl, control.isEnabled, !control.isHidden {
                return control
            }
            if let nested = deepHitControl(in: sub, localInSelf: localInSelf) {
                return nested
            }
        }
        return nil
    }
}

// MARK: - List row (full-width bar)

final class ProjectListItemView: ProjectClickableView {
    private let nameLabel = NSTextField(labelWithString: "")
    private let metaLabel = NSTextField(labelWithString: "")
    private let statusMark = BusyStatusView()
    private let chatSplit: NSSegmentedControl
    private let scmSplit: NSSegmentedControl
    private let closeButton: NSButton
    private let top = NSStackView()
    private let metaRow = NSStackView()
    private let content = NSStackView()
    private let stack = NSStackView()
    /// Pushes actions + close to the trailing edge (avoids NSStackView trailing-gravity quirks).
    private let flexSpacer = NSView()
    private var statusHeightConstraint: NSLayoutConstraint!
    private var closeHeightConstraint: NSLayoutConstraint!
    private var compact = false

    /// Anchor for the quick-prompt / chat-history popover.
    var composeAnchor: NSView { chatSplit }
    var chatHistoryAnchor: NSView { chatSplit }

    override init(frame frameRect: NSRect) {
        chatSplit = ProjectClickableView.makeChatSplitControl()
        scmSplit = ProjectClickableView.makeSCMSplitControl()
        closeButton = ProjectClickableView.makeCloseIconButton(pointSize: 18)
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Theme.panel.cgColor
        layer?.cornerRadius = 6
        layer?.borderWidth = 1
        layer?.borderColor = Theme.divider.cgColor

        nameLabel.font = Theme.titleFont(size: 15)
        nameLabel.textColor = Theme.primaryText
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        metaLabel.font = Theme.monoFont(size: 11)
        metaLabel.textColor = Theme.secondaryText
        metaLabel.lineBreakMode = .byTruncatingTail
        metaLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        chatSplit.target = self
        chatSplit.action = #selector(chatSplitClicked(_:))
        scmSplit.target = self
        scmSplit.action = #selector(scmSplitClicked(_:))

        closeButton.target = self
        closeButton.action = #selector(closeTapped)

        top.setViews([nameLabel], in: .leading)
        top.orientation = .horizontal
        top.alignment = .centerY
        top.spacing = 6
        top.setContentHuggingPriority(.defaultHigh, for: .horizontal)

        // Second row: Git | 一键git | ▾ + meta
        metaRow.setViews([scmSplit, metaLabel], in: .leading)
        metaRow.orientation = .horizontal
        metaRow.alignment = .centerY
        metaRow.spacing = 6

        content.setViews([top, metaRow], in: .leading)
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 4
        content.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        content.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        flexSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        flexSpacer.setContentCompressionResistancePriority(.fittingSizeCompression, for: .horizontal)

        chatSplit.setContentHuggingPriority(.required, for: .horizontal)
        scmSplit.setContentHuggingPriority(.required, for: .horizontal)
        closeButton.setContentHuggingPriority(.required, for: .horizontal)

        // status | content | flex | 对话组 | close
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        stack.setViews([statusMark, content, flexSpacer, chatSplit, closeButton], in: .leading)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        statusHeightConstraint = statusMark.heightAnchor.constraint(equalToConstant: 40)
        closeHeightConstraint = closeButton.heightAnchor.constraint(equalToConstant: 40)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            statusMark.widthAnchor.constraint(equalToConstant: 18),
            statusHeightConstraint,
            closeButton.widthAnchor.constraint(equalToConstant: 28),
            closeHeightConstraint,
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Compact / strip = single row (SCM + age beside title). Comfortable / regular = two rows.
    private func applyRowMode(compact: Bool, strip: Bool) {
        let single = compact || strip
        if single {
            if scmSplit.superview !== top {
                scmSplit.removeFromSuperview()
                top.addArrangedSubview(scmSplit)
            }
            if metaLabel.superview !== top {
                metaLabel.removeFromSuperview()
                top.addArrangedSubview(metaLabel)
            }
            metaRow.isHidden = true
            metaLabel.isHidden = strip
            content.spacing = 0
            statusHeightConstraint.constant = strip ? 20 : 28
            closeHeightConstraint.constant = strip ? 20 : 28
        } else {
            if scmSplit.superview !== metaRow {
                scmSplit.removeFromSuperview()
                metaRow.insertArrangedSubview(scmSplit, at: 0)
            }
            if metaLabel.superview !== metaRow {
                metaLabel.removeFromSuperview()
                metaRow.addArrangedSubview(metaLabel)
            }
            metaLabel.isHidden = false
            metaRow.isHidden = false
            content.spacing = 4
            statusHeightConstraint.constant = 40
            closeHeightConstraint.constant = 40
        }
    }

    func apply(_ project: CursorProject, selected: Bool, compact: Bool, strip: Bool = false) {
        self.compact = compact || strip
        applyRowMode(compact: compact, strip: strip)

        let title = Preferences.projectDisplayTitle(label: project.label, projectId: project.id)
        nameLabel.stringValue = title
        nameLabel.font = Theme.titleFont(size: strip ? 11 : (compact ? 13 : 15))
        statusMark.isHidden = strip
        chatSplit.isHidden = strip
        scmSplit.isHidden = strip
        closeButton.isHidden = false
        metaLabel.stringValue = metaLine(project)
        metaLabel.textColor = Theme.secondaryText
        toolTip = projectTooltip(project)

        displayedGit = strip ? nil : project.git
        if !strip {
            ProjectClickableView.applySCMGitAppearance(scmSplit, git: project.git)
        }

        statusMark.apply(activity: project.activity)
        applyChrome(for: project.activity, selected: selected, corner: strip ? 4 : 6)

        // Tighten horizontal padding in ~100pt strip.
        for c in constraints where c.firstAttribute == .leading && c.firstItem as? NSView == stack {
            c.constant = strip ? 4 : 10
        }
        for c in constraints where c.firstAttribute == .trailing && c.firstItem as? NSView == stack {
            c.constant = strip ? -4 : -10
        }
    }
}

// MARK: - Card cell

final class ProjectCardItemView: ProjectClickableView {
    private let glyph = NSTextField(labelWithString: "")
    private let nameLabel = NSTextField(labelWithString: "")
    private let metaLabel = NSTextField(labelWithString: "")
    private let statusMark = BusyStatusView()
    private let chatSplit: NSSegmentedControl
    private let scmSplit: NSSegmentedControl
    private let closeButton: NSButton
    private let glyphBox = NSView()
    private let rootStack = NSStackView()
    private let metaRow = NSStackView()

    /// Anchor for the quick-prompt / chat-history popover.
    var composeAnchor: NSView { chatSplit }
    var chatHistoryAnchor: NSView { chatSplit }

    override init(frame frameRect: NSRect) {
        chatSplit = ProjectClickableView.makeChatSplitControl()
        scmSplit = ProjectClickableView.makeSCMSplitControl()
        closeButton = ProjectClickableView.makeCloseIconButton(pointSize: 18)
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Theme.panel.cgColor
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        layer?.borderColor = Theme.divider.cgColor

        glyphBox.wantsLayer = true
        glyphBox.layer?.cornerRadius = 8
        glyphBox.layer?.backgroundColor = Theme.background.cgColor
        glyphBox.translatesAutoresizingMaskIntoConstraints = false

        glyph.font = Theme.kpiFont(size: 13)
        glyph.textColor = Theme.primaryText
        glyph.alignment = .center
        glyph.translatesAutoresizingMaskIntoConstraints = false
        glyphBox.addSubview(glyph)

        nameLabel.font = Theme.titleFont(size: 13)
        nameLabel.textColor = Theme.primaryText
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        metaLabel.font = Theme.monoFont(size: 10)
        metaLabel.textColor = Theme.secondaryText
        metaLabel.lineBreakMode = .byTruncatingTail
        metaLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        chatSplit.target = self
        chatSplit.action = #selector(chatSplitClicked(_:))
        scmSplit.target = self
        scmSplit.action = #selector(scmSplitClicked(_:))

        closeButton.target = self
        closeButton.action = #selector(closeTapped)

        // Title row: glyph + name
        let titleRow = NSStackView(views: [glyphBox, nameLabel])
        titleRow.orientation = .horizontal
        titleRow.alignment = .centerY
        titleRow.spacing = 8

        // Meta row (second line): Git | 一键git | ▾ + status text
        metaRow.setViews([scmSplit, metaLabel], in: .leading)
        metaRow.orientation = .horizontal
        metaRow.alignment = .centerY
        metaRow.spacing = 6

        let body = NSStackView(views: [titleRow, metaRow])
        body.orientation = .vertical
        body.alignment = .leading
        body.spacing = 6
        body.distribution = .equalSpacing
        body.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        body.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let flexSpacer = NSView()
        flexSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        flexSpacer.setContentCompressionResistancePriority(.fittingSizeCompression, for: .horizontal)
        chatSplit.setContentHuggingPriority(.required, for: .horizontal)
        scmSplit.setContentHuggingPriority(.required, for: .horizontal)
        closeButton.setContentHuggingPriority(.required, for: .horizontal)

        // status | body | flex | 对话组 | close
        rootStack.orientation = .horizontal
        rootStack.alignment = .centerY
        rootStack.spacing = 8
        rootStack.setViews([statusMark, body, flexSpacer, chatSplit, closeButton], in: .leading)
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rootStack)

        NSLayoutConstraint.activate([
            rootStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            rootStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            rootStack.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            rootStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),

            glyphBox.widthAnchor.constraint(equalToConstant: 32),
            glyphBox.heightAnchor.constraint(equalToConstant: 32),
            glyph.centerXAnchor.constraint(equalTo: glyphBox.centerXAnchor),
            glyph.centerYAnchor.constraint(equalTo: glyphBox.centerYAnchor),
            glyph.leadingAnchor.constraint(greaterThanOrEqualTo: glyphBox.leadingAnchor, constant: 2),
            glyph.trailingAnchor.constraint(lessThanOrEqualTo: glyphBox.trailingAnchor, constant: -2),

            statusMark.widthAnchor.constraint(equalToConstant: 18),
            statusMark.heightAnchor.constraint(equalToConstant: 44),
            closeButton.widthAnchor.constraint(equalToConstant: 28),
            closeButton.heightAnchor.constraint(equalToConstant: 44),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func apply(_ project: CursorProject, selected: Bool) {
        chatSplit.isHidden = false
        scmSplit.isHidden = false
        closeButton.isHidden = false
        statusMark.isHidden = false
        metaRow.isHidden = false
        layer?.opacity = 1

        glyph.stringValue = ProjectNameGlyph.abbreviation(project.label)
        nameLabel.stringValue = Preferences.projectDisplayTitle(label: project.label, projectId: project.id)
        nameLabel.textColor = Theme.primaryText
        metaLabel.stringValue = metaLine(project)
        metaLabel.textColor = Theme.secondaryText
        toolTip = projectTooltip(project)

        displayedGit = project.git
        ProjectClickableView.applySCMGitAppearance(scmSplit, git: project.git)

        let color = Theme.activityColor(project.activity)
        glyphBox.layer?.backgroundColor = color.withAlphaComponent(0.12).cgColor
        glyph.textColor = color
        statusMark.apply(activity: project.activity)
        applyChrome(for: project.activity, selected: selected, corner: 8)
    }

    /// Card chrome for closed / historical workspaces (open on click).
    func applyHistorical(_ project: HistoricalProject, selected: Bool = false) {
        chatSplit.isHidden = true
        scmSplit.isHidden = true
        displayedGit = nil
        closeButton.isHidden = true
        statusMark.isHidden = true
        metaRow.isHidden = false
        layer?.opacity = 0.92

        glyph.stringValue = ProjectNameGlyph.abbreviation(project.label)
        nameLabel.stringValue = Preferences.projectDisplayTitle(label: project.label, projectId: project.id)
        nameLabel.textColor = Theme.secondaryText
        metaLabel.stringValue = "已关闭 · \(abbreviateHomePath(project.path))"
        metaLabel.textColor = Theme.secondaryText
        metaLabel.isHidden = false

        glyphBox.layer?.backgroundColor = Theme.secondaryText.withAlphaComponent(0.10).cgColor
        glyph.textColor = Theme.secondaryText
        layer?.backgroundColor = Theme.panel.cgColor
        layer?.borderColor = selected
            ? Theme.busy.withAlphaComponent(0.7).cgColor
            : Theme.divider.cgColor
        layer?.borderWidth = selected ? 1.5 : 1
        layer?.cornerRadius = 8

        let noteTip = Preferences.projectNote(for: project.id).map { "\n备注：\($0)" } ?? ""
        toolTip = "在 Cursor 中重新打开\n\(project.path)\(noteTip)\n右键可编辑备注"
    }
}

// MARK: - Icon tile

final class ProjectIconItemView: ProjectClickableView {
    private let tile = NSView()
    private let glyph = NSTextField(labelWithString: "")
    private let nameLabel = NSTextField(labelWithString: "")
    private let statusMark = BusyStatusView()
    private let continueButton: NSButton
    private let closeButton: NSButton
    private var tileBottomToName: NSLayoutConstraint!
    private var tileBottomToSelf: NSLayoutConstraint!

    override init(frame frameRect: NSRect) {
        continueButton = NSButton(title: "续", target: nil, action: nil)
        closeButton = ProjectClickableView.makeCloseIconButton(pointSize: 12)
        super.init(frame: frameRect)
        wantsLayer = true

        tile.wantsLayer = true
        tile.layer?.cornerRadius = 12
        tile.layer?.backgroundColor = Theme.panel.cgColor
        tile.layer?.borderWidth = 1
        tile.layer?.borderColor = Theme.divider.cgColor
        tile.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tile)

        glyph.font = Theme.kpiFont(size: 22)
        glyph.textColor = Theme.primaryText
        glyph.alignment = .center
        glyph.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(glyph)

        statusMark.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(statusMark)

        continueButton.bezelStyle = .rounded
        continueButton.controlSize = .mini
        continueButton.font = Theme.monoFont(size: 9)
        continueButton.toolTip = "向该项目的 Cursor 对话框发送「继续」"
        continueButton.target = self
        continueButton.action = #selector(continueTapped)
        continueButton.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(continueButton)

        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(closeButton)

        nameLabel.font = Theme.monoFont(size: 11)
        nameLabel.textColor = Theme.secondaryText
        nameLabel.alignment = .center
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(nameLabel)

        tileBottomToName = tile.bottomAnchor.constraint(equalTo: nameLabel.topAnchor, constant: -6)
        tileBottomToSelf = tile.bottomAnchor.constraint(equalTo: bottomAnchor)
        tileBottomToSelf.isActive = false

        NSLayoutConstraint.activate([
            tile.topAnchor.constraint(equalTo: topAnchor),
            tile.centerXAnchor.constraint(equalTo: centerXAnchor),
            tile.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor),
            tile.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            tile.widthAnchor.constraint(equalTo: tile.heightAnchor),
            tileBottomToName,

            glyph.centerXAnchor.constraint(equalTo: tile.centerXAnchor),
            glyph.centerYAnchor.constraint(equalTo: tile.centerYAnchor),
            glyph.leadingAnchor.constraint(greaterThanOrEqualTo: tile.leadingAnchor, constant: 4),
            glyph.trailingAnchor.constraint(lessThanOrEqualTo: tile.trailingAnchor, constant: -4),

            statusMark.topAnchor.constraint(equalTo: tile.topAnchor, constant: 6),
            statusMark.trailingAnchor.constraint(equalTo: tile.trailingAnchor, constant: -6),
            statusMark.widthAnchor.constraint(equalToConstant: 12),
            statusMark.heightAnchor.constraint(equalToConstant: 12),

            closeButton.topAnchor.constraint(equalTo: tile.topAnchor, constant: 4),
            closeButton.leadingAnchor.constraint(equalTo: tile.leadingAnchor, constant: 4),
            closeButton.widthAnchor.constraint(equalToConstant: 16),
            closeButton.heightAnchor.constraint(equalToConstant: 16),

            continueButton.leadingAnchor.constraint(equalTo: tile.leadingAnchor, constant: 4),
            continueButton.bottomAnchor.constraint(equalTo: tile.bottomAnchor, constant: -4),

            nameLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            nameLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            nameLabel.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func apply(_ project: CursorProject, selected: Bool, tileSize: CGFloat, hideName: Bool = false) {
        alphaValue = 1
        glyph.stringValue = ProjectNameGlyph.abbreviation(project.label)
        glyph.font = Theme.kpiFont(size: max(hideName ? 14 : 16, tileSize * (hideName ? 0.34 : 0.28)))
        nameLabel.stringValue = Preferences.projectDisplayTitle(label: project.label, projectId: project.id)
        nameLabel.textColor = Theme.secondaryText
        nameLabel.isHidden = hideName
        tileBottomToName.isActive = !hideName
        tileBottomToSelf.isActive = hideName
        toolTip = projectTooltip(project, compact: true)
        continueButton.isHidden = hideName || tileSize < 56
        closeButton.isHidden = tileSize < 40
        statusMark.isHidden = false
        continueButton.contentTintColor = project.activity.isAlert ? Theme.alert : nil

        let color = Theme.activityColor(project.activity)
        glyph.textColor = color
        tile.layer?.cornerRadius = hideName ? 8 : 12
        statusMark.apply(activity: project.activity)

        if project.activity.isAlert {
            tile.layer?.backgroundColor = Theme.alert.withAlphaComponent(0.08).cgColor
            tile.layer?.borderColor = Theme.alert.withAlphaComponent(selected ? 0.95 : 0.75).cgColor
            tile.layer?.borderWidth = selected ? 2 : 1.5
        } else {
            tile.layer?.backgroundColor = Theme.panel.cgColor
            tile.layer?.borderColor = selected
                ? Theme.busy.withAlphaComponent(0.75).cgColor
                : Theme.divider.cgColor
            tile.layer?.borderWidth = selected ? 2 : 1
        }
    }

    /// Icon tile for closed / historical workspaces (open on click).
    func applyHistorical(
        _ project: HistoricalProject,
        tileSize: CGFloat,
        hideName: Bool = false,
        selected: Bool = false
    ) {
        alphaValue = 0.92
        glyph.stringValue = ProjectNameGlyph.abbreviation(project.label)
        glyph.font = Theme.kpiFont(size: max(hideName ? 14 : 16, tileSize * (hideName ? 0.34 : 0.28)))
        glyph.textColor = Theme.secondaryText
        nameLabel.stringValue = Preferences.projectDisplayTitle(label: project.label, projectId: project.id)
        nameLabel.textColor = Theme.secondaryText
        nameLabel.isHidden = hideName
        tileBottomToName.isActive = !hideName
        tileBottomToSelf.isActive = hideName
        continueButton.isHidden = true
        closeButton.isHidden = true
        statusMark.isHidden = true
        tile.layer?.cornerRadius = hideName ? 8 : 12
        tile.layer?.backgroundColor = Theme.panel.cgColor
        tile.layer?.borderColor = selected
            ? Theme.busy.withAlphaComponent(0.75).cgColor
            : Theme.divider.cgColor
        tile.layer?.borderWidth = selected ? 2 : 1

        let noteTip = Preferences.projectNote(for: project.id).map { "\n备注：\($0)" } ?? ""
        toolTip = "在 Cursor 中重新打开\n\(project.path)\(noteTip)\n右键可编辑备注"
    }
}

// MARK: - Historical (closed) row

final class HistoricalProjectItemView: ProjectClickableView {
    private let nameLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "已关闭")
    private let pathLabel = NSTextField(labelWithString: "")
    private let stack = NSStackView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Theme.panel.cgColor
        layer?.cornerRadius = 6
        layer?.borderWidth = 1
        layer?.borderColor = Theme.divider.cgColor
        layer?.opacity = 0.92

        nameLabel.font = Theme.titleFont(size: 13)
        nameLabel.textColor = Theme.secondaryText
        nameLabel.lineBreakMode = .byTruncatingTail

        statusLabel.font = Theme.monoFont(size: 11)
        statusLabel.textColor = Theme.secondaryText

        pathLabel.font = Theme.monoFont(size: 10)
        pathLabel.textColor = Theme.secondaryText
        pathLabel.lineBreakMode = .byTruncatingMiddle

        let top = NSStackView(views: [nameLabel, NSView(), statusLabel])
        top.orientation = .horizontal
        top.alignment = .centerY
        top.spacing = 8

        stack.setViews([top, pathLabel], in: .leading)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func apply(_ project: HistoricalProject, selected: Bool = false) {
        nameLabel.stringValue = Preferences.projectDisplayTitle(label: project.label, projectId: project.id)
        pathLabel.stringValue = abbreviateHomePath(project.path)
        layer?.borderColor = selected
            ? Theme.busy.withAlphaComponent(0.7).cgColor
            : Theme.divider.cgColor
        layer?.borderWidth = selected ? 1.5 : 1
        let noteTip = Preferences.projectNote(for: project.id).map { "\n备注：\($0)" } ?? ""
        toolTip = "在 Cursor 中重新打开\n\(project.path)\(noteTip)\n右键可编辑备注"
    }
}

// MARK: - Shared meta / chrome

private func abbreviateHomePath(_ path: String) -> String {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    if path.hasPrefix(home) {
        return "~" + path.dropFirst(home.count)
    }
    return path
}

private func gitBadgeStatusColor(_ git: ProjectGitSummary) -> NSColor {
    if git.hasConflict { return Theme.alert }
    if git.dirty { return Theme.stale }
    return Theme.idle
}

/// Click-to-show git history. Shared by list + card SCM group.
/// Uses a resizable floating panel (NSPopover cannot be user-resized).
private enum GitHistoryPopover {
    private static var activePanel: NSPanel?

    static func show(from anchor: NSView, summary: ProjectGitSummary) {
        if let panel = activePanel, panel.isVisible {
            panel.close()
            activePanel = nil
            return
        }

        let width: CGFloat = 400
        let height: CGFloat = 340
        let host = GitHistoryPopoverController(summary: summary)

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .closable, .resizable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.title = "提交历史"
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.level = .floating
        panel.hidesOnDeactivate = true
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: 300, height: 220)
        panel.contentViewController = host
        panel.setContentSize(NSSize(width: width, height: height))

        positionPanel(panel, width: width, height: height, relativeTo: anchor)
        panel.makeKeyAndOrderFront(nil)
        activePanel = panel

        let center = NotificationCenter.default
        center.addObserver(
            forName: NSWindow.willCloseNotification,
            object: panel,
            queue: .main
        ) { _ in
            cleanup(panel)
        }
        // Click elsewhere in MeoCursor (or any other window) → resign key → close.
        center.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: panel,
            queue: .main
        ) { [weak panel] _ in
            guard let panel, activePanel === panel else { return }
            panel.close()
        }
    }

    private static func cleanup(_ panel: NSPanel) {
        if activePanel === panel { activePanel = nil }
        GitCommitQuickTip.hide()
    }
}

/// Click-to-show AI chat history for one project (from already-scanned feed).
enum ProjectChatHistoryPopover {
    private static var activePanel: NSPanel?
    private static let maxSessions = 40

    static func show(
        from anchor: NSView,
        sessions: [TranscriptSession],
        projectLabel: String,
        onReveal: ((TranscriptSession) -> Void)?
    ) {
        if let panel = activePanel, panel.isVisible {
            panel.close()
            activePanel = nil
            return
        }

        let width: CGFloat = 420
        let height: CGFloat = 360
        let capped = Array(sessions.prefix(maxSessions))
        let host = ProjectChatHistoryController(
            sessions: capped,
            projectLabel: projectLabel,
            onReveal: { session in
                onReveal?(session)
            }
        )

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .closable, .resizable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.title = "对话历史 · \(projectLabel)"
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.level = .floating
        panel.hidesOnDeactivate = true
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: 300, height: 220)
        panel.contentViewController = host
        panel.setContentSize(NSSize(width: width, height: height))

        positionPanel(panel, width: width, height: height, relativeTo: anchor)
        panel.makeKeyAndOrderFront(nil)
        activePanel = panel

        let center = NotificationCenter.default
        center.addObserver(
            forName: NSWindow.willCloseNotification,
            object: panel,
            queue: .main
        ) { _ in
            if activePanel === panel { activePanel = nil }
        }
        center.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: panel,
            queue: .main
        ) { [weak panel] _ in
            guard let panel, activePanel === panel else { return }
            panel.close()
        }
    }
}

private func positionPanel(_ panel: NSPanel, width: CGFloat, height: CGFloat, relativeTo anchor: NSView) {
    guard let window = anchor.window else { return }
    let anchorRect = anchor.convert(anchor.bounds, to: nil)
    let screenRect = window.convertToScreen(anchorRect)
    var origin = NSPoint(x: screenRect.minX, y: screenRect.maxY + 6)
    if let screen = window.screen ?? NSScreen.main {
        let visible = screen.visibleFrame
        origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - width - 8)
        if origin.y + height > visible.maxY {
            origin.y = screenRect.minY - height - 6
        }
        origin.y = min(max(origin.y, visible.minY + 8), visible.maxY - height - 8)
    }
    panel.setFrameOrigin(origin)
}

private final class FlippedClipDocument: NSView {
    override var isFlipped: Bool { true }
}

private final class GitHistoryPopoverController: NSViewController {
    private let summary: ProjectGitSummary
    private weak var scrollView: NSScrollView?

    init(summary: ProjectGitSummary) {
        self.summary = summary
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 340))
        root.wantsLayer = true
        root.layer?.backgroundColor = Theme.panel.cgColor

        let header = makeHeader()
        header.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(header)

        let rule = NSView()
        rule.wantsLayer = true
        rule.layer?.backgroundColor = Theme.divider.cgColor
        rule.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(rule)

        let sectionLabel = NSTextField(labelWithString: "最近提交 · 悬停看全文 · 点击打开 GitHub")
        sectionLabel.font = Theme.titleFont(size: 11)
        sectionLabel.textColor = Theme.secondaryText
        sectionLabel.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(sectionLabel)

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scrollView = scroll

        // Flipped document so newest commits are at the visual top (not scrolled to bottom).
        let document = FlippedClipDocument()
        document.translatesAutoresizingMaskIntoConstraints = false
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        scroll.documentView = document

        let rows: [NSView]
        if summary.recentCommits.isEmpty {
            let empty = NSTextField(labelWithString: "暂无提交记录")
            empty.font = Theme.bodyFont(size: 12)
            empty.textColor = Theme.secondaryText
            empty.translatesAutoresizingMaskIntoConstraints = false
            rows = [empty]
        } else {
            rows = summary.recentCommits.enumerated().map { index, commit in
                makeCommitRow(commit: commit, showDivider: index < summary.recentCommits.count - 1)
            }
        }
        stack.setViews(rows, in: .leading)
        for row in rows {
            row.translatesAutoresizingMaskIntoConstraints = false
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }

        root.addSubview(scroll)
        view = root

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            header.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),

            rule.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 12),
            rule.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            rule.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            rule.heightAnchor.constraint(equalToConstant: 1),

            sectionLabel.topAnchor.constraint(equalTo: rule.bottomAnchor, constant: 10),
            sectionLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            sectionLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),

            scroll.topAnchor.constraint(equalTo: sectionLabel.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8),

            document.widthAnchor.constraint(equalTo: scroll.widthAnchor),
            stack.topAnchor.constraint(equalTo: document.topAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -10),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -8),
            stack.widthAnchor.constraint(equalTo: document.widthAnchor, constant: -20),
        ])
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        scrollToTop()
        // Layout settles one run-loop later for Auto Layout document height.
        DispatchQueue.main.async { [weak self] in
            self?.scrollToTop()
        }
    }

    private func scrollToTop() {
        guard let scroll = scrollView, let document = scroll.documentView else { return }
        document.layoutSubtreeIfNeeded()
        scroll.layoutSubtreeIfNeeded()
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 0))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func makeHeader() -> NSView {
        let box = NSView()
        let branchName = summary.branch.isEmpty ? "HEAD" : summary.branch

        let title = NSTextField(labelWithString: branchName)
        title.font = Theme.titleFont(size: 14)
        title.textColor = Theme.primaryText
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.translatesAutoresizingMaskIntoConstraints = false

        let statusChip = makeStatusChip()
        statusChip.translatesAutoresizingMaskIntoConstraints = false

        let sync = syncLabelText()
        let syncLabel = NSTextField(labelWithString: sync)
        syncLabel.font = Theme.monoFont(size: 11)
        syncLabel.textColor = Theme.secondaryText
        syncLabel.isHidden = sync.isEmpty
        syncLabel.translatesAutoresizingMaskIntoConstraints = false

        let top = NSStackView(views: [title, statusChip])
        top.orientation = .horizontal
        top.alignment = .centerY
        top.spacing = 8
        top.translatesAutoresizingMaskIntoConstraints = false

        let meta = NSTextField(labelWithString: headerMetaText())
        meta.font = Theme.monoFont(size: 11)
        meta.textColor = Theme.secondaryText
        meta.lineBreakMode = .byTruncatingTail
        meta.translatesAutoresizingMaskIntoConstraints = false

        box.addSubview(top)
        box.addSubview(meta)
        if !sync.isEmpty {
            box.addSubview(syncLabel)
        }

        var constraints: [NSLayoutConstraint] = [
            top.topAnchor.constraint(equalTo: box.topAnchor),
            top.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            top.trailingAnchor.constraint(lessThanOrEqualTo: box.trailingAnchor),

            meta.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 4),
            meta.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            meta.trailingAnchor.constraint(equalTo: box.trailingAnchor),
        ]
        if !sync.isEmpty {
            constraints.append(contentsOf: [
                syncLabel.topAnchor.constraint(equalTo: meta.bottomAnchor, constant: 2),
                syncLabel.leadingAnchor.constraint(equalTo: box.leadingAnchor),
                syncLabel.bottomAnchor.constraint(equalTo: box.bottomAnchor),
            ])
        } else {
            constraints.append(meta.bottomAnchor.constraint(equalTo: box.bottomAnchor))
        }
        NSLayoutConstraint.activate(constraints)
        return box
    }

    private func makeStatusChip() -> NSView {
        let (text, color): (String, NSColor) = {
            if summary.hasConflict { return ("冲突", Theme.alert) }
            if summary.dirty { return ("有变更", Theme.stale) }
            return ("干净", Theme.idle)
        }()

        let wrap = NSView()
        wrap.wantsLayer = true
        wrap.layer?.cornerRadius = 4
        wrap.layer?.backgroundColor = color.withAlphaComponent(0.14).cgColor

        let label = NSTextField(labelWithString: text)
        label.font = Theme.monoFont(size: 10)
        label.textColor = color
        label.translatesAutoresizingMaskIntoConstraints = false
        wrap.addSubview(label)
        wrap.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: wrap.topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: wrap.bottomAnchor, constant: -2),
            label.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: wrap.trailingAnchor, constant: -6),
        ])
        return wrap
    }

    private func headerMetaText() -> String {
        if summary.hasConflict { return "工作区存在冲突" }
        if summary.dirty {
            var parts: [String] = []
            if summary.changedFileCount > 0 {
                parts.append("\(summary.changedFileCount) 个文件")
            }
            if summary.insertions > 0 || summary.deletions > 0 {
                parts.append("+\(summary.insertions) −\(summary.deletions)")
            }
            return parts.isEmpty ? "工作区有未提交变更" : parts.joined(separator: " · ")
        }
        return "工作区干净"
    }

    private func syncLabelText() -> String {
        var parts: [String] = []
        if let ahead = summary.ahead, ahead > 0 { parts.append("领先 \(ahead)") }
        if let behind = summary.behind, behind > 0 { parts.append("落后 \(behind)") }
        return parts.joined(separator: " · ")
    }

    private func makeCommitRow(commit: GitCommitEntry, showDivider: Bool) -> NSView {
        let commitURL = summary.githubCommitURL(forHash: commit.fullHash)
        let row = GitCommitHistoryRowView()
        row.translatesAutoresizingMaskIntoConstraints = false
        row.commitURL = commitURL
        row.fullMessage = commit.hoverTooltip

        let msgLabel = NSTextField(labelWithString: commit.listTitle)
        msgLabel.font = Theme.bodyFont(size: 12)
        msgLabel.textColor = Theme.primaryText
        msgLabel.lineBreakMode = .byTruncatingTail
        msgLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        msgLabel.translatesAutoresizingMaskIntoConstraints = false

        let ageText = commit.ageAbbrev
        let ageLabel = NSTextField(labelWithString: ageText)
        ageLabel.font = Theme.monoFont(size: 11)
        ageLabel.textColor = Theme.secondaryText
        ageLabel.alignment = .right
        ageLabel.isHidden = ageText.isEmpty
        ageLabel.setContentHuggingPriority(.required, for: .horizontal)
        ageLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        ageLabel.translatesAutoresizingMaskIntoConstraints = false

        let linkIcon = NSImageView()
        linkIcon.translatesAutoresizingMaskIntoConstraints = false
        linkIcon.isHidden = commitURL == nil
        if #available(macOS 11.0, *), commitURL != nil {
            let base = NSImage(systemSymbolName: "arrow.up.right.square", accessibilityDescription: "打开 GitHub")
            let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
            linkIcon.image = base?.withSymbolConfiguration(config)
            linkIcon.contentTintColor = Theme.secondaryText
        }

        row.addSubview(msgLabel)
        row.addSubview(ageLabel)
        row.addSubview(linkIcon)

        var constraints: [NSLayoutConstraint] = [
            msgLabel.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 4),
            msgLabel.topAnchor.constraint(equalTo: row.topAnchor, constant: 8),
            msgLabel.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: showDivider ? -9 : -8),
            msgLabel.trailingAnchor.constraint(equalTo: ageLabel.leadingAnchor, constant: -8),

            ageLabel.centerYAnchor.constraint(equalTo: msgLabel.centerYAnchor),
            ageLabel.trailingAnchor.constraint(equalTo: linkIcon.leadingAnchor, constant: -6),
            ageLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 28),

            linkIcon.centerYAnchor.constraint(equalTo: msgLabel.centerYAnchor),
            linkIcon.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -4),
            linkIcon.widthAnchor.constraint(equalToConstant: 14),
            linkIcon.heightAnchor.constraint(equalToConstant: 14),

            row.heightAnchor.constraint(greaterThanOrEqualToConstant: showDivider ? 34 : 32),
        ]

        if showDivider {
            let lineView = NSView()
            lineView.wantsLayer = true
            lineView.layer?.backgroundColor = Theme.divider.withAlphaComponent(0.7).cgColor
            lineView.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(lineView)
            constraints.append(contentsOf: [
                lineView.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 4),
                lineView.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -4),
                lineView.bottomAnchor.constraint(equalTo: row.bottomAnchor),
                lineView.heightAnchor.constraint(equalToConstant: 1),
            ])
        }
        NSLayoutConstraint.activate(constraints)
        return row
    }
}

/// Clickable commit row — hover shows full message instantly; click opens GitHub.
private final class GitCommitHistoryRowView: NSView {
    var commitURL: URL?
    var fullMessage: String = ""

    override var mouseDownCanMoveWindow: Bool { false }

    /// Claim all hits so nested labels don't swallow the click.
    override func hitTest(_ point: NSPoint) -> NSView? {
        frame.contains(point) ? self : nil
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: commitURL == nil ? .arrow : .pointingHand)
    }

    override func mouseDown(with event: NSEvent) {
        guard let commitURL else { return }
        NSWorkspace.shared.open(commitURL)
    }

    override func mouseEntered(with event: NSEvent) {
        layer?.backgroundColor = Theme.background.cgColor
        if !fullMessage.isEmpty {
            GitCommitQuickTip.show(fullMessage, relativeTo: self)
        }
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = nil
        GitCommitQuickTip.hide()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 4
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// Instant hover tip (no system tooltip delay) for full commit subject.
private enum GitCommitQuickTip {
    private static var panel: NSPanel?
    private static var label: NSTextField?

    static func show(_ text: String, relativeTo view: NSView) {
        guard let window = view.window else { return }
        let tip = ensurePanel()
        let maxWidth: CGFloat = 420
        label?.preferredMaxLayoutWidth = maxWidth - 20
        label?.stringValue = text
        label?.invalidateIntrinsicContentSize()
        let fitting = label?.fittingSize ?? .zero
        let contentW = min(max(fitting.width + 20, 140), maxWidth)
        let contentH = max(fitting.height + 16, 32)
        tip.setContentSize(NSSize(width: contentW, height: contentH))

        let rowRect = view.convert(view.bounds, to: nil)
        let screenRect = window.convertToScreen(rowRect)
        var origin = NSPoint(x: screenRect.minX, y: screenRect.maxY + 4)
        if let screen = window.screen ?? NSScreen.main {
            let visible = screen.visibleFrame
            origin.x = min(max(origin.x, visible.minX + 4), visible.maxX - contentW - 4)
            if origin.y + contentH > visible.maxY {
                origin.y = screenRect.minY - contentH - 4
            }
        }
        tip.setFrameOrigin(origin)
        tip.orderFront(nil)
    }

    static func hide() {
        panel?.orderOut(nil)
    }

    private static func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 32),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        p.isFloatingPanel = true
        p.level = .floating + 1
        p.hasShadow = true
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hidesOnDeactivate = true
        p.ignoresMouseEvents = true

        let box = NSView(frame: .zero)
        box.wantsLayer = true
        box.layer?.backgroundColor = Theme.primaryText.cgColor
        box.layer?.cornerRadius = 6
        box.autoresizingMask = [.width, .height]

        let field = NSTextField(labelWithString: "")
        field.font = Theme.bodyFont(size: 12)
        field.textColor = Theme.panel
        field.lineBreakMode = .byWordWrapping
        field.maximumNumberOfLines = 6
        field.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(field)
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 10),
            field.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -10),
            field.topAnchor.constraint(equalTo: box.topAnchor, constant: 8),
            field.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -8),
        ])
        p.contentView = box
        panel = p
        label = field
        return p
    }
}

/// Second-line / compact age only — branch & dirty status live on the git tag color.
private func metaLine(_ project: CursorProject) -> String {
    if let msg = project.activity.alertMessage, !msg.isEmpty {
        let short = TranscriptPreviewReader.abbreviate(msg, limit: 36)
        if Preferences.autoContinueOnError {
            return "异常 · \(Int(MCConfig.autoContinueOnErrorDelay))s 后「\(MCConfig.autoContinuePrompt)」 · \(short)"
        }
        return "异常 · \(short)"
    }
    if let at = project.lastActivityAt {
        return RelativeTime.compactAge(at)
    }
    return "—"
}

private func projectTooltip(_ project: CursorProject, compact: Bool = false) -> String {
    let noteTip = Preferences.projectNote(for: project.id).map { compact ? " · \($0)" : "\n备注：\($0)" } ?? ""
    let alertTip: String = {
        guard project.activity.isAlert else { return "" }
        let msg = project.activity.alertMessage ?? ""
        let detail = msg.isEmpty ? "" : (compact ? "：\(msg)" : "：\(msg)")
        let auto = Preferences.autoContinueOnError
            ? (compact
                ? " · \(Int(MCConfig.autoContinueOnErrorDelay))s 后自动「\(MCConfig.autoContinuePrompt)」"
                : "\n约 \(Int(MCConfig.autoContinueOnErrorDelay)) 秒后将自动发送「\(MCConfig.autoContinuePrompt)」")
            : ""
        return compact ? " · 异常\(detail)\(auto)" : "\n异常\(detail)\(auto)"
    }()
    let gitTip: String = {
        guard let git = project.git else { return "" }
        return compact ? " · \(git.cardFragment)" : "\nGit：\(git.cardFragment)"
    }()
    if compact {
        return "\(project.label)\(noteTip)\(alertTip)\(gitTip) · \(project.activity.shortLabel)\n点击切换到 Cursor\n右键可置为正常 / 编辑备注"
    }
    return "点击切换到 Cursor 窗口「\(project.label)」\(noteTip)\(alertTip)\(gitTip)\n右键可置为正常 / 编辑备注"
}

private extension ProjectClickableView {
    func applyChrome(for activity: ProjectActivity, selected: Bool, corner: CGFloat) {
        layer?.cornerRadius = corner
        if activity.isAlert {
            layer?.backgroundColor = Theme.alert.withAlphaComponent(0.07).cgColor
            layer?.borderColor = Theme.alert.withAlphaComponent(selected ? 0.95 : 0.7).cgColor
            layer?.borderWidth = selected ? 2 : 1.5
        } else {
            layer?.backgroundColor = Theme.panel.cgColor
            layer?.borderColor = selected
                ? Theme.busy.withAlphaComponent(0.7).cgColor
                : Theme.divider.cgColor
            layer?.borderWidth = selected ? 1.5 : 1
        }
    }
}

// MARK: - Project chat history panel

private final class ProjectChatHistoryController: NSViewController {
    private let sessions: [TranscriptSession]
    private let projectLabel: String
    private let onReveal: (TranscriptSession) -> Void
    private weak var scrollView: NSScrollView?

    init(
        sessions: [TranscriptSession],
        projectLabel: String,
        onReveal: @escaping (TranscriptSession) -> Void
    ) {
        self.sessions = sessions
        self.projectLabel = projectLabel
        self.onReveal = onReveal
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 360))
        root.wantsLayer = true
        root.layer?.backgroundColor = Theme.panel.cgColor

        let countText = sessions.isEmpty
            ? "暂无会话"
            : "最近 \(sessions.count) 条 · 点击在 Finder 中定位"
        let sectionLabel = NSTextField(labelWithString: countText)
        sectionLabel.font = Theme.titleFont(size: 11)
        sectionLabel.textColor = Theme.secondaryText
        sectionLabel.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(sectionLabel)

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scrollView = scroll

        let document = FlippedClipDocument()
        document.translatesAutoresizingMaskIntoConstraints = false
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        scroll.documentView = document

        let rows: [NSView]
        if sessions.isEmpty {
            let empty = NSTextField(labelWithString: "该项目暂无 AI 对话记录")
            empty.font = Theme.bodyFont(size: 12)
            empty.textColor = Theme.secondaryText
            empty.translatesAutoresizingMaskIntoConstraints = false
            rows = [empty]
        } else {
            rows = sessions.enumerated().map { index, session in
                makeSessionRow(session: session, showDivider: index < sessions.count - 1)
            }
        }
        stack.setViews(rows, in: .leading)
        for row in rows {
            row.translatesAutoresizingMaskIntoConstraints = false
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }

        root.addSubview(scroll)
        view = root

        NSLayoutConstraint.activate([
            sectionLabel.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            sectionLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            sectionLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),

            scroll.topAnchor.constraint(equalTo: sectionLabel.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8),

            document.widthAnchor.constraint(equalTo: scroll.widthAnchor),
            stack.topAnchor.constraint(equalTo: document.topAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -10),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -8),
            stack.widthAnchor.constraint(equalTo: document.widthAnchor, constant: -20),
        ])
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        scrollToTop()
        DispatchQueue.main.async { [weak self] in
            self?.scrollToTop()
        }
    }

    private func scrollToTop() {
        guard let scroll = scrollView, let document = scroll.documentView else { return }
        document.layoutSubtreeIfNeeded()
        scroll.layoutSubtreeIfNeeded()
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 0))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func makeSessionRow(session: TranscriptSession, showDivider: Bool) -> NSView {
        let row = ChatHistoryRowView(frame: .zero)
        row.session = session
        row.onReveal = { [weak self] s in
            self?.onReveal(s)
        }

        let mark = BusyStatusView(frame: NSRect(x: 0, y: 0, width: 12, height: 12))
        let errored = session.endedWithError && session.turnStatus == .ended
        if errored {
            mark.apply(activity: .alert(message: session.endedError ?? "对话异常结束"))
        } else {
            mark.setActive(session.turnStatus == .streaming, color: Theme.turnColor(session.turnStatus))
        }
        mark.translatesAutoresizingMaskIntoConstraints = false

        let time = NSTextField(labelWithString: RelativeTime.clock(session.modifiedAt))
        time.font = Theme.monoFont(size: 10)
        time.textColor = Theme.secondaryText
        time.setContentHuggingPriority(.required, for: .horizontal)
        time.translatesAutoresizingMaskIntoConstraints = false

        let status = NSTextField(labelWithString: errored ? "异常" : session.turnStatus.shortLabel)
        status.font = Theme.monoFont(size: 10)
        status.textColor = errored ? Theme.alert : Theme.turnColor(session.turnStatus)
        status.setContentHuggingPriority(.required, for: .horizontal)
        status.translatesAutoresizingMaskIntoConstraints = false

        let promptText: String
        if errored, let err = session.endedError, !err.isEmpty {
            promptText = "异常：" + TranscriptPreviewReader.abbreviate(err, limit: 48)
        } else if session.lastPrompt.isEmpty {
            promptText = "（无提示词预览）"
        } else {
            promptText = TranscriptPreviewReader.abbreviate(session.lastPrompt, limit: 64)
        }
        let prompt = NSTextField(labelWithString: promptText)
        prompt.font = Theme.bodyFont(size: 12)
        prompt.textColor = errored ? Theme.alert : Theme.primaryText
        prompt.lineBreakMode = .byTruncatingTail
        prompt.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        prompt.translatesAutoresizingMaskIntoConstraints = false

        row.addSubview(mark)
        row.addSubview(time)
        row.addSubview(status)
        row.addSubview(prompt)

        var constraints: [NSLayoutConstraint] = [
            mark.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 4),
            mark.topAnchor.constraint(equalTo: row.topAnchor, constant: 10),
            mark.widthAnchor.constraint(equalToConstant: 12),
            mark.heightAnchor.constraint(equalToConstant: 12),

            time.leadingAnchor.constraint(equalTo: mark.trailingAnchor, constant: 8),
            time.centerYAnchor.constraint(equalTo: mark.centerYAnchor),

            status.leadingAnchor.constraint(equalTo: time.trailingAnchor, constant: 8),
            status.centerYAnchor.constraint(equalTo: mark.centerYAnchor),

            prompt.leadingAnchor.constraint(equalTo: mark.trailingAnchor, constant: 8),
            prompt.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -4),
            prompt.topAnchor.constraint(equalTo: mark.bottomAnchor, constant: 4),
            prompt.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: showDivider ? -9 : -8),

            row.heightAnchor.constraint(greaterThanOrEqualToConstant: showDivider ? 48 : 44),
        ]

        if showDivider {
            let line = NSView()
            line.wantsLayer = true
            line.layer?.backgroundColor = Theme.divider.withAlphaComponent(0.7).cgColor
            line.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(line)
            constraints.append(contentsOf: [
                line.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 4),
                line.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -4),
                line.bottomAnchor.constraint(equalTo: row.bottomAnchor),
                line.heightAnchor.constraint(equalToConstant: 1),
            ])
        }

        NSLayoutConstraint.activate(constraints)

        let tipPrompt = session.lastPrompt.isEmpty ? nil : session.lastPrompt
        let tipAnswer = session.lastAnswer.isEmpty ? nil : session.lastAnswer
        row.toolTip = [
            errored ? "异常" : session.turnStatus.shortLabel,
            RelativeTime.format(session.modifiedAt),
            tipPrompt.map { "提示词：\($0)" },
            tipAnswer.map { "回答：\($0)" },
            "点击在 Finder 中定位",
        ].compactMap { $0 }.joined(separator: "\n")

        return row
    }
}

private final class ChatHistoryRowView: NSView {
    var session: TranscriptSession?
    var onReveal: ((TranscriptSession) -> Void)?

    override var mouseDownCanMoveWindow: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        frame.contains(point) ? self : nil
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseDown(with event: NSEvent) {
        guard let session else { return }
        onReveal?(session)
    }

    override func mouseEntered(with event: NSEvent) {
        layer?.backgroundColor = Theme.background.cgColor
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }
}

// MARK: - Quick prompt composer (per-project)

/// Popover: type a prompt → Return / 「发送」 → Cursor chat for that project.
enum ProjectPromptComposerPopover {
    private static var active: NSPopover?

    static func show(
        from anchor: NSView,
        projectLabel: String,
        onSend: @escaping (String) -> Void
    ) {
        if let pop = active, pop.isShown {
            pop.performClose(nil)
            active = nil
            return
        }

        let vc = ProjectPromptComposerViewController(
            projectLabel: projectLabel,
            onSend: { text in
                onSend(text)
                active?.performClose(nil)
                active = nil
            }
        )
        let pop = NSPopover()
        pop.contentSize = NSSize(width: 340, height: 148)
        pop.behavior = .transient
        pop.animates = true
        pop.contentViewController = vc
        pop.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        active = pop
        DispatchQueue.main.async {
            vc.focusEditor()
        }
    }
}

private final class ProjectPromptComposerViewController: NSViewController, NSTextViewDelegate {
    private let projectLabel: String
    private let onSend: (String) -> Void
    private let titleLabel = NSTextField(labelWithString: "")
    private let hintLabel = NSTextField(labelWithString: "Return 发送 · Shift+Return 换行")
    private let sendButton = NSButton(title: "发送", target: nil, action: nil)
    private let scroll = NSScrollView()
    private let textView = NSTextView()

    init(projectLabel: String, onSend: @escaping (String) -> Void) {
        self.projectLabel = projectLabel
        self.onSend = onSend
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 148))
        root.wantsLayer = true
        view = root

        titleLabel.stringValue = "发送到：\(projectLabel)"
        titleLabel.font = Theme.monoFont(size: 11)
        titleLabel.textColor = Theme.primaryText
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(titleLabel)

        hintLabel.font = Theme.monoFont(size: 10)
        hintLabel.textColor = Theme.secondaryText
        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(hintLabel)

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
        textView.textContainerInset = NSSize(width: 6, height: 6)
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(
            width: 0,
            height: CGFloat.greatestFiniteMagnitude
        )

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
        scroll.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scroll)

        sendButton.bezelStyle = .rounded
        sendButton.controlSize = .small
        sendButton.font = Theme.monoFont(size: 11)
        sendButton.target = self
        sendButton.action = #selector(sendTapped)
        sendButton.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(sendButton)

        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            titleLabel.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: hintLabel.leadingAnchor, constant: -8),

            hintLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            hintLabel.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),

            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            scroll.trailingAnchor.constraint(equalTo: sendButton.leadingAnchor, constant: -8),
            scroll.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 8),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),

            sendButton.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            sendButton.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),
            sendButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 56),
        ])
    }

    func focusEditor() {
        view.window?.makeFirstResponder(textView)
    }

    @objc private func sendTapped() {
        submit()
    }

    private func submit() {
        let text = textView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        onSend(text)
    }

    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            let flags = NSApp.currentEvent?.modifierFlags ?? []
            if flags.contains(.shift) {
                textView.insertNewlineIgnoringFieldEditor(nil)
                return true
            }
            submit()
            return true
        }
        return false
    }
}
