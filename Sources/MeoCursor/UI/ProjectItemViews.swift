import AppKit

// MARK: - List / board row (full-width bar)

final class ProjectListItemView: NSView {
    var onClick: (() -> Void)?

    private let nameLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private let metaLabel = NSTextField(labelWithString: "")
    private let dot = PulseDotView()
    private let stack = NSStackView()
    private var compact = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Theme.panel.cgColor
        layer?.cornerRadius = 6
        layer?.borderWidth = 1
        layer?.borderColor = Theme.divider.cgColor

        nameLabel.font = Theme.titleFont(size: 15)
        nameLabel.textColor = Theme.primaryText
        nameLabel.lineBreakMode = .byTruncatingTail
        statusLabel.font = Theme.monoFont(size: 11)
        metaLabel.font = Theme.monoFont(size: 11)
        metaLabel.textColor = Theme.secondaryText
        metaLabel.lineBreakMode = .byTruncatingTail

        let top = NSStackView(views: [nameLabel, NSView(), dot, statusLabel])
        top.orientation = .horizontal
        top.alignment = .centerY
        top.spacing = 8

        stack.setViews([top, metaLabel], in: .leading)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 9),
            dot.heightAnchor.constraint(equalToConstant: 9),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func apply(_ project: CursorProject, selected: Bool, compact: Bool, strip: Bool = false) {
        self.compact = compact || strip
        nameLabel.stringValue = project.label
        nameLabel.font = Theme.titleFont(size: strip ? 11 : (compact ? 13 : 15))
        statusLabel.stringValue = project.activity.shortLabel
        statusLabel.textColor = Theme.activityColor(project.activity)
        statusLabel.isHidden = strip
        metaLabel.isHidden = compact || strip
        metaLabel.stringValue = metaLine(project)
        toolTip = "点击切换到 Cursor 窗口「\(project.label)」"

        let busy = project.activity.isBusy
        dot.setActive(busy, color: Theme.activityColor(project.activity))
        if !busy {
            dot.layer?.backgroundColor = Theme.activityColor(project.activity).cgColor
            dot.layer?.opacity = 1
        }

        layer?.cornerRadius = strip ? 4 : 6
        layer?.borderColor = selected ? Theme.busy.withAlphaComponent(0.7).cgColor : Theme.divider.cgColor
        layer?.borderWidth = selected ? 1.5 : 1

        // Tighten horizontal padding in ~100pt strip.
        for c in constraints where c.firstAttribute == .leading && c.firstItem as? NSView == stack {
            c.constant = strip ? 4 : 12
        }
        for c in constraints where c.firstAttribute == .trailing && c.firstItem as? NSView == stack {
            c.constant = strip ? -4 : -12
        }
    }

    override func mouseDown(with event: NSEvent) { onClick?() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

// MARK: - Card cell

final class ProjectCardItemView: NSView {
    var onClick: (() -> Void)?

    private let glyph = NSTextField(labelWithString: "")
    private let nameLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private let metaLabel = NSTextField(labelWithString: "")
    private let dot = PulseDotView()
    private let glyphBox = NSView()

    override init(frame frameRect: NSRect) {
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

        glyph.font = Theme.kpiFont(size: 14)
        glyph.textColor = Theme.primaryText
        glyph.alignment = .center
        glyph.translatesAutoresizingMaskIntoConstraints = false
        glyphBox.addSubview(glyph)

        nameLabel.font = Theme.titleFont(size: 14)
        nameLabel.textColor = Theme.primaryText
        nameLabel.lineBreakMode = .byTruncatingTail
        statusLabel.font = Theme.monoFont(size: 11)
        metaLabel.font = Theme.monoFont(size: 10)
        metaLabel.textColor = Theme.secondaryText
        metaLabel.lineBreakMode = .byTruncatingTail

        let titleRow = NSStackView(views: [nameLabel, NSView(), dot, statusLabel])
        titleRow.orientation = .horizontal
        titleRow.alignment = .centerY
        titleRow.spacing = 6

        let textCol = NSStackView(views: [titleRow, metaLabel])
        textCol.orientation = .vertical
        textCol.alignment = .leading
        textCol.spacing = 4

        let row = NSStackView(views: [glyphBox, textCol])
        row.orientation = .horizontal
        row.alignment = .top
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            row.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -12),
            glyphBox.widthAnchor.constraint(equalToConstant: 36),
            glyphBox.heightAnchor.constraint(equalToConstant: 36),
            glyph.centerXAnchor.constraint(equalTo: glyphBox.centerXAnchor),
            glyph.centerYAnchor.constraint(equalTo: glyphBox.centerYAnchor),
            glyph.leadingAnchor.constraint(greaterThanOrEqualTo: glyphBox.leadingAnchor, constant: 2),
            glyph.trailingAnchor.constraint(lessThanOrEqualTo: glyphBox.trailingAnchor, constant: -2),
            dot.widthAnchor.constraint(equalToConstant: 9),
            dot.heightAnchor.constraint(equalToConstant: 9),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func apply(_ project: CursorProject, selected: Bool) {
        glyph.stringValue = ProjectNameGlyph.abbreviation(project.label)
        nameLabel.stringValue = project.label
        statusLabel.stringValue = project.activity.shortLabel
        statusLabel.textColor = Theme.activityColor(project.activity)
        metaLabel.stringValue = metaLine(project)
        toolTip = "点击切换到 Cursor 窗口「\(project.label)」"

        let color = Theme.activityColor(project.activity)
        glyphBox.layer?.backgroundColor = color.withAlphaComponent(0.12).cgColor
        glyph.textColor = color

        let busy = project.activity.isBusy
        dot.setActive(busy, color: color)
        if !busy {
            dot.layer?.backgroundColor = color.cgColor
            dot.layer?.opacity = 1
        }

        layer?.borderColor = selected ? Theme.busy.withAlphaComponent(0.7).cgColor : Theme.divider.cgColor
        layer?.borderWidth = selected ? 1.5 : 1
    }

    override func mouseDown(with event: NSEvent) { onClick?() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

// MARK: - Icon tile

final class ProjectIconItemView: NSView {
    var onClick: (() -> Void)?

    private let tile = NSView()
    private let glyph = NSTextField(labelWithString: "")
    private let nameLabel = NSTextField(labelWithString: "")
    private let dot = PulseDotView()
    private var tileBottomToName: NSLayoutConstraint!
    private var tileBottomToSelf: NSLayoutConstraint!

    override init(frame frameRect: NSRect) {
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

        dot.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(dot)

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

            dot.topAnchor.constraint(equalTo: tile.topAnchor, constant: 8),
            dot.trailingAnchor.constraint(equalTo: tile.trailingAnchor, constant: -8),
            dot.widthAnchor.constraint(equalToConstant: 9),
            dot.heightAnchor.constraint(equalToConstant: 9),

            nameLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            nameLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            nameLabel.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func apply(_ project: CursorProject, selected: Bool, tileSize: CGFloat, hideName: Bool = false) {
        glyph.stringValue = ProjectNameGlyph.abbreviation(project.label)
        glyph.font = Theme.kpiFont(size: max(hideName ? 14 : 16, tileSize * (hideName ? 0.34 : 0.28)))
        nameLabel.stringValue = project.label
        nameLabel.isHidden = hideName
        tileBottomToName.isActive = !hideName
        tileBottomToSelf.isActive = hideName
        toolTip = "\(project.label) · \(project.activity.shortLabel)\n点击切换到 Cursor"

        let color = Theme.activityColor(project.activity)
        glyph.textColor = color
        tile.layer?.backgroundColor = Theme.panel.cgColor
        tile.layer?.cornerRadius = hideName ? 8 : 12

        let busy = project.activity.isBusy
        dot.setActive(busy, color: color)
        if !busy {
            dot.layer?.backgroundColor = color.cgColor
            dot.layer?.opacity = 1
        }

        tile.layer?.borderColor = selected ? Theme.busy.withAlphaComponent(0.75).cgColor : Theme.divider.cgColor
        tile.layer?.borderWidth = selected ? 2 : 1
    }

    override func mouseDown(with event: NSEvent) { onClick?() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

// MARK: - Historical (closed) row

final class HistoricalProjectItemView: NSView {
    var onClick: (() -> Void)?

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
        nameLabel.stringValue = project.label
        pathLabel.stringValue = abbreviatePath(project.path)
        toolTip = "在 Cursor 中重新打开\n\(project.path)"
    }

    override func mouseDown(with event: NSEvent) { onClick?() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    private func abbreviatePath(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }
}

// MARK: - Shared meta

private func metaLine(_ project: CursorProject) -> String {
    let last: String
    if let at = project.lastActivityAt {
        last = RelativeTime.format(at)
    } else {
        last = "无"
    }
    return "会话 \(project.sessionCount)  ·  最近 \(last)"
}
