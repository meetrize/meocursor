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
            let growing = transcripts.growingLabels.contains(label)
            let labelSessions = transcripts.sessionsByLabel[label] ?? []
            let lastActivity = labelSessions.map(\.modifiedAt).max()
            let recentWrite: Bool = {
                guard let last = lastActivity else { return false }
                return now.timeIntervalSince(last) < MCConfig.staleWindow
            }()

            // NOTE (2026-10 Cursor): extension-host role=agent-exec stays alive for every
            // open workspace, even when idle. Do NOT treat hasAgentExec alone as Busy.
            // Busy = open transcript turn (last line ≠ turn_ended) and/or recent growth.
            let hasStreamingSession = labelSessions.contains { $0.turnStatus == .streaming }
            let activity: ProjectActivity
            if growing || hasStreamingSession {
                let reason: BusyReason = hasAgentExec ? .both : .transcriptGrowing
                activity = .busy(reason: reason)
            } else if recentWrite {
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
