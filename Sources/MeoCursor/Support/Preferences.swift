import AppKit
import Foundation

enum ProjectWallLayout: String, CaseIterable {
    case list
    case cards
    case icons

    var title: String {
        switch self {
        case .list: return "列表"
        case .cards: return "卡片"
        case .icons: return "图标"
        }
    }

    /// SF Symbol for compact chrome (narrow window).
    var symbolName: String {
        switch self {
        case .list: return "list.bullet"
        case .cards: return "rectangle.grid.2x2"
        case .icons: return "square.grid.3x3"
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

    /// SF Symbol for chrome density control.
    var symbolName: String {
        switch self {
        case .comfortable: return "arrow.up.and.down.square"
        case .regular: return "square"
        case .compact: return "arrow.down.right.and.arrow.up.left"
        }
    }
}

enum DisplayMode: String {
    case portal
    case toolbar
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

    /// When a chat ends with `status: error`, wait then auto-send「继续」into that IDE.
    /// Default off — enable only while developing / debugging Connection-failed recovery.
    static var autoContinueOnError: Bool {
        get {
            if defaults.object(forKey: Keys.autoContinueOnError) == nil { return false }
            return defaults.bool(forKey: Keys.autoContinueOnError)
        }
        set { defaults.set(newValue, forKey: Keys.autoContinueOnError) }
    }

    static var projectWallLayout: ProjectWallLayout {
        get {
            guard let raw = defaults.string(forKey: Keys.wallLayout) else { return .list }
            // Legacy「看板」removed — fall back to list.
            if raw == "board" { return .list }
            return ProjectWallLayout(rawValue: raw) ?? .list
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

    /// Clicking an evolution suggestion also sends it to Cursor.
    static var evolutionAutoSend: Bool {
        get { defaults.bool(forKey: Keys.evolutionAutoSend) }
        set { defaults.set(newValue, forKey: Keys.evolutionAutoSend) }
    }

    /// 「刷新」时是否自动发送元提示词（默认否，仅填入）。
    static var evolutionRefreshAutoSend: Bool {
        get { defaults.bool(forKey: Keys.evolutionRefreshAutoSend) }
        set { defaults.set(newValue, forKey: Keys.evolutionRefreshAutoSend) }
    }

    /// Height of the AI self-evolution panel (points).
    static var evolutionPanelHeight: CGFloat {
        get {
            let v = defaults.double(forKey: Keys.evolutionPanelHeight)
            return v >= 120 && v <= 520 ? CGFloat(v) : 220
        }
        set { defaults.set(Double(min(max(newValue, 120), 520)), forKey: Keys.evolutionPanelHeight) }
    }

    /// Height of the bottom prompt composer (points).
    static var composerPanelHeight: CGFloat {
        get {
            let v = defaults.double(forKey: Keys.composerPanelHeight)
            return v >= 72 && v <= 360 ? CGFloat(v) : 96
        }
        set { defaults.set(Double(min(max(newValue, 72), 360)), forKey: Keys.composerPanelHeight) }
    }

    /// Share of evolution list area for「固定提问」scroll (0.2…0.8); rest is「回答拆解」.
    static var evolutionFixedSectionRatio: CGFloat {
        get {
            let v = defaults.double(forKey: Keys.evolutionFixedSectionRatio)
            return v >= 0.12 && v <= 0.8 ? CGFloat(v) : 0.22
        }
        set { defaults.set(Double(min(max(newValue, 0.12), 0.8)), forKey: Keys.evolutionFixedSectionRatio) }
    }

    /// Keep the main portal window above other apps (floating level).
    static var windowPinnedOnTop: Bool {
        get { defaults.bool(forKey: Keys.windowPinnedOnTop) }
        set { defaults.set(newValue, forKey: Keys.windowPinnedOnTop) }
    }

    /// Global hotkey that toggles MeoCursor window visibility. Default ⌘⌥1.
    static var toggleWindowHotkey: KeyChord {
        get {
            if let dict = defaults.dictionary(forKey: Keys.toggleWindowHotkey),
               let chord = KeyChord(dictionary: dict),
               chord.isUsableGlobalHotkey
            {
                return chord
            }
            return .defaultToggleWindow
        }
        set {
            defaults.set(newValue.dictionary, forKey: Keys.toggleWindowHotkey)
            NotificationCenter.default.post(name: .meoHotkeyPrefsChanged, object: nil)
        }
    }

    /// Show the right column (activity / evolution / composer). Default on.
    static var activityPanelVisible: Bool {
        get {
            if defaults.object(forKey: Keys.activityPanelVisible) == nil { return true }
            return defaults.bool(forKey: Keys.activityPanelVisible)
        }
        set { defaults.set(newValue, forKey: Keys.activityPanelVisible) }
    }

    /// Portal full window vs compact horizontal toolbar HUD.
    static var displayMode: DisplayMode {
        get {
            if let raw = defaults.string(forKey: Keys.displayMode),
               let value = DisplayMode(rawValue: raw) {
                return value
            }
            return .portal
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.displayMode) }
    }

    /// Toolbar-mode window alpha 0.5 when true (Portal always forces 1.0).
    static var toolbarTransparent: Bool {
        get { defaults.bool(forKey: Keys.toolbarTransparent) }
        set { defaults.set(newValue, forKey: Keys.toolbarTransparent) }
    }

    /// Last toolbar window frame (screen coordinates). Nil until first toolbar session.
    static var toolbarFrame: NSRect? {
        get {
            guard let raw = defaults.string(forKey: Keys.toolbarFrame), !raw.isEmpty else { return nil }
            let rect = NSRectFromString(raw)
            return rect.width > 0 && rect.height > 0 ? rect : nil
        }
        set {
            if let newValue {
                defaults.set(NSStringFromRect(newValue), forKey: Keys.toolbarFrame)
            } else {
                defaults.removeObject(forKey: Keys.toolbarFrame)
            }
        }
    }

    // MARK: - Remote / Bridge

    static var remoteEnabled: Bool {
        get { defaults.bool(forKey: Keys.remoteEnabled) }
        set { defaults.set(newValue, forKey: Keys.remoteEnabled) }
    }

    /// HTTP(S) base, e.g. `http://127.0.0.1:8787` or `https://relay.example.com`
    static var relayBaseURL: String {
        get {
            let v = defaults.string(forKey: Keys.relayBaseURL)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let v, !v.isEmpty { return v.trimmingCharacters(in: CharacterSet(charactersIn: "/")) }
            return "http://117.72.44.160:8787"
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            defaults.set(trimmed, forKey: Keys.relayBaseURL)
        }
    }

    /// Upload prompt/answer previews (L1). Default on.
    static var remoteSyncTranscriptBody: Bool {
        get {
            if defaults.object(forKey: Keys.remoteSyncBody) == nil { return true }
            return defaults.bool(forKey: Keys.remoteSyncBody)
        }
        set { defaults.set(newValue, forKey: Keys.remoteSyncBody) }
    }

    static var remoteMaxPreviewChars: Int {
        get {
            let v = defaults.integer(forKey: Keys.remoteMaxPreview)
            return v > 0 ? min(v, 8000) : 2000
        }
        set { defaults.set(min(max(newValue, 200), 8000), forKey: Keys.remoteMaxPreview) }
    }

    /// Run `caffeinate` while Bridge is online.
    static var remotePreventSleep: Bool {
        get {
            if defaults.object(forKey: Keys.remotePreventSleep) == nil { return true }
            return defaults.bool(forKey: Keys.remotePreventSleep)
        }
        set { defaults.set(newValue, forKey: Keys.remotePreventSleep) }
    }

    /// Allow remote file list/read. Default on.
    static var remoteAllowFSBrowse: Bool {
        get {
            if defaults.object(forKey: Keys.remoteAllowFSBrowse) == nil { return true }
            return defaults.bool(forKey: Keys.remoteAllowFSBrowse)
        }
        set { defaults.set(newValue, forKey: Keys.remoteAllowFSBrowse) }
    }

    /// Allow remote git status/diff. Default on.
    static var remoteAllowGitStatus: Bool {
        get {
            if defaults.object(forKey: Keys.remoteAllowGitStatus) == nil { return true }
            return defaults.bool(forKey: Keys.remoteAllowGitStatus)
        }
        set { defaults.set(newValue, forKey: Keys.remoteAllowGitStatus) }
    }

    /// Allow remote git commit (Cursor SCM / local). Default OFF.
    static var remoteAllowGitCommit: Bool {
        get { defaults.bool(forKey: Keys.remoteAllowGitCommit) }
        set { defaults.set(newValue, forKey: Keys.remoteAllowGitCommit) }
    }

    /// Max bytes for remote file preview.
    static var remoteFSMaxFileBytes: Int {
        get {
            let v = defaults.integer(forKey: Keys.remoteFSMaxFileBytes)
            return v > 0 ? min(v, 1_048_576) : 262_144
        }
        set { defaults.set(min(max(newValue, 16_384), 1_048_576), forKey: Keys.remoteFSMaxFileBytes) }
    }

    /// Collapse the「历史项目」section on the project wall (header stays; list hidden).
    static var historicalProjectsCollapsed: Bool {
        get { defaults.bool(forKey: Keys.historicalProjectsCollapsed) }
        set { defaults.set(newValue, forKey: Keys.historicalProjectsCollapsed) }
    }

    /// Historical projects the user removed from MeoCursor's list (disk untouched).
    static func isHistoricalHidden(_ path: String) -> Bool {
        let key = standardizedHistoricalPath(path)
        guard !key.isEmpty else { return false }
        return hiddenHistoricalPathSet().contains(key)
    }

    static func hideHistoricalProject(_ path: String) {
        let key = standardizedHistoricalPath(path)
        guard !key.isEmpty else { return }
        var set = hiddenHistoricalPathSet()
        guard set.insert(key).inserted else { return }
        defaults.set(Array(set).sorted(), forKey: Keys.hiddenHistoricalPaths)
        NotificationCenter.default.post(name: .meoHiddenHistoricalChanged, object: key)
    }

    static func unhideHistoricalProject(_ path: String) {
        let key = standardizedHistoricalPath(path)
        guard !key.isEmpty else { return }
        var set = hiddenHistoricalPathSet()
        guard set.remove(key) != nil else { return }
        if set.isEmpty {
            defaults.removeObject(forKey: Keys.hiddenHistoricalPaths)
        } else {
            defaults.set(Array(set).sorted(), forKey: Keys.hiddenHistoricalPaths)
        }
        NotificationCenter.default.post(name: .meoHiddenHistoricalChanged, object: key)
    }

    private static func hiddenHistoricalPathSet() -> Set<String> {
        let raw = defaults.stringArray(forKey: Keys.hiddenHistoricalPaths) ?? []
        return Set(raw.map(standardizedHistoricalPath).filter { !$0.isEmpty })
    }

    private static func standardizedHistoricalPath(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return (trimmed as NSString).standardizingPath
    }

    /// Local project notes keyed by project id (open label or historical path).
    static func projectNote(for projectId: String) -> String? {
        let id = projectId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return nil }
        let map = defaults.dictionary(forKey: Keys.projectNotes) as? [String: String] ?? [:]
        let note = map[id]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return note.isEmpty ? nil : note
    }

    static func setProjectNote(_ note: String?, for projectId: String) {
        let id = projectId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return }
        var map = defaults.dictionary(forKey: Keys.projectNotes) as? [String: String] ?? [:]
        let trimmed = note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            map.removeValue(forKey: id)
        } else {
            map[id] = trimmed
        }
        if map.isEmpty {
            defaults.removeObject(forKey: Keys.projectNotes)
        } else {
            defaults.set(map, forKey: Keys.projectNotes)
        }
        NotificationCenter.default.post(name: .meoProjectNotesChanged, object: id)
    }

