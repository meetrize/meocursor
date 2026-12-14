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
        var signalLines: [String] = []

        // Independent per-project fusion — never share Busy across labels.
        for label in openLabels.sorted() {
            let roles = process.rolesByLabel[label] ?? []
            let hasAgentExec = roles.contains("agent-exec")
            let hasUserHost = roles.contains("user")
            let labelSessions = transcripts.sessionsByLabel[label] ?? []
            let lastActivity = labelSessions.map(\.modifiedAt).max()

            // Prefer the newest session for Busy — older abandoned chats without
            // `turn_ended` must not keep the card Busy after a newer chat finished.
            let newest = labelSessions.max(by: { $0.modifiedAt < $1.modifiedAt })
            let newestAge = newest.map { now.timeIntervalSince($0.modifiedAt) } ?? .infinity
            let confirmedEnded = newest?.turnStatus == .ended
            let newestStreaming =
                newestAge <= MCConfig.activeTurnWindow
                && (newest?.turnStatus == .streaming)

            // Growth / side labels are already gated in TranscriptIndexer so that
            // soft-quiet assistant tails + idle background terminals do not stick Busy.
            let sideOrGrowthBusy = transcripts.growingLabels.contains(label)

            // agent-exec is always alive for open workspaces — never Busy alone.
            // Combine with a recent *non-ended* newest transcript:
            //  - user tail → long await (model may not flush for minutes)
            //  - soft-quiet assistant → tool/think gap window
            //  - streaming → already covered by newestStreaming; keep as belt-and-suspenders
            let agentExecSupportBusy: Bool = {
                guard hasAgentExec, let newest, !confirmedEnded else { return false }
                let kind = newest.lastLineKind
                if kind == "user" {
                    return newestAge <= MCConfig.userAwaitExecWindow
                }
                if kind == "assistant" {
                    // streaming or soft-quiet idleUnknown
                    return newestAge <= MCConfig.agentExecSupportWindow
                        && (newest.turnStatus == .streaming || newest.turnStatus == .idleUnknown)
                }
                // Unknown / other kinds: only while Indexer still says streaming.
                return newest.turnStatus == .streaming
                    && newestAge <= MCConfig.agentExecSupportWindow
            }()

            // No transcript yet (brand-new chat folder) but hosts are up — side
            // growth already covers parentless; here reinforce empty+agent-exec briefly
            // only when growth already flagged (avoid perpetual Busy on empty projects).
            let emptyProjectWarmup = labelSessions.isEmpty && sideOrGrowthBusy

            let newestEndedRecently: Bool = {
                guard let newest, newest.turnStatus == .ended else { return false }
                return newestAge < MCConfig.staleWindow
            }()
            let recentWrite = newestAge < MCConfig.staleWindow

            let activity: ProjectActivity
            var reasonTag = "idle"
            if newestStreaming || sideOrGrowthBusy || agentExecSupportBusy || emptyProjectWarmup {
                let reason: BusyReason
                if (newestStreaming || sideOrGrowthBusy) && hasAgentExec {
                    reason = .both
                    reasonTag = newestStreaming ? "stream+exec" : "growth+exec"
                } else if agentExecSupportBusy && !(newestStreaming || sideOrGrowthBusy) {
                    reason = .agentExec
                    reasonTag = "exec+openTurn"
                } else {
                    reason = .transcriptGrowing
                    reasonTag = newestStreaming ? "stream" : "growth"
                }
                activity = .busy(reason: reason)
            } else if let newest, newest.endedWithError, confirmedEnded {
                // Cursor writes: {"type":"turn_ended","status":"error","error":"…"}
                // UI copy like "Connection failed…" maps here via status=error.
                let raw = newest.endedError?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if isBenignTurnEndError(raw) {
                    // Composer cancel / account switch — not a recoverable Connection failed.
                    // Treat like a normal end so the card does not flash「异常」.
                    if newestEndedRecently || recentWrite {
                        activity = .stale
                        reasonTag = "abort-stale"
                    } else {
                        activity = .idle
                        reasonTag = "abort-ignored"
                    }
                } else if newestAge < MCConfig.alertConfirmDelay {
                    // Hold the alert until the error has been the tail for a few seconds.
                    // Short-lived errors (reconnect, swap account) usually get a new turn soon.
                    activity = .stale
                    reasonTag = "alert-grace"
                } else {
                    let message = raw.isEmpty ? "对话异常结束" : raw
                    activity = .alert(message: message)
                    reasonTag = "alert-error"
                }
            } else if newestEndedRecently || (recentWrite && confirmedEnded) {
                activity = .stale
                reasonTag = "stale-ended"
            } else if recentWrite && newest?.turnStatus == .idleUnknown {
                activity = .stale
                reasonTag = "stale-quiet"
            } else {
                activity = .idle
                reasonTag = confirmedEnded ? "idle-ended" : "idle"
            }

            let kind = newest.map { "\($0.turnStatus.shortLabel)" } ?? "none"
            signalLines.append(
                "\(label)\t\(activity.shortLabel)\t\(reasonTag)"
                    + "\tage=\(newestAge.isFinite ? String(Int(newestAge)) : "-")s"
                    + "\tturn=\(kind)"
                    + "\texec=\(hasAgentExec ? 1 : 0)"
                    + "\tuser=\(hasUserHost ? 1 : 0)"
                    + "\tgrowth=\(sideOrGrowthBusy ? 1 : 0)"
                    + "\tsessions=\(labelSessions.count)"
                    + "\troles=\(roles.sorted().joined(separator: "+"))"
            )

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

        // After Cmd+Q the list should be empty — don't keep「历史项目」ghost cards
        // while Cursor itself is gone. Historical reopen is available again once Cursor runs.
        let historical: [HistoricalProject]
        if process.cursorProcessDetected {
            historical = RecentProjectsReader.historicalProjects(
                excludingOpenLabels: openLabels,
                limit: MCConfig.maxHistoricalProjects
            )
        } else {
            historical = []
        }

        writeSignalCrumb(signalLines)

        let liveOK = transcripts.scanError == nil
        return PortalSnapshot(
            projects: projects,
            historicalProjects: historical,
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

    private static func writeSignalCrumb(_ lines: [String]) {
        let header = "label\tactivity\treason\tage\tturn\texec\tuser\tgrowth\tsessions\troles\n"
        let body = lines.isEmpty ? "(no open projects)\n" : lines.joined(separator: "\n") + "\n"
        let url = URL(fileURLWithPath: "/tmp/meocursor-project-signals.txt")
        try? (header + body).write(to: url, atomically: true, encoding: .utf8)
    }

    private static func rank(_ activity: ProjectActivity) -> Int {
        switch activity {
        case .alert: return 0
        case .busy: return 1
        case .stale: return 2
        case .idle: return 3
        }
    }

    /// Intentional composer cancels (换号 / 用户停止 / AbortController) — not Connection failed.
    private static func isBenignTurnEndError(_ error: String) -> Bool {
        let e = error.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !e.isEmpty else { return false }
        if e.contains("composer_abort_controller_aborted") { return true }
        if e.contains("abort_controller_aborted") { return true }
        if e == "aborted" || e.contains("user_aborted") || e.contains("user_cancelled") {
            return true
        }
        if e.contains("cancelled_by_user") || e.contains("canceled_by_user") { return true }
        return false
    }
}
