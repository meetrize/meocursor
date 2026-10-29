import Foundation

enum ProjectWallLayout: String, CaseIterable {
    case list
    case cards
    case icons
    case board

    var title: String {
        switch self {
        case .list: return "列表"
        case .cards: return "卡片"
        case .icons: return "图标"
        case .board: return "看板"
        }
    }
}

enum ProjectWallDensity: String, CaseIterable {
    case comfortable
    case regular
    case compact

    var title: String {
        switch self {
        case .comfortable: return "舒适"
        case .regular: return "标准"
        case .compact: return "紧凑"
        }
    }
}

enum Preferences {
    private static let defaults = UserDefaults.standard

    /// Unopened projects' sessions still appear in Activity Feed (weak style).
    static var showClosedProjectSessions: Bool {
        get {
            if defaults.object(forKey: Keys.showClosed) == nil { return true }
            return defaults.bool(forKey: Keys.showClosed)
        }
        set { defaults.set(newValue, forKey: Keys.showClosed) }
    }

    /// Left projects column width ratio (0…1).
    static var projectsColumnRatio: CGFloat {
        get {
            let v = defaults.double(forKey: Keys.projectsRatio)
            return v > 0.2 && v < 0.8 ? CGFloat(v) : 0.42
        }
        set { defaults.set(Double(newValue), forKey: Keys.projectsRatio) }
    }

    /// After switching to a Cursor window, click + ⌘L to focus the AI input.
    static var focusAIInputAfterSwitch: Bool {
        get {
            if defaults.object(forKey: Keys.focusAIInput) == nil { return true }
            return defaults.bool(forKey: Keys.focusAIInput)
        }
        set { defaults.set(newValue, forKey: Keys.focusAIInput) }
    }

    static var projectWallLayout: ProjectWallLayout {
        get {
            if let raw = defaults.string(forKey: Keys.wallLayout),
               let value = ProjectWallLayout(rawValue: raw) {
                return value
            }
            return .list
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.wallLayout) }
    }

    static var projectWallDensity: ProjectWallDensity {
        get {
            if let raw = defaults.string(forKey: Keys.wallDensity),
               let value = ProjectWallDensity(rawValue: raw) {
                return value
            }
            return .regular
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.wallDensity) }
    }

    private enum Keys {
        static let showClosed = "meocursor.showClosedProjectSessions"
        static let projectsRatio = "meocursor.projectsColumnRatio"
        static let focusAIInput = "meocursor.focusAIInputAfterSwitch"
        static let wallLayout = "meocursor.projectWallLayout"
        static let wallDensity = "meocursor.projectWallDensity"
    }
}
