import Foundation

enum ProjectActivity: Equatable {
    case busy(reason: BusyReason)
    /// Latest agent turn ended with `status: error` (Connection failed / timeout / …).
    case alert(message: String)
    case stale
    case idle

    var isBusy: Bool {
        if case .busy = self { return true }
        return false
    }

    var isAlert: Bool {
        if case .alert = self { return true }
        return false
    }

    var shortLabel: String {
        switch self {
        case .busy: return "忙碌"
        case .alert: return "异常"
        case .stale: return "刚停"
        case .idle: return "空闲"
        }
    }

    /// Full error text when `.alert`, else nil.
    var alertMessage: String? {
        if case .alert(let message) = self { return message }
        return nil
    }
}

enum BusyReason: Equatable {
    case agentExec
    case transcriptGrowing
    /// `state.vscdb` composerData (Cursor 3.30+ unified Agent primary signal).
    case composer
    case both
}

/// One recent commit for the wall「git」history panel.
struct GitCommitEntry: Equatable {
    var shortHash: String
    var fullHash: String
    var subject: String
    /// Author date, e.g. `2026-12-23 18:04`.
    var authoredAt: String
    /// Author instant for compact age (`1s` / `2m` / …).
    var authoredDate: Date?

    var listTitle: String { subject.isEmpty ? shortHash : subject }

    var ageAbbrev: String {
        guard let authoredDate else { return "" }
        return RelativeTime.compactAge(authoredDate)
    }

    var hoverTooltip: String {
        var lines: [String] = []
        if !subject.isEmpty { lines.append(subject) }
        if !shortHash.isEmpty { lines.append(shortHash) }
        if !authoredAt.isEmpty { lines.append(authoredAt) }
        let age = ageAbbrev
        if !age.isEmpty { lines.append(age) }
        return lines.joined(separator: "\n")
    }
}

/// Lightweight git working-tree summary for project wall cards.
struct ProjectGitSummary: Equatable {
    var branch: String
    var dirty: Bool
    var changedFileCount: Int
    var insertions: Int
    var deletions: Int
    var ahead: Int?
    var behind: Int?
    var hasConflict: Bool
    /// Recent commits (newest first) for the history panel.
    var recentCommits: [GitCommitEntry] = []
    /// GitHub commit URL prefix, e.g. `https://github.com/owner/repo/commit` (nil if not GitHub).
    var githubCommitBaseURL: String? = nil

    /// Compact fragment for card / list meta, e.g. `main · 3 文件 · +12 −4 · ↑1`.
    var cardFragment: String {
        var parts: [String] = [branch.isEmpty ? "HEAD" : branch]
        if hasConflict {
            parts.append("冲突")
        } else if dirty {
            if changedFileCount > 0 {
                parts.append("\(changedFileCount) 文件")
            }
            if insertions > 0 || deletions > 0 {
                parts.append("+\(insertions) −\(deletions)")
            } else if changedFileCount == 0 {
                parts.append("有变更")
            }
        } else {
            parts.append("干净")
        }
        if let ahead, let behind, ahead > 0 || behind > 0 {
            var sync = ""
            if ahead > 0 { sync += "↑\(ahead)" }
            if behind > 0 {
                if !sync.isEmpty { sync += " " }
                sync += "↓\(behind)"
            }
            parts.append(sync)
        } else if let ahead, ahead > 0 {
            parts.append("↑\(ahead)")
        } else if let behind, behind > 0 {
            parts.append("↓\(behind)")
        }
        return parts.joined(separator: " · ")
    }

    /// Multi-line tooltip for the card「git」badge (branch + recent history).
    var historyTooltip: String {
        var lines: [String] = [
            "分支 \(branch.isEmpty ? "HEAD" : branch)",
            cardFragment,
        ]
        if recentCommits.isEmpty {
            lines.append("最近提交：（暂无）")
        } else {
            lines.append("最近提交：")
            lines.append(contentsOf: recentCommits.map(\.listTitle))
        }
        return lines.joined(separator: "\n")
    }

