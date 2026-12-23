import AppKit
import Foundation

enum ProjectWallLayoutEngine {
    struct ItemFrame: Equatable {
        var projectID: String
        var frame: CGRect
    }

    struct Result: Equatable {
        var documentSize: CGSize
        var items: [ItemFrame]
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
        case .list:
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
            items: items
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
            items: items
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
            items: items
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
}

extension ProjectWallDensity {
    var listRowHeight: CGFloat {
        switch self {
        case .comfortable: return 76
        case .regular: return 64
        case .compact: return 36
        }
    }

    var listGap: CGFloat {
        switch self {
        case .comfortable: return 8
        case .regular: return 6
        case .compact: return 4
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
        // Room for status + scm action row.
        switch self {
        case .comfortable: return 92
        case .regular: return 82
        case .compact: return 72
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
