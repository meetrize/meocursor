import Foundation

enum BridgeSnapshotEncoder {
    static func encode(_ snap: PortalSnapshot, includeBody: Bool, maxPreviewChars: Int) -> [String: Any] {
        let presence: String
        switch snap.presence {
        case .notRunning: presence = "notRunning"
        case .runningNoWorkspace: presence = "runningNoWorkspace"
        case .running: presence = "running"
        }

        let projects: [[String: Any]] = snap.projects.map { p in
            var row: [String: Any] = [
                "id": p.id,
                "label": p.label,
                "activity": activityString(p.activity),
                "sessionCount": p.sessionCount,
            ]
            if let t = p.lastActivityAt {
                row["lastActivityAt"] = Int(t.timeIntervalSince1970)
            }
            if let msg = p.activity.alertMessage, !msg.isEmpty {
                row["alertMessage"] = msg
            }
            if case .success(let url) = ProjectPathResolver.resolveRoot(projectId: p.id, snapshot: snap) {
                row["path"] = url.path
            }
            if let note = Preferences.projectNote(for: p.id) {
                row["note"] = note
            }
            if let git = p.git {
                var g: [String: Any] = [
                    "branch": git.branch,
                    "dirty": git.dirty,
                    "changedFileCount": git.changedFileCount,
                    "insertions": git.insertions,
                    "deletions": git.deletions,
                    "hasConflict": git.hasConflict,
                    "cardFragment": git.cardFragment,
                ]
                if let ahead = git.ahead { g["ahead"] = ahead }
                if let behind = git.behind { g["behind"] = behind }
                row["git"] = g
            }
            return row
        }

        let historical: [[String: Any]] = snap.historicalProjects.map { h in
            var row: [String: Any] = [
                "id": h.id,
                "label": h.label,
                "path": h.path,
            ]
            if let note = Preferences.projectNote(for: h.id) {
                row["note"] = note
            }
            return row
        }

        let feed: [[String: Any]] = snap.feed.map { s in
            var row: [String: Any] = [
                "id": s.id,
                "projectId": s.projectLabel,
                "modifiedAt": Int(s.modifiedAt.timeIntervalSince1970),
                "turnStatus": turnString(s.turnStatus),
                "open": s.projectCurrentlyOpen,
            ]
            if let status = s.endedStatus {
                row["endedStatus"] = status
            }
            if let err = s.endedError, !err.isEmpty {
                row["endedError"] = err
            }
            if includeBody {
                row["promptPreview"] = truncate(s.lastPrompt, maxPreviewChars)
                row["answerPreview"] = truncate(s.lastAnswer, maxPreviewChars)
            } else {
                row["promptPreview"] = ""
                row["answerPreview"] = ""
            }
            return row
        }

        return [
            "presence": presence,
            "kpi": [
                "projects": snap.kpi.projectCount,
                "busy": snap.kpi.busyCount,
                "stale": snap.kpi.staleCount,
                "sessions": snap.kpi.sessionCount,
            ],
            "projects": projects,
            "historical": historical,
            "feed": feed,
            "privacy": [
                "includeBody": includeBody,
                "maxPreviewChars": maxPreviewChars,
            ],
        ]
    }

    private static func activityString(_ a: ProjectActivity) -> String {
        switch a {
        case .busy: return "busy"
        case .alert: return "alert"
        case .stale: return "stale"
        case .idle: return "idle"
        }
    }

    private static func turnString(_ t: TurnStatus) -> String {
        switch t {
        case .streaming: return "streaming"
        case .ended: return "ended"
        case .idleUnknown: return "idleUnknown"
        }
    }

    private static func truncate(_ s: String, _ max: Int) -> String {
        guard max > 0, s.count > max else { return s }
        let idx = s.index(s.startIndex, offsetBy: max)
        return String(s[..<idx]) + "…"
    }
}
