import AppKit
import Foundation

/// Owns the scan pump and publishes immutable `PortalSnapshot` values to the UI.
final class PortalViewModel {
    private(set) var snapshot: PortalSnapshot
    var onChange: ((PortalSnapshot) -> Void)?

    private let indexer = TranscriptIndexer()
    private let clock: Clock
    private let workQueue = DispatchQueue(label: "com.meetrice.meocursor.scan", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var filteredProjectID: String?
    /// Survives feed-filter toggle; used by the bottom prompt composer.
    private var promptTargetProjectID: String?
    private var isScanning = false
    private var pendingRescan = false

    init(clock: Clock = SystemClock()) {
        self.clock = clock
        self.snapshot = .empty(now: clock.now())
    }

    func start() {
        filteredProjectID = nil
        startTimer()
        scanNow()
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    func forceScan() {
        pendingRescan = true
        scanNow()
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
        let result = CursorWindowFocuser.focusWorkspace(label: projectID)
        applyFocusResult(result, projectID: projectID)
        // First click: filter + focus. Same project again: clear filter (still re-focus IDE).
        if filteredProjectID == projectID {
            filteredProjectID = nil
        } else {
            filteredProjectID = projectID
        }
        // Defer portal redraw so AppKit UI churn doesn't fight Cursor for key window
        // while the AI composer is being focused.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
            self?.scanNow()
        }
    }

    /// Send a prompt into the selected project's Cursor AI input (paste + Return).
    @discardableResult
    func sendPrompt(_ text: String) -> String? {
        let target = promptTargetProjectID ?? filteredProjectID
        guard let target, !target.isEmpty else {
            lastFocusError = "请先在左侧点选一个项目"
            return lastFocusError
        }
        promptTargetProjectID = target
        let result = CursorWindowFocuser.sendPrompt(text, to: target)
        applyFocusResult(result, projectID: target)
        if case .focused = result {
            lastFocusError = nil
            return nil
        }
        return lastFocusError
    }

    private(set) var lastFocusError: String?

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
            lastFocusError = "未找到标题以「\(projectID)」开头的 Cursor 窗口"
        case .failed:
            lastFocusError = "操作失败"
        }
    }

    func revealInFinder(_ session: TranscriptSession) {
        NSWorkspace.shared.activateFileViewerSelecting([session.fileURL])
    }

    // MARK: - Timer

    private func startTimer() {
        let t = DispatchSource.makeTimerSource(queue: workQueue)
        t.schedule(deadline: .now() + MCConfig.refreshInterval, repeating: MCConfig.refreshInterval)
        t.setEventHandler { [weak self] in
            self?.scanNow()
        }
        timer = t
        t.resume()
    }

    // MARK: - Scan

    private func scanNow() {
        workQueue.async { [weak self] in
            guard let self else { return }
            if self.isScanning {
                self.pendingRescan = true
                return
            }
            self.isScanning = true
            self.pendingRescan = false
            defer {
                self.isScanning = false
                if self.pendingRescan {
                    self.scanNow()
                }
            }

            let started = Date()
            let filter = self.filteredProjectID
            let showClosed = Preferences.showClosedProjectSessions
            let now = self.clock.now()

            let process = ProcessScanner.snapshot()
            let openLabels = Set(process.rolesByLabel.keys)
            let transcripts = self.indexer.snapshot(openLabels: openLabels, now: now)
            var fused = FusionEngine.fuse(
                process: process,
                transcripts: transcripts,
                now: now,
                filteredProjectID: filter,
                showClosedSessions: showClosed
            )
            fused.promptTargetProjectID = self.promptTargetProjectID

            let elapsed = Date().timeIntervalSince(started)
            let busyLabels = fused.projects
                .filter(\.activity.isBusy)
                .map(\.label)
                .sorted()
                .joined(separator: ",")
            let line = String(
                format: "scan %.0fms projects=%d feed=%d cursor=%d busy=%d labels=%@",
                elapsed * 1000,
                fused.projects.count,
                fused.feed.count,
                process.cursorProcessDetected ? 1 : 0,
                fused.kpi.busyCount,
                openLabels.sorted().joined(separator: ",") as NSString
            )
            NSLog("[MeoCursor] %@", line)
            // Always write a breadcrumb so we can diagnose without Console.app.
            let crumb = URL(fileURLWithPath: "/tmp/meocursor-last-scan.txt")
            let body = line
                + "\nbusyLabels=\(busyLabels.isEmpty ? "-" : busyLabels)"
                + "\nprojects=\(fused.projects.map { "\($0.label):\($0.activity.shortLabel)" }.joined(separator: ","))"
                + "\n"
            try? body.write(to: crumb, atomically: true, encoding: .utf8)

            self.publish(fused)
        }
    }

    private func publish(_ next: PortalSnapshot) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.snapshot = next
            self.onChange?(next)
        }
    }
}