    func githubCommitURL(forHash hash: String) -> URL? {
        let h = hash.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !h.isEmpty, let base = githubCommitBaseURL, !base.isEmpty else { return nil }
        return URL(string: "\(base)/\(h)")
    }
}

struct CursorProject: Identifiable, Equatable {
    var id: String
    var label: String
    var activity: ProjectActivity
    var openHostRoles: Set<String>
    var sessionCount: Int
    var lastActivityAt: Date?
    /// Nil when path unresolved or not a git repo.
    var git: ProjectGitSummary? = nil
}

/// Previously opened workspace that no longer has an open Cursor window.
struct HistoricalProject: Identifiable, Equatable {
    /// Stable id = absolute folder path.
    var id: String { path }
    var label: String
    var path: String
}

enum TurnStatus: Equatable {
    case streaming
    case ended
    case idleUnknown

    var shortLabel: String {
        switch self {
        case .streaming: return "进行中"
        case .ended: return "已结束"
        case .idleUnknown: return "空闲"
        }
    }
}

struct TranscriptSession: Identifiable, Equatable {
    var id: String
    var projectLabel: String
    var projectSlug: String
    var fileURL: URL
    var byteSize: Int64
    var modifiedAt: Date
    var turnStatus: TurnStatus
    var endedStatus: String?
    /// Error payload from last `turn_ended` when `endedStatus == "error"`.
    var endedError: String? = nil
    /// Top-level kind of the last complete jsonl line: `user` / `assistant` / `turn_ended` / …
    var lastLineKind: String = ""
    /// True when the owning workspace is not among currently open Cursor projects.
    var projectCurrentlyOpen: Bool
    /// Latest user prompt (full, cleaned). Empty if unavailable.
    var lastPrompt: String = ""
    /// Latest assistant text answer (full, cleaned). Empty if unavailable.
    var lastAnswer: String = ""

    var endedWithError: Bool {
        endedStatus?.caseInsensitiveCompare("error") == .orderedSame
    }
}

struct PortalKPI: Equatable {
    var projectCount: Int
    var busyCount: Int
    var staleCount: Int
    var sessionCount: Int
    var refreshInterval: TimeInterval
    var liveOK: Bool
}

enum CursorPresence: Equatable {
    case notRunning
    case runningNoWorkspace
    case running(projects: Int)
}

struct PortalSnapshot: Equatable {
    var projects: [CursorProject]
    /// Closed workspaces from Cursor recent history, newest first.
    var historicalProjects: [HistoricalProject]
    var feed: [TranscriptSession]
    var kpi: PortalKPI
    var presence: CursorPresence
    var lastScanAt: Date
    var errorMessage: String?
    var filteredProjectID: String?
    /// Last project chosen for sending prompts (survives clearing the feed filter).
    var promptTargetProjectID: String?

    static func empty(now: Date, error: String? = nil) -> PortalSnapshot {
        PortalSnapshot(
            projects: [],
            historicalProjects: [],
            feed: [],
            kpi: PortalKPI(
                projectCount: 0,
                busyCount: 0,
                staleCount: 0,
                sessionCount: 0,
                refreshInterval: MCConfig.refreshInterval,
                liveOK: error == nil
            ),
            presence: .notRunning,
            lastScanAt: now,
            errorMessage: error,
            filteredProjectID: nil,
            promptTargetProjectID: nil
        )
    }
}

struct WorkspaceProcessSnapshot: Equatable {
    /// label → roles (user / retrieval / agent-exec / …)
    var rolesByLabel: [String: Set<String>]
    var cursorProcessDetected: Bool
}

struct FileSample: Equatable {
    var size: Int64
    var mtime: Date
    var sampledAt: Date
    /// Byte size when we last observed a stable `turn_ended` as the last complete line.
    /// If the file grows past this while the last *complete* line is still `turn_ended`
    /// (next JSON line still buffering), treat as Busy.
    var sizeAtTurnEnded: Int64?
}

struct TranscriptIndexSnapshot: Equatable {
    var sessions: [TranscriptSession]
    /// project label → sessions belonging to that project (by display label)
    var sessionsByLabel: [String: [TranscriptSession]]
    var growingLabels: Set<String>
    var scanError: String?
}
