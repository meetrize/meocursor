import AppKit
import Foundation

enum ProjectWallLayoutEngine {
    static let boardNarrowBreakpoint: CGFloat = 380

    struct HeaderFrame: Equatable {
        var title: String
        var frame: CGRect
    }

    struct ItemFrame: Equatable {
        var projectID: String
        var frame: CGRect
    }

    struct Result: Equatable {
        var documentSize: CGSize
        var headers: [HeaderFrame]
        var items: [ItemFrame]
        /// Board column titles drawn as headers; empty for non-board / flat modes.
        var usesBoardColumns: Bool
    }

    static func sort(_ projects: [CursorProject]) -> [CursorProject] {
        projects.sorted { a, b in
            let ra = activityRank(a.activity)
            let rb = activityRank(b.activity)
            if ra != rb { return ra < rb }
            let ta = a.lastActivityAt ?? .distantPast
            let tb = b.lastActivityAt ?? .distantPast
            if ta != tb { return ta > tb }
            return a.label.localizedCaseInsensitiveCompare(b.label) == .orderedAscending
        }
    }

    static func layout(
        projects: [CursorProject],
        width: CGFloat,
        mode: ProjectWallLayout,
        density: ProjectWallDensity,
        edgeInset: CGFloat? = nil
    ) -> Result {
        let sorted = sort(projects)
        let w = max(width, 1)
        switch mode {
        case .list:
            return layoutList(sorted, width: w, density: density, edgeInset: edgeInset)
        case .cards:
            return layoutCards(sorted, width: w, density: density, edgeInset: edgeInset)
        case .icons:
            return layoutIcons(sorted, width: w, density: density, edgeInset: edgeInset)
        case .board:
            if w < boardNarrowBreakpoint {
                return layoutBoardGrouped(sorted, width: w, density: density)
            }
            return layoutBoardColumns(sorted, width: w, density: density)
        }
    }

    /// Layout historical rows in the same grid as open projects, preserving caller order.
    static func layoutHistorical(
        ids: [String],
        width: CGFloat,
        mode: ProjectWallLayout,
        density: ProjectWallDensity,
        edgeInset: CGFloat? = nil
    ) -> Result {
        let stubs = ids.map {
            CursorProject(
                id: $0,
                label: $0,
                activity: .idle,
                openHostRoles: [],
                sessionCount: 0,
                lastActivityAt: nil
            )
        }
        let w = max(width, 1)
        switch mode {
        case .cards:
            return layoutCards(stubs, width: w, density: density, edgeInset: edgeInset)
        case .icons:
            return layoutIcons(stubs, width: w, density: density, edgeInset: edgeInset)
        case .list, .board:
            return layoutList(stubs, width: w, density: density, edgeInset: edgeInset)
        }
    }

    // MARK: - List

    private static func layoutList(
        _ projects: [CursorProject],
        width: CGFloat,
        density: ProjectWallDensity,
        edgeInset: CGFloat? = nil
    ) -> Result {
        let strip = width < 120
        let inset: CGFloat = edgeInset ?? (strip ? 2 : 12)
        let gap = strip ? 2 : density.listGap
        let rowH = strip ? min(density.listRowHeight, 36) : density.listRowHeight
        var y: CGFloat = strip ? 4 : 8
        var items: [ItemFrame] = []
        for p in projects {
            items.append(ItemFrame(
                projectID: p.id,
                frame: CGRect(x: inset, y: y, width: max(0, width - inset * 2), height: rowH)
            ))
            y += rowH + gap
        }
        return Result(
            documentSize: CGSize(width: width, height: max(y + 8, 1)),
            headers: [],
            items: items,
            usesBoardColumns: false
        )
    }

    // MARK: - Cards (adaptive columns)

