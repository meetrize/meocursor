import Foundation

enum MCConfig {
    static let refreshInterval: TimeInterval = 1.0
    /// Size/mtime delta considered "hot" growth while the scan pump is healthy (~1Hz).
    static let growingWindow: TimeInterval = 3.0
    /// If the previous sample is older than this, any size/mtime advance is trusted even when
    /// mtime age already exceeds `growingWindow` (covers App Nap / lid-sleep scan gaps).
    static let catchUpSampleGap: TimeInterval = 2.5
    /// After turn_ended, keep STALE this long.
    static let staleWindow: TimeInterval = 8.0
    /// Quiet open turn (last jsonl ≠ turn_ended, no growth / tools / incomplete trailer)
    /// stays Busy this long. Longer tool runs are covered by `sideActivityWindow` + growth.
    static let openTurnSoftWindow: TimeInterval = 180
    /// `agent-tools` / `terminals` writes within this window keep the project Busy
    /// (earlier than transcript flush; sustains Busy during long shell/tools).
    static let sideActivityWindow: TimeInterval = 25
    /// Sessions older than this are ignored for project Busy fusion (abandoned chats).
    static let activeTurnWindow: TimeInterval = 45 * 60
    static let feedLimit = 30
    static let maxSessionsPerProject = 50
    /// Max closed workspaces shown under「历史项目」.
    static let maxHistoricalProjects = 16
    static let tailReadBytes = 8 * 1024
    /// Tail window for extracting latest prompt / answer previews.
    static let previewReadBytes = 96 * 1024
    static let promptAbbrevLimit = 48
    static let answerAbbrevLimit = 64
    static let tooltipMaxChars = 1800
    /// Max time to wait for Skill JSON after sending an evolution meta-prompt.
    static let evolutionWaitTimeout: TimeInterval = 10 * 60

    static var projectsRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".cursor/projects")
    }

    /// Env keys we may read from extension-host. Never log other argv/env.
    static let workspaceLabelKey = "CURSOR_WORKSPACE_LABEL"
    static let extensionHostRoleKey = "CURSOR_EXTENSION_HOST_ROLE"
}
