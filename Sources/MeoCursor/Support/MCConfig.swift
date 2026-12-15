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
    /// Quiet open turn after a **user** message (waiting for first assistant tokens)
    /// stays Busy this long.
    static let openTurnSoftWindow: TimeInterval = 180
    /// Complete `assistant` JSONL lines (no incomplete trailer) only count as soft-quiet
    /// after the file has been quiet this long. Streaming replies write many complete
    /// assistant rows; without this grace, a just-opened MeoCursor sees Idle mid-chat.
    /// Soft-quiet ≠ `turn_ended` — Fusion may still mark Busy via agent-exec support.
    static let assistantSoftEndGrace: TimeInterval = 25
    /// Soft-quiet **assistant** tail + `agent-exec` → Busy this long (tool / think gaps).
    /// `agent-exec` alone is NEVER Busy.
    static let agentExecSupportWindow: TimeInterval = 10 * 60
    /// Last complete line is **user** (model still answering) + `agent-exec` → Busy this long.
    /// Long Agent turns often append nothing until the first assistant chunk / tool flush.
    static let userAwaitExecWindow: TimeInterval = 45 * 60
    /// `agent-tools` writes within this window can sustain Busy during tool runs.
    /// Terminals are handled separately via running-command detection (not mere mtime).
    static let sideActivityWindow: TimeInterval = 60
    /// Terminal still looks running (see `terminalLooksRunning`) and file mtime is within
    /// this window → Busy. Long-idle background servers stop counting once mtime goes cold.
    static let terminalRunningWindow: TimeInterval = 30
    /// Even with `status: running`, ignore terminals whose `started_at` is older than this
    /// unless the file is still being written (`terminalRunningWindow`). Prevents forever-Busy
    /// from background `npm start` / watchers after the chat ended.
    static let terminalFreshStartWindow: TimeInterval = 120
    /// AgentStores wal **size growth** window (mtime alone is useless: `sync.lock` heartbeats forever).
    static let agentStoreActivityWindow: TimeInterval = 20
    /// Minimum wal byte growth between scans to count as AgentStore activity.
    static let agentStoreMinGrowthBytes: Int64 = 2048
    /// Parentless `agent-transcripts/<uuid>/` (no `<uuid>.jsonl` yet) stays Busy this long.
    static let parentlessSessionWindow: TimeInterval = 180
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
    /// After MeoCursor continuously observes a `turn_ended` error **with no recovery
    /// activity** for this long, the card becomes `.alert`. Brief `deadline_exceeded`
    /// / account-switch blips that resume within this window stay Idle (not「异常」).
    /// Uses scan-loop observation time — not transcript file mtime age.
    static let alertConfirmDelay: TimeInterval = 10
    /// After a project lands on `.alert`, wait this long then auto-send「继续」.
    static let autoContinueOnErrorDelay: TimeInterval = 10
    /// After sending「继续」, wait this long then re-check; if still alerting, retry.
    static let autoContinueVerifyDelay: TimeInterval = 8
    /// Max send attempts per error fingerprint (Connection failed may need a few tries).
    static let autoContinueMaxAttempts = 4
    static let autoContinuePrompt = "继续"

    // MARK: - Composer / state.vscdb (Cursor 3.30+ primary Busy signal)

    /// `composerData` stays Busy only while checkpoint/lastUpdated is this fresh.
    /// `unfinishedRunAt` often lingers after a turn — never key Busy off its age alone.
    static let composerActiveWindow: TimeInterval = 55
    /// Keep Busy briefly after the last composer heartbeat to avoid flicker.
    static let composerHangover: TimeInterval = 3
    /// Ignore tool bubbles whose `createdAt` is older than this (stale "loading").
    static let composerLoadingMaxAge: TimeInterval = 90

    static var projectsRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".cursor/projects")
    }

    /// Per-agent local stores (session UUID folders). Not under `projectsRoot`.
    static var agentStoresRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(
                "Library/Application Support/Cursor/AgentStores/cursor_agent_stores",
                isDirectory: true
            )
    }

    /// Cursor global state DB (`composerData` / `composerHeaders` / workspace metadata).
    static var globalStateDB: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(
                "Library/Application Support/Cursor/User/globalStorage/state.vscdb"
            )
    }

    /// Per-workspace folders used when `composerHeaders.workspaceId` has no ItemTable hit.
    static var workspaceStorageRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(
                "Library/Application Support/Cursor/User/workspaceStorage",
                isDirectory: true
            )
    }

    /// Env keys we may read from extension-host. Never log other argv/env.
    static let workspaceLabelKey = "CURSOR_WORKSPACE_LABEL"
    static let extensionHostRoleKey = "CURSOR_EXTENSION_HOST_ROLE"
}
