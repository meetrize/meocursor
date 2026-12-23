import AppKit
import Foundation

/// Owns the scan pump and publishes immutable `PortalSnapshot` values to the UI.
final class PortalViewModel {
    private(set) var snapshot: PortalSnapshot
    var onChange: ((PortalSnapshot) -> Void)?

    private let indexer = TranscriptIndexer()
    private let composerReader = ComposerActivityReader()
    private let alertQuiet = AlertQuietTracker()
    private let manualNormal = ManualNormalTracker()
    private let gitSummaryReader = ProjectGitSummaryReader()
    private let clock: Clock
    /// userInitiated: avoid App Nap deferring the Busy pump after overnight idle.
    private let workQueue = DispatchQueue(label: "com.meetrice.meocursor.scan", qos: .userInitiated)
    private var timer: DispatchSourceTimer?
    private var filteredProjectID: String?
    /// Survives feed-filter toggle; used by the bottom prompt composer.
    private var promptTargetProjectID: String?
    private var isScanning = false
    private var pendingRescan = false
    /// Cleared at the start of the next scan (manual refresh / wake).
    private var resetSamplesOnNextScan = false
    private var napActivity: NSObjectProtocol?
    private var wakeObservers: [NSObjectProtocol] = []
    private var fsWatcher: ProjectsRootWatcher?
    private var agentStoresWatcher: ProjectsRootWatcher?
    /// projectID → pending「继续」dispatch after error.
    private var autoContinueWorkItems: [String: DispatchWorkItem] = [:]
    /// Fingerprint → send attempts (verified success clears / leaves alert).
    private var autoContinueAttempts: [String: Int] = [:]
    /// Fingerprints considered done (cleared alert or hit max attempts).
    private var autoContinueDoneFingerprints: Set<String> = []
    /// Sent and waiting for transcript to leave `.alert` — block reschedule spam.
    private var autoContinuePendingVerify: Set<String> = []

    init(clock: Clock = SystemClock()) {
        self.clock = clock
        self.snapshot = .empty(now: clock.now())
    }

    func start() {
        filteredProjectID = nil
        beginScanActivity()
        installWakeObservers()
        startFSEvents()
        startTimer()
        scanNow()
    }

    func stop() {
        timer?.cancel()
        timer = nil
        cancelAllAutoContinue()
        stopFSEvents()
        removeWakeObservers()
        endScanActivity()
    }

    /// Manual / wake refresh: clear growth baselines and rescan immediately on the
    /// scan queue (does not wait for the 1s timer). Always publishes a fresh fuse.
    func forceScan() {
        workQueue.async { [weak self] in
            guard let self else { return }
            self.resetSamplesOnNextScan = true
            // Coalesce with an in-flight scan, then run one more forced pass.
            if self.isScanning {
                self.pendingRescan = true
                return
            }
            self.pendingRescan = false
            self.performScan(forcePublish: true)
        }
    }

    func toggleFilter(projectID: String) {
        filteredProjectID = (filteredProjectID == projectID) ? nil : projectID
        scanNow()
    }

    func clearFilter() {
        filteredProjectID = nil
        scanNow()
    }

    /// Focus the matching Cursor IDE window, then filter the activity feed to that project.
    func selectProject(_ projectID: String) {
        promptTargetProjectID = projectID
        // First click: filter + focus. Same project again: clear filter (still re-focus IDE).
        if filteredProjectID == projectID {
            filteredProjectID = nil
        } else {
            filteredProjectID = projectID
        }
        // Paint selection / filter chrome immediately — do not wait for AX focus or a rescan.
        publishOptimisticSelection()

        // Raise Cursor on the next turn so MeoCursor does not reclaim key window mid-click,
        // and so AX work never blocks the selection highlight.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let result = CursorWindowFocuser.focusWorkspace(label: projectID)
            self.applyFocusResult(result, projectID: projectID)
            if let err = self.lastFocusError, !err.isEmpty {
                var snap = self.snapshot
                snap.errorMessage = err
                self.publishOnMain(snap)
            }
        }

