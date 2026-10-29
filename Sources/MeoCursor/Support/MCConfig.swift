import Foundation

enum MCConfig {
    static let refreshInterval: TimeInterval = 1.0
    /// Size/mtime delta considered "just grew".
    static let growingWindow: TimeInterval = 3.0
    /// After turn_ended, keep STALE this long.
    static let staleWindow: TimeInterval = 8.0
    /// Turn still open (last jsonl line ≠ turn_ended) → BUSY while mtime within this.
    /// Agents often pause >3s between tool writes; 3s was missing most of a live turn.
    static let activeTurnWindow: TimeInterval = 120.0
    static let feedLimit = 30
    static let maxSessionsPerProject = 50
    static let tailReadBytes = 8 * 1024
    /// Tail window for extracting latest prompt / answer previews.
    static let previewReadBytes = 96 * 1024
    static let promptAbbrevLimit = 48
    static let answerAbbrevLimit = 64
    static let tooltipMaxChars = 1800

    static var projectsRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".cursor/projects")
    }

    /// Env keys we may read from extension-host. Never log other argv/env.
    static let workspaceLabelKey = "CURSOR_WORKSPACE_LABEL"
    static let extensionHostRoleKey = "CURSOR_EXTENSION_HOST_ROLE"
}
