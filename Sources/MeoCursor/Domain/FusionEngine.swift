import Foundation

enum FusionEngine {
    static func fuse(
        process: WorkspaceProcessSnapshot,
        transcripts: TranscriptIndexSnapshot,
        now: Date,
        filteredProjectID: String?,
        showClosedSessions: Bool
    ) -> PortalSnapshot {
        let openLabels = Set(process.rolesByLabel.keys)
        var projects: [CursorProject] = []

        for label in openLabels.sorted() {
            let roles = process.rolesByLabel[label] ?? []
            let hasAgentExec = roles.contains("agent-exec")
            let labelSessions = transcripts.sessionsByLabel[label] ?? []
            let lastActivity = labelSessions.map(\.modifiedAt).max()

            // Per-project Busy must come from this label's own sessions only.
            // Ignore .ended rows so one finished chat cannot keep the card Busy,
            // and so multi-project concurrent runs don't cross-contaminate via global flags.
            let liveSessions = labelSessions.filter { session in
                now.timeIntervalSince(session.modifiedAt) <= MCConfig.activeTurnWindow
            }
            // Streaming status is computed per session file; only this label's live rows count.
            let hasStreamingSession = liveSessions.contains { $0.turnStatus == .streaming }

            let newest = labelSessions.max(by: { $0.modifiedAt < $1.modifiedAt })
            let newestEndedRecently: Bool = {
                guard let newest, newest.turnStatus == .ended else { return false }
                return now.timeIntervalSince(newest.modifiedAt) < MCConfig.staleWindow
            }()
            // Prefer the newest session's mtime for STALE so an older chat's touch
            // doesn't keep a finished project in「刚停」while another project is active.
            let recentWrite: Bool = {
                guard let newest else { return false }
                return now.timeIntervalSince(newest.modifiedAt) < MCConfig.staleWindow
            }()

            // NOTE (2026-10 Cursor): extension-host role=agent-exec stays alive for every
            // open workspace, even when idle. Do NOT treat hasAgentExec alone as Busy.
            // Busy = this project's open transcript turn and/or brief in-progress growth.
            let activity: ProjectActivity
            if hasStreamingSession {
                let reason: BusyReason = hasAgentExec ? .both : .transcriptGrowing
                activity = .busy(reason: reason)
            } else if newestEndedRecently || recentWrite {
                activity = .stale
            } else {
                activity = .idle
            }

            projects.append(
                CursorProject(
                    id: label,
                    label: label,
                    activity: activity,
                    openHostRoles: roles,
                    sessionCount: labelSessions.count,
                    lastActivityAt: lastActivity
                )
            )
        }

        projects.sort { lhs, rhs in
            let lr = rank(lhs.activity)
            let rr = rank(rhs.activity)
            if lr != rr { return lr < rr }
            return lhs.label.localizedCaseInsensitiveCompare(rhs.label) == .orderedAscending
        }

        var feed = transcripts.sessions
        if !showClosedSessions {
            feed = feed.filter(\.projectCurrentlyOpen)
        }
        if let filter = filteredProjectID, !filter.isEmpty {
            feed = feed.filter { $0.projectLabel == filter }
        }

        let busyCount = projects.filter(\.activity.isBusy).count
        let staleCount = projects.filter { $0.activity == .stale }.count

        let presence: CursorPresence
        if !process.cursorProcessDetected && projects.isEmpty {
            presence = .notRunning
        } else if projects.isEmpty {
            presence = .runningNoWorkspace
        } else {
            presence = .running(projects: projects.count)
        }

        let liveOK = transcripts.scanError == nil
        return PortalSnapshot(
            projects: projects,
            feed: feed,
            kpi: PortalKPI(
                projectCount: projects.count,
                busyCount: busyCount,
                staleCount: staleCount,
                sessionCount: feed.count,
                refreshInterval: MCConfig.refreshInterval,
                liveOK: liveOK
            ),
            presence: presence,
            lastScanAt: now,
            errorMessage: transcripts.scanError,
            filteredProjectID: filteredProjectID,
            promptTargetProjectID: nil
        )
    }

    private static func rank(_ activity: ProjectActivity) -> Int {
        switch activity {
        case .busy: return 0
        case .stale: return 1
        case .idle: return 2
        }
    }
}
