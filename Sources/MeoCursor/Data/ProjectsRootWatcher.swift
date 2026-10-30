import Foundation
import CoreServices

/// Recursive FSEvents on `~/.cursor/projects` so Busy detection does not rely solely on the 1s timer
/// (timer can stall after long idle / App Nap / lid sleep).
final class ProjectsRootWatcher {
    private var stream: FSEventStreamRef?
    private let queue: DispatchQueue
    private var lastFire = Date.distantPast
    /// Coalesce bursty transcript appends into at most ~2 wakeups/sec for the scan pump.
    private let minInterval: TimeInterval = 0.4

    var onChange: (() -> Void)?

    init(queue: DispatchQueue) {
        self.queue = queue
    }

    func start(path: String) {
        stop()
        guard FileManager.default.fileExists(atPath: path) else { return }

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let paths = [path] as CFArray
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagFileEvents
                | kFSEventStreamCreateFlagUseCFTypes
                | kFSEventStreamCreateFlagNoDefer
        )
        guard let created = FSEventStreamCreate(
            kCFAllocatorDefault,
            { _, info, _, _, _, _ in
                guard let info else { return }
                let watcher = Unmanaged<ProjectsRootWatcher>.fromOpaque(info).takeUnretainedValue()
                watcher.handleEvents()
            },
            &context,
            paths,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.35,
            flags
        ) else {
            NSLog("[MeoCursor] FSEvents stream create failed for %@", path)
            return
        }

        stream = created
        FSEventStreamSetDispatchQueue(created, queue)
        guard FSEventStreamStart(created) else {
            NSLog("[MeoCursor] FSEvents stream start failed")
            FSEventStreamInvalidate(created)
            FSEventStreamRelease(created)
            stream = nil
            return
        }
        NSLog("[MeoCursor] FSEvents watching %@", path)
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    private func handleEvents() {
        let now = Date()
        guard now.timeIntervalSince(lastFire) >= minInterval else { return }
        lastFire = now
        onChange?()
    }

    deinit {
        stop()
    }
}
