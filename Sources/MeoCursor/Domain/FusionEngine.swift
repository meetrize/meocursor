import Foundation

enum FusionEngine {
    static func fuse(
        process: WorkspaceProcessSnapshot,
        transcripts: TranscriptIndexSnapshot,
        composer: ComposerActivityReader.Snapshot,
        alertQuiet: AlertQuietTracker,
        manualNormal: ManualNormalTracker,
        now: Date,
        filteredProjectID: String?,
        showClosedSessions: Bool
    ) -> PortalSnapshot {
        // Prefer process-env casing; promote composer-busy labels when env scan missed them
        // (only while Cursor itself is running — avoid ghost cards after Quit).
        var displayByLower: [String: String] = [:]
        for label in process.rolesByLabel.keys {
            displayByLower[label.lowercased()] = label
        }
        if process.cursorProcessDetected {
            for lower in composer.busyLabels where displayByLower[lower] == nil {
                displayByLower[lower] = lower
            }
        }

        let openLabels = Set(displayByLower.values)
        var seenLowers = Set<String>()
        var projects: [CursorProject] = []
        var signalLines: [String] = []

        // Independent per-project fusion — never share Busy across labels.
        for label in openLabels.sorted() {
            let lower = label.lowercased()
            seenLowers.insert(lower)
            let roles = process.rolesByLabel[label]
                ?? process.rolesByLabel.first(where: { $0.key.lowercased() == lower })?.value
                ?? []
            let hasAgentExec = roles.contains("agent-exec")
            let hasUserHost = roles.contains("user")
            let labelSessions = transcripts.sessionsByLabel[label]
                ?? transcripts.sessionsByLabel.first(where: { $0.key.lowercased() == lower })?.value
                ?? []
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
                || transcripts.growingLabels.contains(where: { $0.lowercased() == lower })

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

            // Cursor 3.30+ primary: composerData (transcript often stale for days).
            let composerBusy = composer.busyLabels.contains(lower)
            let composerInfo = composer.infos[lower]

            let recoveryBusy =
                composerBusy
                || newestStreaming
                || sideOrGrowthBusy
                || agentExecSupportBusy
                || emptyProjectWarmup

            let newestEndedRecently: Bool = {
                guard let newest, newest.turnStatus == .ended else { return false }
                return newestAge < MCConfig.staleWindow
            }()
            let recentWrite = newestAge < MCConfig.staleWindow

            var activity: ProjectActivity
            var reasonTag = "idle"
            if recoveryBusy {
                alertQuiet.clear(label: label)
                if composerBusy {
                    let reason: BusyReason =
                        (newestStreaming || sideOrGrowthBusy || agentExecSupportBusy)
                        ? .both
                        : .composer
                    reasonTag = composerInfo?.reason ?? "composer"
                    activity = .busy(reason: reason)
                } else if (newestStreaming || sideOrGrowthBusy) && hasAgentExec {
                    activity = .busy(reason: .both)
                    reasonTag = newestStreaming ? "stream+exec" : "growth+exec"
                } else if agentExecSupportBusy && !(newestStreaming || sideOrGrowthBusy) {
                    activity = .busy(reason: .agentExec)
                    reasonTag = "exec+openTurn"
                } else {
                    activity = .busy(reason: .transcriptGrowing)
                    reasonTag = newestStreaming ? "stream" : "growth"
                }
            } else if let newest, newest.endedWithError, confirmedEnded {
                // Cursor writes: {"type":"turn_ended","status":"error","error":"…"}
                // UI copy like "Connection failed…" / deadline_exceeded maps here.
                let raw = newest.endedError?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if isBenignTurnEndError(raw) {
                    alertQuiet.clear(label: label)
                    // Composer cancel / account switch — not a recoverable Connection failed.
                    if newestEndedRecently || recentWrite {
                        activity = .stale
                        reasonTag = "abort-stale"
                    } else {
                        activity = .idle
                        reasonTag = "abort-ignored"
                    }
                } else {
                    // Clock = continuous quiet *observed by MeoCursor*, not file mtime.
                    // Late scans must not instantly flash「异常」for a 15s-old deadline_exceeded
                    // that account-switch already healed.
                    let fingerprint = "\(newest.id)|\(raw)"
                    let quietFor = alertQuiet.noteQuietError(
                        label: label,
                        fingerprint: fingerprint,
                        now: now
                    )
                    if quietFor < MCConfig.alertConfirmDelay {
                        // Brief blip / waiting for auto account-switch — stay Idle.
                        activity = .idle
                        reasonTag = "alert-quiet-\(Int(quietFor))s"
                    } else {
                        let message = raw.isEmpty ? "对话异常结束" : raw
                        activity = .alert(message: message)
                        reasonTag = "alert-error"
                    }
                }
            } else {
                alertQuiet.clear(label: label)
                if newestEndedRecently || (recentWrite && confirmedEnded) {
                    activity = .stale
                    reasonTag = "stale-ended"
                } else if recentWrite && newest?.turnStatus == .idleUnknown {
                    activity = .stale
                    reasonTag = "stale-quiet"
                } else {
                    activity = .idle
                    reasonTag = confirmedEnded ? "idle-ended" : "idle"
                }
            }

            // Manual「置为正常」: keep idle while the same abnormal signature persists.
            let normalSig = ManualNormalTracker.signature(
                activity: activity,
                newestSessionID: newest?.id,
                reasonTag: reasonTag
            )
            manualNormal.apply(
                label: label,
                activity: &activity,
                signature: normalSig,
                reasonTag: &reasonTag
            )

            let kind = composerInfo.map(\.kind)
                ?? newest.map { "\($0.turnStatus.shortLabel)" }
                ?? "none"
            let composerAge =
                composerInfo.map { String(Int($0.ageSeconds)) } ?? "-"
            signalLines.append(
                "\(label)\t\(activity.shortLabel)\t\(reasonTag)"
                    + "\tage=\(newestAge.isFinite ? String(Int(newestAge)) : "-")s"
                    + "\tcomposerAge=\(composerAge)s"
                    + "\tturn=\(kind)"
                    + "\texec=\(hasAgentExec ? 1 : 0)"
                    + "\tuser=\(hasUserHost ? 1 : 0)"
                    + "\tgrowth=\(sideOrGrowthBusy ? 1 : 0)"
                    + "\tcomposer=\(composerBusy ? 1 : 0)"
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

        alertQuiet.retainOnly(labels: seenLowers)
        manualNormal.retainOnly(labels: seenLowers)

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
        let header =
            "label\tactivity\treason\tage\tcomposerAge\tturn\texec\tuser\tgrowth\tcomposer\tsessions\troles\n"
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
