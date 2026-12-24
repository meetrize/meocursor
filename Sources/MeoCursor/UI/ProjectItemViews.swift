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

    /// Split control: 一键git | ▾ — primary runs pipeline; chevron opens 继续/生成/提交/推送.
    @objc func scmSplitClicked(_ sender: NSSegmentedControl) {
        switch sender.selectedSegment {
        case 0:
            onGenerateCommitPushAll?()
        case 1:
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

    static func makeSmallActionButton(title: String, tooltip: String) -> NSButton {
        let btn = NSButton(title: title, target: nil, action: nil)
        btn.bezelStyle = .rounded
        btn.controlSize = .small
        btn.font = Theme.monoFont(size: 11)
        btn.toolTip = tooltip
        btn.setContentHuggingPriority(.required, for: .horizontal)
        btn.setContentCompressionResistancePriority(.required, for: .horizontal)
        return btn
    }

    /// 「一键git」+ 下拉三角：▾ 展开继续 / 生成 / 提交 / 推送。
    static func makeSCMSplitControl() -> NSSegmentedControl {
        let control = NSSegmentedControl(
            labels: ["一键git", ""],
            trackingMode: .momentary,
            target: nil,
            action: nil
        )
        control.segmentStyle = .rounded
        control.controlSize = .small
        control.font = Theme.monoFont(size: 11)
        control.setToolTip(
            "串行：生成 → 等待填入 → 提交 → 推送（上一步完成才做下一步）",
            forSegment: 0
        )
        control.setToolTip("更多：继续 / 生成 / 提交 / 推送", forSegment: 1)
        control.setWidth(56, forSegment: 0)
        control.setWidth(20, forSegment: 1)
        if #available(macOS 11.0, *) {
            let base = NSImage(
                systemSymbolName: "chevron.down",
                accessibilityDescription: "更多"
            )
            let config = NSImage.SymbolConfiguration(pointSize: 8, weight: .bold)
            control.setImage(base?.withSymbolConfiguration(config), forSegment: 1)
            control.setLabel("", forSegment: 1)
        } else {
            control.setLabel("▾", forSegment: 1)
        }
        control.setContentHuggingPriority(.required, for: .horizontal)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)
        return control
    }

    /// Compact icon-only git tag; background color encodes clean / dirty / conflict.
    static func makeGitBadgeButton() -> NSButton {
        let btn = NSButton(title: "", target: nil, action: nil)
        btn.bezelStyle = .inline
        btn.isBordered = false
        btn.controlSize = .mini
        btn.imagePosition = .imageOnly
        btn.toolTip = "点击查看提交历史"
        btn.focusRingType = .none
        btn.wantsLayer = true
        btn.layer?.cornerRadius = 5
        btn.layer?.masksToBounds = true
        btn.setContentHuggingPriority(.required, for: .horizontal)
        btn.setContentCompressionResistancePriority(.required, for: .horizontal)
        if #available(macOS 11.0, *) {
            let base = NSImage(
                systemSymbolName: "arrow.triangle.branch",
                accessibilityDescription: "Git"
            )
            let config = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
            btn.image = base?.withSymbolConfiguration(config)
        }
        return btn
    }

    /// Tint git tag background + icon from status (clean / dirty / conflict).
    static func applyGitBadgeAppearance(_ button: NSButton, git: ProjectGitSummary) {
        let color = gitBadgeStatusColor(git)
        button.wantsLayer = true
        button.layer?.backgroundColor = color.withAlphaComponent(0.22).cgColor
        button.layer?.cornerRadius = 5
        if #available(macOS 11.0, *) {
            let base = NSImage(
                systemSymbolName: "arrow.triangle.branch",
                accessibilityDescription: "Git"
            )
            let config = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
            button.image = base?.withSymbolConfiguration(config)
        } else {
            button.contentTintColor = color
        }
        let status: String
        if git.hasConflict {
            status = "冲突"
        } else if git.dirty {
            status = "有变更"
        } else {
            status = "干净"
        }
        let branch = git.branch.isEmpty ? "HEAD" : git.branch
        button.toolTip = "\(branch) · \(status)\n点击查看提交历史"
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
    private let composeButton: NSButton
    private let scmSplit: NSSegmentedControl
    private let gitBadge: NSButton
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
    private var cachedGit: ProjectGitSummary?

    /// Anchor for the quick-prompt popover.
    var composeAnchor: NSView { composeButton }

    override init(frame frameRect: NSRect) {
        composeButton = ProjectClickableView.makeSmallActionButton(
            title: "对话",
            tooltip: "向该项目发送提示词（回车或点发送）"
        )
        scmSplit = ProjectClickableView.makeSCMSplitControl()
        gitBadge = ProjectClickableView.makeGitBadgeButton()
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

        composeButton.target = self
        composeButton.action = #selector(composePromptTapped)
        scmSplit.target = self
        scmSplit.action = #selector(scmSplitClicked(_:))
        gitBadge.target = self
        gitBadge.action = #selector(gitBadgeTapped)

        closeButton.target = self
        closeButton.action = #selector(closeTapped)

        top.setViews([nameLabel], in: .leading)
        top.orientation = .horizontal
        top.alignment = .centerY
        top.spacing = 6
        top.setContentHuggingPriority(.defaultHigh, for: .horizontal)

        metaRow.setViews([gitBadge, metaLabel], in: .leading)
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

        composeButton.setContentHuggingPriority(.required, for: .horizontal)
        scmSplit.setContentHuggingPriority(.required, for: .horizontal)
        closeButton.setContentHuggingPriority(.required, for: .horizontal)

        // status | content | flex | 对话 | 一键git | close
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        stack.setViews([statusMark, content, flexSpacer, composeButton, scmSplit, closeButton], in: .leading)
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
            gitBadge.widthAnchor.constraint(equalToConstant: 20),
            gitBadge.heightAnchor.constraint(equalToConstant: 18),
            closeButton.widthAnchor.constraint(equalToConstant: 28),
            closeHeightConstraint,
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @objc private func gitBadgeTapped() {
        guard let git = cachedGit else { return }
        GitHistoryPopover.show(from: gitBadge, summary: git)
    }

    /// Compact / strip = single row (git + age beside title). Comfortable / regular = two rows.
    private func applyRowMode(compact: Bool, strip: Bool) {
        let single = compact || strip
        if single {
            if gitBadge.superview !== top {
                gitBadge.removeFromSuperview()
                top.addArrangedSubview(gitBadge)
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
            if gitBadge.superview !== metaRow {
                gitBadge.removeFromSuperview()
                metaRow.insertArrangedSubview(gitBadge, at: 0)
            }
            if metaLabel.superview !== metaRow {
                metaLabel.removeFromSuperview()
                metaRow.addArrangedSubview(metaLabel)
            }
            metaLabel.isHidden = false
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
        composeButton.isHidden = strip
        scmSplit.isHidden = strip
        closeButton.isHidden = false
        metaLabel.stringValue = metaLine(project)
        metaLabel.textColor = Theme.secondaryText
        toolTip = projectTooltip(project)

        if let git = project.git, !strip {
            cachedGit = git
            gitBadge.isHidden = false
            ProjectClickableView.applyGitBadgeAppearance(gitBadge, git: git)
        } else {
            cachedGit = nil
            gitBadge.isHidden = true
        }
        if !compact && !strip {
            metaRow.isHidden = gitBadge.isHidden && metaLabel.isHidden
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
    private let composeButton: NSButton
    private let scmSplit: NSSegmentedControl
    private let gitBadge: NSButton
    private let closeButton: NSButton
    private let glyphBox = NSView()
    private let rootStack = NSStackView()
    private var cachedGit: ProjectGitSummary?

    /// Anchor for the quick-prompt popover.
    var composeAnchor: NSView { composeButton }

    override init(frame frameRect: NSRect) {
        composeButton = ProjectClickableView.makeSmallActionButton(
            title: "对话",
            tooltip: "向该项目发送提示词（回车或点发送）"
        )
        scmSplit = ProjectClickableView.makeSCMSplitControl()
        gitBadge = ProjectClickableView.makeGitBadgeButton()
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

        composeButton.target = self
        composeButton.action = #selector(composePromptTapped)
        scmSplit.target = self
        scmSplit.action = #selector(scmSplitClicked(_:))
        gitBadge.target = self
        gitBadge.action = #selector(gitBadgeTapped)

        closeButton.target = self
        closeButton.action = #selector(closeTapped)

        // Title row: glyph + name
        let titleRow = NSStackView(views: [glyphBox, nameLabel])
        titleRow.orientation = .horizontal
        titleRow.alignment = .centerY
        titleRow.spacing = 8

        // Meta row (second line): git badge + status text
        let metaRow = NSStackView(views: [gitBadge, metaLabel])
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
        composeButton.setContentHuggingPriority(.required, for: .horizontal)
        scmSplit.setContentHuggingPriority(.required, for: .horizontal)
        closeButton.setContentHuggingPriority(.required, for: .horizontal)

        // status | body | flex | 对话 | 一键git | close
        rootStack.orientation = .horizontal
        rootStack.alignment = .centerY
        rootStack.spacing = 8
        rootStack.setViews([statusMark, body, flexSpacer, composeButton, scmSplit, closeButton], in: .leading)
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
            gitBadge.widthAnchor.constraint(equalToConstant: 20),
            gitBadge.heightAnchor.constraint(equalToConstant: 18),
            closeButton.widthAnchor.constraint(equalToConstant: 28),
            closeButton.heightAnchor.constraint(equalToConstant: 44),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @objc private func gitBadgeTapped() {
        guard let git = cachedGit else { return }
        GitHistoryPopover.show(from: gitBadge, summary: git)
    }

    func apply(_ project: CursorProject, selected: Bool) {
        composeButton.isHidden = false
        scmSplit.isHidden = false
        closeButton.isHidden = false
        statusMark.isHidden = false
        layer?.opacity = 1

        glyph.stringValue = ProjectNameGlyph.abbreviation(project.label)
        nameLabel.stringValue = Preferences.projectDisplayTitle(label: project.label, projectId: project.id)
        nameLabel.textColor = Theme.primaryText
        metaLabel.stringValue = metaLine(project)
        metaLabel.textColor = Theme.secondaryText
        toolTip = projectTooltip(project)

        if let git = project.git {
            cachedGit = git
            gitBadge.isHidden = false
            ProjectClickableView.applyGitBadgeAppearance(gitBadge, git: git)
        } else {
            cachedGit = nil
            gitBadge.isHidden = true
        }
        if let metaRow = gitBadge.superview {
            metaRow.isHidden = false
        }

        let color = Theme.activityColor(project.activity)
        glyphBox.layer?.backgroundColor = color.withAlphaComponent(0.12).cgColor
        glyph.textColor = color
        statusMark.apply(activity: project.activity)
        applyChrome(for: project.activity, selected: selected, corner: 8)
    }

    /// Card chrome for closed / historical workspaces (open on click).
    func applyHistorical(_ project: HistoricalProject) {
        composeButton.isHidden = true
        scmSplit.isHidden = true
        gitBadge.isHidden = true
        cachedGit = nil
        closeButton.isHidden = true
        statusMark.isHidden = true
        layer?.opacity = 0.92

        glyph.stringValue = ProjectNameGlyph.abbreviation(project.label)
        nameLabel.stringValue = Preferences.projectDisplayTitle(label: project.label, projectId: project.id)
        nameLabel.textColor = Theme.secondaryText
        metaLabel.stringValue = "已关闭 · \(abbreviateHomePath(project.path))"
        metaLabel.textColor = Theme.secondaryText
        metaLabel.isHidden = false
        if let metaRow = gitBadge.superview {
            metaRow.isHidden = false
        }

        glyphBox.layer?.backgroundColor = Theme.secondaryText.withAlphaComponent(0.10).cgColor
        glyph.textColor = Theme.secondaryText
        layer?.backgroundColor = Theme.panel.cgColor
        layer?.borderColor = Theme.divider.cgColor
        layer?.borderWidth = 1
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
    func applyHistorical(_ project: HistoricalProject, tileSize: CGFloat, hideName: Bool = false) {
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
        tile.layer?.borderColor = Theme.divider.cgColor
        tile.layer?.borderWidth = 1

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

    func apply(_ project: HistoricalProject) {
        nameLabel.stringValue = Preferences.projectDisplayTitle(label: project.label, projectId: project.id)
        pathLabel.stringValue = abbreviateHomePath(project.path)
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

/// Click-to-show git history. Shared by list + card badges.
/// Uses a resizable floating panel (NSPopover cannot be user-resized).
private enum GitHistoryPopover {
    private static var activePanel: NSPanel?

    static func show(from button: NSButton, summary: ProjectGitSummary) {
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

        if let window = button.window {
            let buttonRect = button.convert(button.bounds, to: nil)
            let screenRect = window.convertToScreen(buttonRect)
            var origin = NSPoint(x: screenRect.minX, y: screenRect.maxY + 6)
            if let screen = window.screen ?? NSScreen.main {
                let visible = screen.visibleFrame
                origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - width - 8)
                // Prefer below the badge; if no room, place above.
                if origin.y + height > visible.maxY {
                    origin.y = screenRect.minY - height - 6
                }
                origin.y = min(max(origin.y, visible.minY + 8), visible.maxY - height - 8)
            }
            panel.setFrameOrigin(origin)
        }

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
