import Foundation

/// Tracks how long a project has continuously sat on a `turn_ended` error
/// **with no recovery activity**, as observed by MeoCursor's scan loop.
///
/// File mtime age is the wrong clock: a late scan can see a 15s-old
/// `deadline_exceeded` and flash「异常」while Cursor's account-switch already
/// resumed the turn. Only promote to `.alert` after this tracker accumulates
/// a quiet stretch ≥ `MCConfig.alertConfirmDelay`.
final class AlertQuietTracker {
    struct Entry {
        var fingerprint: String
        var quietSince: Date
    }

    /// lowercased label → observation
    private var entries: [String: Entry] = [:]

    func reset() {
        entries.removeAll(keepingCapacity: true)
    }

    /// Clear when the project is busy / recovered / no longer error-tailed.
    func clear(label: String) {
        entries.removeValue(forKey: label.lowercased())
    }

    /// Record continuous quiet on this error fingerprint.
    /// - Returns: seconds since quiet began for this fingerprint (0 if just started / reset).
    @discardableResult
    func noteQuietError(label: String, fingerprint: String, now: Date) -> TimeInterval {
        let key = label.lowercased()
        if let existing = entries[key], existing.fingerprint == fingerprint {
            return max(0, now.timeIntervalSince(existing.quietSince))
        }
        entries[key] = Entry(fingerprint: fingerprint, quietSince: now)
        return 0
    }

    /// Any recovery pulse (composer heartbeat, growth, …) restarts the quiet clock
    /// without clearing the fingerprint — so a brief resume that fails again
    /// still needs a fresh full quiet window before「异常」.
    func noteActivity(label: String, now: Date) {
        let key = label.lowercased()
        guard var existing = entries[key] else { return }
        existing.quietSince = now
        entries[key] = existing
    }

    /// Drop observations for labels that are no longer open.
    func retainOnly(labels: Set<String>) {
        let keep = Set(labels.map { $0.lowercased() })
        for key in entries.keys where !keep.contains(key) {
            entries.removeValue(forKey: key)
        }
    }
}