    /// Display title: `label · note` when a note exists.
    static func projectDisplayTitle(label: String, projectId: String) -> String {
        if let note = projectNote(for: projectId) {
            return "\(label) · \(note)"
        }
        return label
    }

    private enum Keys {
        static let showClosed = "meocursor.showClosedProjectSessions"
        static let projectsRatio = "meocursor.projectsColumnRatio"
        static let focusAIInput = "meocursor.focusAIInputAfterSwitch"
        static let autoContinueOnError = "meocursor.autoContinueOnError"
        static let wallLayout = "meocursor.projectWallLayout"
        static let wallDensity = "meocursor.projectWallDensity"
        static let evolutionAutoSend = "meocursor.evolutionAutoSend"
        static let evolutionRefreshAutoSend = "meocursor.evolutionRefreshAutoSend"
        static let evolutionPanelHeight = "meocursor.evolutionPanelHeight"
        static let composerPanelHeight = "meocursor.composerPanelHeight"
        static let evolutionFixedSectionRatio = "meocursor.evolutionFixedSectionRatio"
        static let windowPinnedOnTop = "meocursor.windowPinnedOnTop"
        static let toggleWindowHotkey = "meocursor.toggleWindowHotkey"
        static let activityPanelVisible = "meocursor.activityPanelVisible"
        static let displayMode = "meocursor.displayMode"
        static let toolbarTransparent = "meocursor.toolbarTransparent"
        static let toolbarFrame = "meocursor.toolbarFrame"
        static let remoteEnabled = "meocursor.remoteEnabled"
        static let relayBaseURL = "meocursor.relayBaseURL"
        static let remoteSyncBody = "meocursor.remoteSyncTranscriptBody"
        static let remoteMaxPreview = "meocursor.remoteMaxPreviewChars"
        static let remotePreventSleep = "meocursor.remotePreventSleep"
        static let remoteAllowFSBrowse = "meocursor.remoteAllowFSBrowse"
        static let remoteAllowGitStatus = "meocursor.remoteAllowGitStatus"
        static let remoteAllowGitCommit = "meocursor.remoteAllowGitCommit"
        static let remoteFSMaxFileBytes = "meocursor.remoteFSMaxFileBytes"
        static let projectNotes = "meocursor.projectNotes"
        static let hiddenHistoricalPaths = "meocursor.hiddenHistoricalPaths"
        static let historicalProjectsCollapsed = "meocursor.historicalProjectsCollapsed"
    }
}
