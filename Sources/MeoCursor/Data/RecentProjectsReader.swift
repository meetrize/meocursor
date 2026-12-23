import Foundation
import SQLite3

/// Reads Cursor's `history.recentlyOpenedPathsList` (VS Code–style recent folders).
enum RecentProjectsReader {
    private static let historyKey = "history.recentlyOpenedPathsList"

    static var stateDBURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Cursor/User/globalStorage/state.vscdb")
    }

    /// Folder workspaces from Cursor history, newest first. Excludes currently open labels
    /// (matched by last path component) and missing / non-directory paths.
    static func historicalProjects(
        excludingOpenLabels openLabels: Set<String>,
        limit: Int = MCConfig.maxHistoricalProjects
    ) -> [HistoricalProject] {
        let folders = readRecentFolderPaths()
        guard !folders.isEmpty else { return [] }

        let openLower = Set(openLabels.map { $0.lowercased() })
        var seenPaths = Set<String>()
        var result: [HistoricalProject] = []

        for path in folders {
            if result.count >= limit { break }
            let standardized = (path as NSString).standardizingPath
            guard seenPaths.insert(standardized).inserted else { continue }

            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: standardized, isDirectory: &isDir),
                  isDir.boolValue
            else { continue }

            // Skip app bundles mistaken as folders in history.
            if standardized.hasSuffix(".app") { continue }

            let label = URL(fileURLWithPath: standardized).lastPathComponent
            guard !label.isEmpty else { continue }
            if openLower.contains(label.lowercased()) { continue }
            // User removed from MeoCursor list only — never deletes disk files.
            if Preferences.isHistoricalHidden(standardized) { continue }

            result.append(HistoricalProject(label: label, path: standardized))
        }
        return result
    }

    /// All recent folder paths from Cursor history (may include currently open workspaces).
    static func allRecentFolderPaths() -> [String] {
        readRecentFolderPaths()
    }

    // MARK: - SQLite

    private static func readRecentFolderPaths() -> [String] {
        let path = stateDBURL.path
        guard FileManager.default.fileExists(atPath: path) else { return [] }

        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            return []
        }
        defer { sqlite3_close(db) }

        let sql = "SELECT value FROM ItemTable WHERE key = ? LIMIT 1"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return []
        }
        defer { sqlite3_finalize(stmt) }

        let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        historyKey.withCString { keyPtr in
            _ = sqlite3_bind_text(stmt, 1, keyPtr, -1, SQLITE_TRANSIENT)
        }
        guard sqlite3_step(stmt) == SQLITE_ROW,
              let cStr = sqlite3_column_text(stmt, 0)
        else { return [] }

        let raw = String(cString: cStr)
        return parseFolderPaths(fromJSON: raw)
    }

    private static func parseFolderPaths(fromJSON raw: String) -> [String] {
        guard let data = raw.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = root["entries"] as? [[String: Any]]
        else { return [] }

        var paths: [String] = []
        for entry in entries {
            if let uri = entry["folderUri"] as? String,
               let path = filePath(fromURI: uri) {
                paths.append(path)
            }
        }
        return paths
    }

    private static func filePath(fromURI uri: String) -> String? {
        guard let url = URL(string: uri), url.isFileURL else { return nil }
        let path = url.path
        return path.isEmpty ? nil : path
    }
}
