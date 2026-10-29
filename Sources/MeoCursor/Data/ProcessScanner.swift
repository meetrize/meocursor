import Darwin
import Foundation

/// Enumerates Cursor extension-host processes via libproc + KERN_PROCARGS2.
/// Never spawns `ps` (can hang inside GUI apps). Never logs secrets.
enum ProcessScanner {
    struct HostHit: Equatable {
        var pid: pid_t
        var label: String
        var role: String
    }

    static func snapshot() -> WorkspaceProcessSnapshot {
        let hits = scanHosts()
        var roles: [String: Set<String>] = [:]
        for hit in hits {
            roles[hit.label, default: []].insert(hit.role)
        }
        let cursorRunning = !hits.isEmpty || detectAnyCursorProcess()
        return WorkspaceProcessSnapshot(
            rolesByLabel: roles,
            cursorProcessDetected: cursorRunning
        )
    }

    static func debugSummary() -> String {
        let snap = snapshot()
        let labels = snap.rolesByLabel.keys.sorted()
        let busy = labels.filter { snap.rolesByLabel[$0]?.contains("agent-exec") == true }
        return "open=\(labels) agent-exec=\(busy) cursor=\(snap.cursorProcessDetected)"
    }

    // MARK: - libproc

    private static let PROC_ALL_PIDS: UInt32 = 1

    private static func scanHosts() -> [HostHit] {
        var hits: [HostHit] = []
        for pid in allPIDs() {
            // Cheap name filter before reading full args.
            let name = processName(pid)
            guard name.localizedCaseInsensitiveContains("Cursor") else { continue }
            guard let env = readSafeCursorEnv(pid: pid) else { continue }
            guard let label = env.label, !label.isEmpty else { continue }
            hits.append(HostHit(pid: pid, label: label, role: env.role ?? "unknown"))
        }
        return hits
    }

    private static func detectAnyCursorProcess() -> Bool {
        for pid in allPIDs() {
            let name = processName(pid)
            if name.localizedCaseInsensitiveContains("Cursor") {
                return true
            }
            let path = processPath(pid)
            if path.contains("/Cursor.app/") { return true }
        }
        return false
    }

    private static func allPIDs() -> [pid_t] {
        var bytes = proc_listpids(PROC_ALL_PIDS, 0, nil, 0)
        guard bytes > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(bytes) / MemoryLayout<pid_t>.stride)
        bytes = pids.withUnsafeMutableBufferPointer { buf in
            proc_listpids(PROC_ALL_PIDS, 0, buf.baseAddress, Int32(bytes))
        }
        guard bytes > 0 else { return [] }
        let count = Int(bytes) / MemoryLayout<pid_t>.stride
        return Array(pids.prefix(count)).filter { $0 > 0 }
    }

    private static func processName(_ pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: 1024)
        let len = proc_name(pid, &buffer, UInt32(buffer.count))
        guard len > 0 else { return "" }
        return String(cString: buffer)
    }

    private static func processPath(_ pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let len = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard len > 0 else { return "" }
        return String(cString: buffer)
    }

    // MARK: - KERN_PROCARGS2

    private struct SafeCursorEnv {
        var label: String?
        var role: String?
    }

    private static func readSafeCursorEnv(pid: pid_t) -> SafeCursorEnv? {
        guard let strings = procArgsStrings(pid: pid) else { return nil }

        // Only care about extension-host workers.
        let isExtensionHost = strings.contains { $0.contains("extension-host") }
            || strings.contains { $0.hasPrefix(MCConfig.extensionHostRoleKey + "=") }
        guard isExtensionHost else { return nil }

        var env = SafeCursorEnv()
        for s in strings {
            if s.hasPrefix(MCConfig.workspaceLabelKey + "=") {
                env.label = String(s.dropFirst(MCConfig.workspaceLabelKey.count + 1))
            } else if s.hasPrefix(MCConfig.extensionHostRoleKey + "=") {
                env.role = String(s.dropFirst(MCConfig.extensionHostRoleKey.count + 1))
            }
        }
        if env.label == nil {
            env = parseTitleFallback(strings) ?? env
        }
        guard env.label != nil else { return nil }
        return env
    }

    private static func parseTitleFallback(_ strings: [String]) -> SafeCursorEnv? {
        for s in strings {
            guard s.contains("extension-host") else { continue }
            guard let roleOpen = s.range(of: "extension-host (") else { continue }
            let afterRole = s[roleOpen.upperBound...]
            guard let roleClose = afterRole.firstIndex(of: ")") else { continue }
            let role = String(afterRole[..<roleClose])
            var rest = afterRole[afterRole.index(after: roleClose)...]
                .trimmingCharacters(in: .whitespaces)
            if let bracket = rest.firstIndex(of: "[") {
                rest = String(rest[..<bracket]).trimmingCharacters(in: .whitespaces)
            }
            guard !rest.isEmpty else { continue }
            return SafeCursorEnv(label: rest, role: role)
        }
        return nil
    }

    private static func procArgsStrings(pid: pid_t) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size: Int = 0
        // Probe required size first (may fail; fall back to fixed buffer).
        _ = sysctl(&mib, u_int(mib.count), nil, &size, nil, 0)
        if size <= 0 || size > 1024 * 1024 {
            size = 128 * 1024
        }
        var buffer = [UInt8](repeating: 0, count: size)
        let rc = buffer.withUnsafeMutableBufferPointer { ptr -> Int32 in
            var sz = size
            return sysctl(&mib, u_int(mib.count), ptr.baseAddress, &sz, nil, 0)
        }
        guard rc == 0 else { return nil }

        guard buffer.count >= 4 else { return nil }
        var strings: [String] = []
        var index = 4
        var consecutiveNuls = 0
        while index < buffer.count {
            if buffer[index] == 0 {
                consecutiveNuls += 1
                index += 1
                if consecutiveNuls > 2, strings.count > 2 { break }
                continue
            }
            consecutiveNuls = 0
            let start = index
            while index < buffer.count, buffer[index] != 0 {
                index += 1
            }
            let slice = buffer[start..<index]
            if let s = String(bytes: slice, encoding: .utf8), !s.isEmpty, !looksSecret(s) {
                strings.append(s)
            }
            index += 1
            // Env block is enough once we have the keys we need.
            if strings.contains(where: { $0.hasPrefix(MCConfig.workspaceLabelKey + "=") }),
               strings.contains(where: { $0.hasPrefix(MCConfig.extensionHostRoleKey + "=") }) {
                break
            }
            if strings.count > 80 { break }
        }
        return strings
    }

    private static func looksSecret(_ s: String) -> Bool {
        let lower = s.lowercased()
        if lower.contains("api-key") || lower.contains("apikey") { return true }
        if lower.contains("crsr_") { return true }
        if lower.contains("secret=") || lower.contains("token=") { return true }
        if lower.hasPrefix("OPENAI_") || lower.hasPrefix("ANTHROPIC_") { return true }
        return false
    }
}