        // Refresh feed/KPI soon; clearing the filter needs a full feed sooner.
        let delay: TimeInterval = filteredProjectID == nil ? 0.05 : 0.18
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.scanNow()
        }
    }

    /// Snapshot mutation for instant wall highlight + feed filter label (no disk scan).
    private func publishOptimisticSelection() {
        var next = snapshot
        next.filteredProjectID = filteredProjectID
        next.promptTargetProjectID = promptTargetProjectID
        next.errorMessage = nil
        if let filter = filteredProjectID, !filter.isEmpty {
            next.feed = next.feed.filter { $0.projectLabel == filter }
            next.kpi.sessionCount = next.feed.count
        }
        publishOnMain(next)
    }

    private func publishOnMain(_ next: PortalSnapshot) {
        if Thread.isMainThread {
            snapshot = next
            reconcileAutoContinue(for: next)
            onChange?(next)
        } else {
            publish(next)
        }
    }

    /// Re-open a closed workspace folder in Cursor IDE (new / restored window).
    func openHistoricalProject(_ project: HistoricalProject) {
        promptTargetProjectID = project.label
        switch CursorLauncher.openFolder(project.path) {
        case .launched:
            lastFocusError = nil
            NSLog("[MeoCursor] launching Cursor for %@", project.path)
            // Give Cursor a moment to spawn the window, then rescan open labels.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                self?.forceScan()
            }
        case .missingPath:
            lastFocusError = "路径不存在：\(project.path)"
        case .noCursor:
            lastFocusError = "未找到 Cursor 应用"
        case .failed(let message):
            lastFocusError = message
        }
    }

    /// Hide a historical project from MeoCursor's list only (does not delete files).
    func hideHistoricalProject(_ project: HistoricalProject) {
        Preferences.hideHistoricalProject(project.path)
        forceScan()
    }

    /// Set prompt target for remote Bridge without toggling feed filter / focusing.
    func selectProjectForRemotePrompt(_ projectID: String) {
        let trimmed = projectID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        promptTargetProjectID = trimmed
    }

    /// Close the Cursor IDE window for this project label.
    @discardableResult
    func closeProject(_ projectID: String) -> String? {
        let target = projectID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else {
            lastFocusError = "项目无效"
            return lastFocusError
        }
        let result = CursorWindowFocuser.closeWorkspace(label: target)
        applyFocusResult(result, projectID: target)
        if case .focused = result {
            lastFocusError = nil
            if filteredProjectID == target { filteredProjectID = nil }
            if promptTargetProjectID == target { promptTargetProjectID = nil }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.forceScan()
            }
            return nil
        }
        return lastFocusError
    }

    /// Manually mark a project as idle (「置为正常」) when scan status is sticky/wrong.
    /// Holds until a different non-idle signature appears (new error / real busy).
    func setProjectNormal(_ projectID: String) {
        let target = projectID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return }

        // Optimistic UI + stop auto-continue for this card immediately.
        if let idx = snapshot.projects.firstIndex(where: { $0.id == target }) {
            var snap = snapshot
            let fp = autoContinueFingerprint(for: snap.projects[idx])
            autoContinueDoneFingerprints.insert(fp)
            autoContinuePendingVerify.remove(fp)
            autoContinueWorkItems[target]?.cancel()
            autoContinueWorkItems[target] = nil
            snap.projects[idx].activity = .idle
            snap.projects.sort { lhs, rhs in
                let lr = Self.activityRank(lhs.activity)
                let rr = Self.activityRank(rhs.activity)
                if lr != rr { return lr < rr }
                return lhs.label.localizedCaseInsensitiveCompare(rhs.label) == .orderedAscending
            }
            snapshot = snap
            onChange?(snap)
            writeAutoContinueCrumb("manual-normal \(target)")
        }

        workQueue.async { [weak self] in
            guard let self else { return }
            self.manualNormal.requestNormal(label: target)
            // Do not reset alertQuiet here — clearing it forces a quiet-idle window
            // (~alertConfirmDelay) during which pending would fail to capture a hold,
            // and「异常」comes back after the delay.
            if self.isScanning {
                self.pendingRescan = true
                return
            }
            self.performScan(forcePublish: true)
        }
    }

    private static func activityRank(_ activity: ProjectActivity) -> Int {
        switch activity {
        case .alert: return 0
        case .busy: return 1
        case .stale: return 2
        case .idle: return 3
        }
    }

    /// Send a prompt into a project's Cursor AI input (paste + Return).
    /// When `projectID` is nil, uses the current prompt / filter selection.
    @discardableResult
    func sendPrompt(
        _ text: String,
        to projectID: String? = nil,
        options: CursorWindowFocuser.SendOptions = .init()
    ) -> String? {
        let target = (projectID ?? promptTargetProjectID ?? filteredProjectID)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let target, !target.isEmpty else {
            lastFocusError = "请先在左侧点选一个项目"
            return lastFocusError
        }
        promptTargetProjectID = target
        let result = CursorWindowFocuser.sendPrompt(text, to: target, options: options)
        applyFocusResult(result, projectID: target)
        if case .focused = result {
            lastFocusError = nil
            return nil
        }
        return lastFocusError
    }

    private(set) var lastFocusError: String?
    /// Guards overlapping SCM automations (generate / commit+push).
    private var scmBusy = false

    /// Command Palette「Generate Commit Message」(does not git-add).
    func generateCommitMessage(for projectID: String) {
        let target = projectID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return }
        guard !scmBusy else {
            publishSCMStatus("SCM 操作进行中…")
            return
        }
        guard case .success(let root) = ProjectPathResolver.resolveRoot(
            projectId: target,
            snapshot: snapshot
        ) else {
            publishSCMStatus("无法解析项目路径：\(target)")
            return
        }
        scmBusy = true
        publishSCMStatus("正在执行 Generate Commit Message…")
        BridgeCursorSCMAutomator.generateCommitMessage(
            projectLabel: target,
            root: root
        ) { [weak self] result in
            guard let self else { return }
            self.scmBusy = false
            switch result {
            case .success(let msg):
                self.publishSCMStatus(msg)
                self.forceScan()
            case .failure(let err):
                self.publishSCMStatus(err.errorDescription ?? "生成失败")
            }
        }
    }

    /// Focus Cursor and run Command Palette「Git: Commit All」(no generate, no push).
    func commitOnly(for projectID: String) {
        let target = projectID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return }
        guard !scmBusy else {
            publishSCMStatus("SCM 操作进行中…")
            return
        }
        guard case .success(let root) = ProjectPathResolver.resolveRoot(
            projectId: target,
            snapshot: snapshot
        ) else {
            publishSCMStatus("无法解析项目路径：\(target)")
            return
        }
        scmBusy = true
        publishSCMStatus("正在执行命令面板 Git: Commit All…")
        BridgeCursorSCMAutomator.commitViaPalette(
            projectLabel: target,
            root: root
        ) { [weak self] result in
            guard let self else { return }
            self.scmBusy = false
            switch result {
            case .success(let data):
                let hash = data["commitHash"] as? String ?? ""
                let branch = data["branch"] as? String ?? ""
                let msg = TranscriptPreviewReader.abbreviate(
                    (data["message"] as? String) ?? "",
                    limit: 48
                )
                self.publishSCMStatus("已提交 \(branch) \(hash)：\(msg)")
                self.forceScan()
            case .failure(let err):
                self.publishSCMStatus(err.errorDescription ?? "提交失败")
            }
        }
    }

    /// Command Palette「Git: Push」only (no generate / commit).
    func pushOnly(for projectID: String) {
        let target = projectID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return }
        guard !scmBusy else {
            publishSCMStatus("SCM 操作进行中…")
            return
        }
        guard case .success(let root) = ProjectPathResolver.resolveRoot(
            projectId: target,
            snapshot: snapshot
        ) else {
            publishSCMStatus("无法解析项目路径：\(target)")
            return
        }
        scmBusy = true
        publishSCMStatus("正在执行命令面板 Git: Push…")
        BridgeCursorSCMAutomator.pushViaPalette(
            projectLabel: target,
            root: root
        ) { [weak self] result in
            guard let self else { return }
            self.scmBusy = false
            switch result {
            case .success(let data):
                let branch = data["branch"] as? String ?? ""
                let hash = data["commitHash"] as? String ?? ""
                self.publishSCMStatus("已执行 Git: Push \(branch) \(hash)".trimmingCharacters(in: .whitespaces))
                self.forceScan()
            case .failure(let err):
                self.publishSCMStatus(err.errorDescription ?? "推送失败")
            }
        }
    }

    /// 生成 →（等待填入）→ 提交 → 推送；严格串行，上一步完成才做下一步。
    func generateCommitAndPushAll(for projectID: String) {
        let target = projectID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return }
        guard !scmBusy else {
            publishSCMStatus("SCM 操作进行中…")
            return
        }
        guard case .success(let root) = ProjectPathResolver.resolveRoot(
            projectId: target,
            snapshot: snapshot
        ) else {
            publishSCMStatus("无法解析项目路径：\(target)")
            return
        }
        scmBusy = true
        publishSCMStatus("一键：生成 → 提交 → 推送…")
        BridgeCursorSCMAutomator.generateCommitPushPipeline(
            projectLabel: target,
            root: root,
            onProgress: { [weak self] text in
                self?.publishSCMStatus(text)
            }
        ) { [weak self] result in
            guard let self else { return }
            self.scmBusy = false
            switch result {
            case .success(let data):
                let hash = data["commitHash"] as? String ?? ""
                let branch = data["branch"] as? String ?? ""
                let msg = TranscriptPreviewReader.abbreviate(
                    (data["message"] as? String) ?? "",
                    limit: 48
                )
                self.publishSCMStatus("一键完成 \(branch) \(hash)：\(msg)")
                self.forceScan()
            case .failure(let err):
                self.publishSCMStatus(err.errorDescription ?? "一键流程失败")
            }
        }
    }

    private func publishSCMStatus(_ text: String) {
        var snap = snapshot
        snap.errorMessage = text
        snapshot = snap
        onChange?(snap)
        NSLog("[MeoCursor] SCM: %@", text)
    }

    private func applyFocusResult(_ result: CursorWindowFocuser.FocusResult, projectID: String) {
        switch result {
        case .focused(let title):
            NSLog("[MeoCursor] focused Cursor window: %@", title)
            lastFocusError = nil
        case .needsAccessibility:
            lastFocusError = "未获得辅助功能权限。请在系统设置中重新勾选 MeoCursor，然后完全退出再打开本应用。"
        case .noCursor:
            lastFocusError = "未找到 Cursor 进程"
        case .noMatchingWindow:
            lastFocusError = "未找到标题含「\(projectID)」的 Cursor 窗口"
        case .failed:
            lastFocusError = "操作失败"
        }
    }

    func revealInFinder(_ session: TranscriptSession) {
        NSWorkspace.shared.activateFileViewerSelecting([session.fileURL])
    }

    // MARK: - Keep-alive / wake

    private func beginScanActivity() {
        endScanActivity()
        // Allow lid/system sleep; only resist App Nap so the 1s pump keeps firing while awake.
        napActivity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep],
            reason: "MeoCursor transcript busy detection"
        )
    }

    private func endScanActivity() {
        if let napActivity {
            ProcessInfo.processInfo.endActivity(napActivity)
            self.napActivity = nil
        }
    }

    private func installWakeObservers() {
        removeWakeObservers()
        let center = NSWorkspace.shared.notificationCenter
        let appCenter = NotificationCenter.default

        let wake = center.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            NSLog("[MeoCursor] workspace didWake → forceScan")
            self?.forceScan()
        }
        let screensWake = center.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            NSLog("[MeoCursor] screensDidWake → forceScan")
            self?.forceScan()
        }
        let becomeActive = appCenter.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.forceScan()
        }
        let sessionActive = center.addObserver(
            forName: NSWorkspace.sessionDidBecomeActiveNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            NSLog("[MeoCursor] sessionDidBecomeActive → forceScan")
            self?.forceScan()
        }
        wakeObservers = [wake, screensWake, becomeActive, sessionActive]
    }

    private func removeWakeObservers() {
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        let appCenter = NotificationCenter.default
        for obs in wakeObservers {
            workspaceCenter.removeObserver(obs)
            appCenter.removeObserver(obs)
        }
        wakeObservers.removeAll()
    }

    private func startFSEvents() {
        stopFSEvents()
        let onChange: () -> Void = { [weak self] in
            self?.forceScan()
        }
        let projects = ProjectsRootWatcher(queue: workQueue)
        projects.onChange = onChange
        fsWatcher = projects
        projects.start(path: MCConfig.projectsRoot.path)

        // AgentStores live outside ~/.cursor/projects — watch independently so
        // mid-chat wal growth wakes the pump even when jsonl is quiet.
        let storesPath = MCConfig.agentStoresRoot.path
        if FileManager.default.fileExists(atPath: storesPath) {
            let stores = ProjectsRootWatcher(queue: workQueue)
            stores.onChange = onChange
            agentStoresWatcher = stores
            stores.start(path: storesPath)
        }
    }

    private func stopFSEvents() {
        fsWatcher?.stop()
        fsWatcher = nil
        agentStoresWatcher?.stop()
        agentStoresWatcher = nil
    }

    // MARK: - Timer

    private func startTimer() {
        timer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: workQueue)
        t.schedule(
            deadline: .now() + MCConfig.refreshInterval,
            repeating: MCConfig.refreshInterval,
            leeway: .milliseconds(100)
        )
        t.setEventHandler { [weak self] in
            self?.scanNow()
        }
        timer = t
        t.resume()
    }

    // MARK: - Scan

    /// Drop process-scanner ghosts that no longer have a Cursor window (closed / Cmd+Q race).
    private func reconcileOpenProjects(_ process: WorkspaceProcessSnapshot) -> WorkspaceProcessSnapshot {
        guard process.cursorProcessDetected else { return process }
        let candidates = Set(process.rolesByLabel.keys)
        guard let confirmed = CursorWindowFocuser.openLabelsConfirmedByWindows(candidates: candidates) else {
            return process
        }
        if confirmed == candidates { return process }
        let roles = process.rolesByLabel.filter { confirmed.contains($0.key) }
        NSLog(
            "[MeoCursor] window-reconcile open %d → %d (%@)",
            candidates.count,
            confirmed.count,
            confirmed.sorted().joined(separator: ",")
        )
        return WorkspaceProcessSnapshot(
            rolesByLabel: roles,
            cursorProcessDetected: true
        )
    }

    private func scanNow() {
        workQueue.async { [weak self] in
            guard let self else { return }
            if self.isScanning {
                self.pendingRescan = true
                return
            }
            self.performScan(forcePublish: false)
        }
    }

    /// Must run on `workQueue`.
    private func performScan(forcePublish: Bool) {
        if isScanning {
            pendingRescan = true
            return
        }
        isScanning = true
        pendingRescan = false
        defer {
            isScanning = false
            if pendingRescan {
                // Follow-up pass (e.g. manual refresh while a scan was in flight).
                performScan(forcePublish: true)
            }
        }

        if resetSamplesOnNextScan {
            indexer.resetSamples()
            composerReader.resetCache()
            // Keep alertQuiet across manual refresh — observation time must accumulate.
            resetSamplesOnNextScan = false
            NSLog("[MeoCursor] growth baselines reset (manual/wake refresh)")
        }

        let started = Date()
        let filter = filteredProjectID
        let showClosed = Preferences.showClosedProjectSessions
        let now = clock.now()

        let process = reconcileOpenProjects(ProcessScanner.snapshot())
        let openLabels = Set(process.rolesByLabel.keys)
        let transcripts = indexer.snapshot(openLabels: openLabels, now: now)
        let composer = composerReader.snapshot(now: now)
        var fused = FusionEngine.fuse(
            process: process,
            transcripts: transcripts,
            composer: composer,
            alertQuiet: alertQuiet,
            manualNormal: manualNormal,
            now: now,
            filteredProjectID: filter,
            showClosedSessions: showClosed
        )
        fused.projects = gitSummaryReader.enrich(projects: fused.projects, snapshot: fused)
        fused.promptTargetProjectID = promptTargetProjectID

        let elapsed = Date().timeIntervalSince(started)
        let busyLabels = fused.projects
            .filter(\.activity.isBusy)
            .map(\.label)
            .sorted()
            .joined(separator: ",")
        let line = String(
            format: "scan %.0fms projects=%d feed=%d cursor=%d busy=%d labels=%@%@",
            elapsed * 1000,
            fused.projects.count,
            fused.feed.count,
            process.cursorProcessDetected ? 1 : 0,
            fused.kpi.busyCount,
            openLabels.sorted().joined(separator: ",") as NSString,
            forcePublish ? " [forced]" : ""
        )
        NSLog("[MeoCursor] %@", line)
        let crumb = URL(fileURLWithPath: "/tmp/meocursor-last-scan.txt")
        let body = line
            + "\nbusyLabels=\(busyLabels.isEmpty ? "-" : busyLabels)"
            + "\ncomposer=\(composer.busyLabels.sorted().joined(separator: ","))"
            + "\nprojects=\(fused.projects.map { "\($0.label):\($0.activity.shortLabel)" }.joined(separator: ","))"
            + "\ngrowth=\(transcripts.growingLabels.sorted().joined(separator: ","))"
            + "\nexec=\(process.rolesByLabel.keys.sorted().filter { process.rolesByLabel[$0]?.contains("agent-exec") == true }.joined(separator: ","))"
            + "\n"
        try? body.write(to: crumb, atomically: true, encoding: .utf8)

        publish(fused)
    }

    private func publish(_ next: PortalSnapshot) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.snapshot = next
            self.reconcileAutoContinue(for: next)
            self.onChange?(next)
        }
    }

    // MARK: - Auto-continue after agent error

    /// When a project is `.alert` (latest `turn_ended` status=error), schedule「继续」
    /// after `MCConfig.autoContinueOnErrorDelay`. Cancels if the project leaves alert first.
    /// If send did not clear the alert, verify + retry up to `autoContinueMaxAttempts`.
    private func reconcileAutoContinue(for snap: PortalSnapshot) {
        assert(Thread.isMainThread)
        guard Preferences.autoContinueOnError else {
            cancelAllAutoContinue()
            return
        }

        let alerting = snap.projects.filter(\.activity.isAlert)
        let alertIDs = Set(alerting.map(\.id))

        for id in Array(autoContinueWorkItems.keys) where !alertIDs.contains(id) {
            autoContinueWorkItems[id]?.cancel()
            autoContinueWorkItems[id] = nil
            writeAutoContinueCrumb("cancel \(id) (left alert)")
        }

        for project in alerting {
            let fingerprint = autoContinueFingerprint(for: project)
            if autoContinueDoneFingerprints.contains(fingerprint) { continue }
            if autoContinuePendingVerify.contains(fingerprint) { continue }
            if autoContinueWorkItems[project.id] != nil { continue }

            let attempts = autoContinueAttempts[fingerprint] ?? 0
            if attempts >= MCConfig.autoContinueMaxAttempts {
                autoContinueDoneFingerprints.insert(fingerprint)
                writeAutoContinueCrumb("give-up \(project.id) after \(attempts) attempts")
                continue
            }

            let delay: TimeInterval = attempts == 0
                ? MCConfig.autoContinueOnErrorDelay
                : MCConfig.autoContinueVerifyDelay
            let projectID = project.id
            let work = DispatchWorkItem { [weak self] in
                self?.fireAutoContinue(projectID: projectID, fingerprint: fingerprint)
            }
            autoContinueWorkItems[projectID] = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            writeAutoContinueCrumb(
                String(
                    format: "schedule %.0fs → %@ attempt=%d err=%@",
                    delay,
                    projectID,
                    attempts + 1,
                    TranscriptPreviewReader.abbreviate(project.activity.alertMessage ?? "", limit: 64)
                )
            )
            NSLog(
                "[MeoCursor] auto-continue scheduled in %.0fs → %@ (attempt %d)",
                delay,
                projectID,
                attempts + 1
            )
        }
    }

    private func fireAutoContinue(projectID: String, fingerprint: String) {
        assert(Thread.isMainThread)
        autoContinueWorkItems[projectID] = nil

        guard Preferences.autoContinueOnError else { return }
        guard let project = snapshot.projects.first(where: { $0.id == projectID }),
              project.activity.isAlert else {
            autoContinueDoneFingerprints.insert(fingerprint)
            writeAutoContinueCrumb("skip \(projectID) (cleared before send)")
            NSLog("[MeoCursor] auto-continue skipped (cleared): %@", projectID)
            return
        }
        guard autoContinueFingerprint(for: project) == fingerprint else {
            writeAutoContinueCrumb("skip \(projectID) (error changed)")
            NSLog("[MeoCursor] auto-continue skipped (error changed): %@", projectID)
            return
        }
        if autoContinueDoneFingerprints.contains(fingerprint) { return }

        let nextAttempt = (autoContinueAttempts[fingerprint] ?? 0) + 1
        autoContinueAttempts[fingerprint] = nextAttempt

        // Connection-failed chats: do NOT Escape (can dismiss the composer).
        // Longer settle so MeoCursor floating HUD does not eat ⌘V / Return.
        let options = CursorWindowFocuser.SendOptions(
            dismissFirst: false,
            selectAllBeforePaste: true,
            raiseSettle: 0.55
        )

        writeAutoContinueCrumb("send 「\(MCConfig.autoContinuePrompt)」 → \(projectID) #\(nextAttempt)")
        NSLog(
            "[MeoCursor] auto-continue send 「%@」 → %@ (#%d)",
            MCConfig.autoContinuePrompt,
            projectID,
            nextAttempt
        )

        if let err = sendPrompt(MCConfig.autoContinuePrompt, to: projectID, options: options) {
            writeAutoContinueCrumb("focus-fail \(projectID): \(err)")
            NSLog("[MeoCursor] auto-continue failed: %@", err)
            if err.contains("辅助功能") {
                AccessibilityPermission.forceGuideAfterDeniedSend()
            }
            var snap = snapshot
            snap.errorMessage = "自动「继续」失败：\(err)"
            snapshot = snap
            onChange?(snap)
            // Reschedule while still alerting (attempts already incremented).
            reconcileAutoContinue(for: snapshot)
            return
        }

        autoContinuePendingVerify.insert(fingerprint)
        // Focus looked OK, but paste/send is async — verify the alert actually cleared.
        DispatchQueue.main.asyncAfter(deadline: .now() + MCConfig.autoContinueVerifyDelay) { [weak self] in
            self?.verifyAutoContinue(projectID: projectID, fingerprint: fingerprint)
        }
    }

    private func verifyAutoContinue(projectID: String, fingerprint: String) {
        assert(Thread.isMainThread)
        autoContinuePendingVerify.remove(fingerprint)
        guard let project = snapshot.projects.first(where: { $0.id == projectID }) else {
            autoContinueDoneFingerprints.insert(fingerprint)
            return
        }
        if !project.activity.isAlert || autoContinueFingerprint(for: project) != fingerprint {
            autoContinueDoneFingerprints.insert(fingerprint)
            writeAutoContinueCrumb("verified-ok \(projectID)")
            NSLog("[MeoCursor] auto-continue verified (alert cleared): %@", projectID)
            return
        }

        let attempts = autoContinueAttempts[fingerprint] ?? 0
        writeAutoContinueCrumb("still-alert \(projectID) after #\(attempts) — will retry")
        NSLog("[MeoCursor] auto-continue still alerting %@ — retry", projectID)
        if attempts >= MCConfig.autoContinueMaxAttempts {
            autoContinueDoneFingerprints.insert(fingerprint)
            var snap = snapshot
            snap.errorMessage = "自动「继续」未生效（已重试 \(attempts) 次）：\(projectID)"
            snapshot = snap
            onChange?(snap)
            return
        }
        // Allow reconcile to schedule another attempt.
        reconcileAutoContinue(for: snapshot)
    }

    private func autoContinueFingerprint(for project: CursorProject) -> String {
        let msg = project.activity.alertMessage ?? ""
        let t = project.lastActivityAt.map { String(Int($0.timeIntervalSince1970)) } ?? "0"
        return "\(project.id)|\(t)|\(msg)"
    }

    private func cancelAllAutoContinue() {
        for (_, work) in autoContinueWorkItems {
            work.cancel()
        }
        autoContinueWorkItems.removeAll(keepingCapacity: true)
        autoContinuePendingVerify.removeAll(keepingCapacity: true)
    }

    private func writeAutoContinueCrumb(_ line: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        let body = "\(stamp)  \(line)\n"
        let url = URL(fileURLWithPath: "/tmp/meocursor-auto-continue.txt")
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            try? handle.seekToEnd()
            if let data = body.data(using: .utf8) {
                try? handle.write(contentsOf: data)
            }
        } else {
            try? body.write(to: url, atomically: true, encoding: .utf8)
        }
        NSLog("[MeoCursor] auto-continue %@", line)
    }
}