    private static func layoutCards(
        _ projects: [CursorProject],
        width: CGFloat,
        density: ProjectWallDensity,
        edgeInset: CGFloat? = nil
    ) -> Result {
        let inset: CGFloat = edgeInset ?? 12
        let gap = density.gridGap
        let minCard = density.minCardWidth
        let cardH = density.cardHeight
        let inner = max(0, width - inset * 2)
        let columns = max(1, Int(floor(inner / (minCard + gap))))
        let cardW = columns == 1
            ? inner
            : (inner - CGFloat(columns - 1) * gap) / CGFloat(columns)

        var items: [ItemFrame] = []
        for (index, p) in projects.enumerated() {
            let col = index % columns
            let row = index / columns
            let x = inset + CGFloat(col) * (cardW + gap)
            let y = 8 + CGFloat(row) * (cardH + gap)
            items.append(ItemFrame(
                projectID: p.id,
                frame: CGRect(x: x, y: y, width: cardW, height: cardH)
            ))
        }
        let rows = projects.isEmpty ? 0 : (projects.count + columns - 1) / columns
        let height = 8 + CGFloat(rows) * cardH + CGFloat(max(0, rows - 1)) * gap + 8
        return Result(
            documentSize: CGSize(width: width, height: max(height, 1)),
            headers: [],
            items: items,
            usesBoardColumns: false
        )
    }

    // MARK: - Icons

    private static func layoutIcons(
        _ projects: [CursorProject],
        width: CGFloat,
        density: ProjectWallDensity,
        edgeInset: CGFloat? = nil
    ) -> Result {
        // Shrink inset/tile so a single-icon strip (~100pt) still fits one column.
        let strip = width < 120
        let inset: CGFloat = edgeInset ?? (strip ? 2 : 12)
        let gap = strip ? 4 : density.gridGap
        let baseTile = density.iconTileSize
        let tile = strip ? min(baseTile, max(40, width - inset * 2)) : baseTile
        let labelH: CGFloat = strip ? 0 : 18
        let cellH = tile + (strip ? 0 : 6 + labelH)
        let cellW = strip ? tile : tile + 8
        let inner = max(0, width - inset * 2)
        let columns = max(1, Int(floor(inner / max(cellW + gap, 1))))
        let strideX = columns == 1 ? inner : (inner - CGFloat(columns - 1) * gap) / CGFloat(columns)

        var items: [ItemFrame] = []
        for (index, p) in projects.enumerated() {
            let col = index % columns
            let row = index / columns
            let x = inset + CGFloat(col) * (strideX + gap) + max(0, (strideX - cellW) / 2)
            let y = (strip ? 4 : 8) + CGFloat(row) * (cellH + gap)
            items.append(ItemFrame(
                projectID: p.id,
                frame: CGRect(x: x, y: y, width: min(cellW, strideX), height: cellH)
            ))
        }
        let rows = projects.isEmpty ? 0 : (projects.count + columns - 1) / columns
        let topPad: CGFloat = strip ? 4 : 8
        let height = topPad + CGFloat(rows) * cellH + CGFloat(max(0, rows - 1)) * gap + topPad
        return Result(
            documentSize: CGSize(width: width, height: max(height, 1)),
            headers: [],
            items: items,
            usesBoardColumns: false
        )
    }

    // MARK: - Board

    private static func layoutBoardColumns(
        _ projects: [CursorProject],
        width: CGFloat,
        density: ProjectWallDensity
    ) -> Result {
        let inset: CGFloat = 8
        let colGap: CGFloat = 8
        let headerH: CGFloat = 22
        let rowH = density.boardRowHeight
        let rowGap = density.listGap

        let groups = activityGroups(projects)
        let colCount = CGFloat(max(groups.count, 1))
        let usable = max(0, width - inset * 2 - colGap * (colCount - 1))
        let dynamicColW = usable / colCount

        var headers: [HeaderFrame] = []
        var items: [ItemFrame] = []
        var maxY: CGFloat = 8

        for (col, group) in groups.enumerated() {
            let x = inset + CGFloat(col) * (dynamicColW + colGap)
            headers.append(HeaderFrame(
                title: "\(group.0) \(group.1.count)",
                frame: CGRect(x: x, y: 8, width: dynamicColW, height: headerH)
            ))
            var y = 8 + headerH + 4
            if group.1.isEmpty {
                maxY = max(maxY, y + 24)
                continue
            }
            for p in group.1 {
                items.append(ItemFrame(
                    projectID: p.id,
                    frame: CGRect(x: x, y: y, width: dynamicColW, height: rowH)
                ))
                y += rowH + rowGap
            }
            maxY = max(maxY, y)
        }

        return Result(
            documentSize: CGSize(width: width, height: max(maxY + 8, 1)),
            headers: headers,
            items: items,
            usesBoardColumns: true
        )
    }

