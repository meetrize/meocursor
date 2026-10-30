import Foundation

/// Keeps the Mac from idle-sleeping while remote access is connected (via `caffeinate`).
final class SleepAssertion {
    private var process: Process?

    var isActive: Bool { process?.isRunning == true }

    func start() {
        guard process == nil else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
        // -i idle sleep, -s system sleep (AC), -d display (optional — we skip -d to save panel)
        p.arguments = ["-dims"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
            process = p
            NSLog("[MeoCursor] sleep assertion (caffeinate) started pid=%d", p.processIdentifier)
        } catch {
            NSLog("[MeoCursor] caffeinate failed: %@", error.localizedDescription)
            process = nil
        }
    }

    func stop() {
        guard let p = process else { return }
        p.terminate()
        process = nil
        NSLog("[MeoCursor] sleep assertion stopped")
    }

    deinit {
        stop()
    }
}
