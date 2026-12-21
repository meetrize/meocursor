import Foundation

/// Remembers a user「置为正常」dismissal so Fusion keeps `.idle` despite sticky
/// false「异常」/「刚停」/「忙碌」scans.
///
/// - Alert / stale / quiet-idle: suppress until a real `.busy` appears.
/// - Busy: hold the busy signature until it changes or the project leaves busy.
final class ManualNormalTracker {
    private var pending: Set<String> = []
    /// Suppress `.alert` / `.stale` (and re-alerts after quiet) until `.busy`.
    private var suppressNonBusy: Set<String> = []
    /// Force idle while this exact busy signature persists.
    private var heldBusy: [String: String] = [:]

    func reset() {
        pending.removeAll(keepingCapacity: true)
        suppressNonBusy.removeAll(keepingCapacity: true)
        heldBusy.removeAll(keepingCapacity: true)
    }

    /// Next fuse for this label installs a sticky normal override.
    func requestNormal(label: String) {
        pending.insert(label.lowercased())
    }

    /// Apply pending / held override. Mutates `activity` / `reasonTag` when forcing idle.
    func apply(
        label: String,
        activity: inout ProjectActivity,
        signature: String,
        reasonTag: inout String
    ) {
        let key = label.lowercased()

        if pending.remove(key) != nil {
            if case .busy = activity {
                heldBusy[key] = signature
            } else {
                heldBusy.removeValue(forKey: key)
            }
            // Always suppress alert/stale rebound — covers quiet-period idle at click time
            // (when alertQuiet was reset or confirm delay had not elapsed yet).
            suppressNonBusy.insert(key)
            if activity != .idle {
                activity = .idle
                reasonTag = "manual-normal"
            }
            return
        }

        if let busySig = heldBusy[key] {
            if case .busy = activity {
                if busySig == signature {
                    activity = .idle
                    reasonTag = "manual-normal"
                    return
                }
                // Different busy signal — release busy hold.
                heldBusy.removeValue(forKey: key)
            } else {
                heldBusy.removeValue(forKey: key)
            }
        }

        guard suppressNonBusy.contains(key) else { return }
        if case .busy = activity {
            // Real (or new) busy — stop suppressing so the card can show 忙碌.
            suppressNonBusy.remove(key)
            return
        }
        if activity != .idle {
            activity = .idle
            reasonTag = "manual-normal"
        }
    }

    func clear(label: String) {
        let key = label.lowercased()
        pending.remove(key)
        suppressNonBusy.remove(key)
        heldBusy.removeValue(forKey: key)
    }

    func retainOnly(labels: Set<String>) {
        let keep = Set(labels.map { $0.lowercased() })
        for key in pending where !keep.contains(key) {
            pending.remove(key)
        }
        for key in suppressNonBusy where !keep.contains(key) {
            suppressNonBusy.remove(key)
        }
        for key in heldBusy.keys where !keep.contains(key) {
            heldBusy.removeValue(forKey: key)
        }
    }

    /// Stable id for the fused state — used as the busy hold key.
    static func signature(
        activity: ProjectActivity,
        newestSessionID: String?,
        reasonTag: String
    ) -> String {
        let sid = newestSessionID ?? "-"
        switch activity {
        case .alert(let message):
            return "alert|\(sid)|\(message)"
        case .busy:
            return "busy|\(sid)|\(reasonTag)"
        case .stale:
            return "stale|\(sid)|\(reasonTag)"
        case .idle:
            return "idle|\(sid)"
        }
    }
}