    private static func layoutBoardGrouped(
        _ projects: [CursorProject],
        width: CGFloat,
        density: ProjectWallDensity
    ) -> Result {
        let inset: CGFloat = 12
        let headerH: CGFloat = 22
        let rowH = density.boardRowHeight
        let gap = density.listGap
        let groups = activityGroups(projects)

        var headers: [HeaderFrame] = []
        var items: [ItemFrame] = []
        var y: CGFloat = 8

        for group in groups {
            guard !group.1.isEmpty else { continue }
            headers.append(HeaderFrame(
                title: "\(group.0) \(group.1.count)",
                frame: CGRect(x: inset, y: y, width: max(0, width - inset * 2), height: headerH)
            ))
            y += headerH + 4
            for p in group.1 {
                items.append(ItemFrame(
                    projectID: p.id,
                    frame: CGRect(x: inset, y: y, width: max(0, width - inset * 2), height: rowH)
                ))
                y += rowH + gap
            }
            y += 6
        }

        return Result(
            documentSize: CGSize(width: width, height: max(y + 8, 1)),
            headers: headers,
            items: items,
            usesBoardColumns: false
        )
    }

    private static func activityRank(_ activity: ProjectActivity) -> Int {
        switch activity {
        case .alert: return 0
        case .busy: return 1
        case .stale: return 2
        case .idle: return 3
        }
    }

    /// Keep 忙碌/刚停/空闲 columns; prepend 异常 only when at least one project failed.
    private static func activityGroups(_ projects: [CursorProject]) -> [(String, [CursorProject])] {
        let alerts = projects.filter(\.activity.isAlert)
        let busy = projects.filter {
            if case .busy = $0.activity { return true }
            return false
        }
        let stale = projects.filter { $0.activity == .stale }
        let idle = projects.filter { $0.activity == .idle }
        var groups: [(String, [CursorProject])] = []
        if !alerts.isEmpty {
            groups.append(("异常", alerts))
        }
        groups.append(("忙碌", busy))
        groups.append(("刚停", stale))
        groups.append(("空闲", idle))
        return groups
    }
}

extension ProjectWallDensity {
    var listRowHeight: CGFloat {
        switch self {
        case .comfortable: return 76
        case .regular: return 64
        case .compact: return 52
        }
    }

    var listGap: CGFloat {
        switch self {
        case .comfortable: return 8
        case .regular: return 6
        case .compact: return 4
        }
    }

    var boardRowHeight: CGFloat {
        switch self {
        case .comfortable: return 56
        case .regular: return 48
        case .compact: return 40
        }
    }

    var minCardWidth: CGFloat {
        switch self {
        case .comfortable: return 240
        case .regular: return 200
        case .compact: return 168
        }
    }

    var cardHeight: CGFloat {
        // Tighter height — content fills via equalSpacing inside the card.
        switch self {
        case .comfortable: return 86
        case .regular: return 76
        case .compact: return 68
        }
    }

    var gridGap: CGFloat {
        switch self {
        case .comfortable: return 10
        case .regular: return 8
        case .compact: return 6
        }
    }

    var iconTileSize: CGFloat {
        switch self {
        case .comfortable: return 96
        case .regular: return 80
        case .compact: return 64
        }
    }
}

enum ProjectNameGlyph {
    static func abbreviation(_ label: String) -> String {
        let cleaned = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = cleaned.first else { return "?" }
        if first.isASCII {
            let alnum = cleaned.filter { $0.isLetter || $0.isNumber }
            if alnum.count >= 2 {
                return String(alnum.prefix(2)).uppercased()
            }
            return String(first).uppercased()
        }
        return String(first)
    }
}
