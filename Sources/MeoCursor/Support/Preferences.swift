import Foundation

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

    private enum Keys {
        static let showClosed = "meocursor.showClosedProjectSessions"
        static let projectsRatio = "meocursor.projectsColumnRatio"
    }
}
