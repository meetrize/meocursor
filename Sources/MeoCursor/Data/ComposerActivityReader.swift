import Foundation
import SQLite3

/// Busy signals from Cursor `state.vscdb` `composerData:*` (unified Agent / Cursor 3.30+).
///
/// Port of MeoLaunch `MLCursorActivityMonitor` composer path:
/// - Primary: `generatingBubbleIds` / `isContinuationInProgress` / fresh
///   `unfinishedRunAt`+checkpoint / early `chatGenerationUUID`
/// - NAL mapping: empty `workspaceIdentifier` → `composerHeaders.workspaceId` →
///   `workspaceMetadata.entries` (or `workspaceStorage/<id>/workspace.json`)
/// - Fallback: fresh `bubbleId` tool rows with `status:loading`
///
/// Only structural fields are read — never message bodies.
final class ComposerActivityReader {
    struct LabelInfo: Equatable {
        var reason: String
        var kind: String
        var ageSeconds: Double
    }

    struct Snapshot: Equatable {
        /// Lowercased project labels currently Busy (incl. hangover).
        var busyLabels: Set<String>
        /// Lowercased label → debug info from the last DB pass.
        var infos: [String: LabelInfo]
        /// True when the DB was opened and queried (even if zero busy).
        var didRead: Bool
    }

    private var dbMtime: TimeInterval = 0
    private var dbSize: Int64 = 0
    private var walMtime: TimeInterval = 0
    private var walSize: Int64 = 0
    private var lastReadAt: TimeInterval = 0
    private var cachedBusyLabels: Set<String> = []
    private var cachedInfos: [String: LabelInfo] = [:]
    private var busyUntil: [String: TimeInterval] = [:]
    private var workspaceLabelsById: [String: String] = [:]

    /// Drop mtime/size cache so the next snapshot re-queries `state.vscdb`.
    func resetCache() {
        dbMtime = 0
        dbSize = 0
        walMtime = 0
        walSize = 0
        lastReadAt = 0
    }

    func snapshot(now: Date = Date()) -> Snapshot {
        let nowTs = now.timeIntervalSince1970
        let dbURL = MCConfig.globalStateDB
        let dbPath = dbURL.path
        let fm = FileManager.default

        guard fm.fileExists(atPath: dbPath) else {
            cachedBusyLabels = []
            cachedInfos = [:]
            workspaceLabelsById = [:]
            busyUntil.removeAll(keepingCapacity: true)
            return Snapshot(busyLabels: [], infos: [:], didRead: false)
        }

        let dbAttrs = try? fm.attributesOfItem(atPath: dbPath)
        let curMtime = (dbAttrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let curSize = (dbAttrs?[.size] as? NSNumber)?.int64Value ?? 0
        let walPath = dbPath + "-wal"
        var curWalMtime: TimeInterval = 0
        var curWalSize: Int64 = 0
        var hasWal = false
        if fm.fileExists(atPath: walPath) {
            hasWal = true
            let walAttrs = try? fm.attributesOfItem(atPath: walPath)
            curWalMtime = (walAttrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            curWalSize = (walAttrs?[.size] as? NSNumber)?.int64Value ?? 0
        }

        var changed = curMtime != dbMtime || curSize != dbSize
        if hasWal {
            changed = changed || curWalMtime != walMtime || curWalSize != walSize
        } else if walMtime != 0 || walSize != 0 {
            changed = true
        }
        let stale = (nowTs - lastReadAt) >= 2.0
        if changed || stale || lastReadAt <= 0 {
            dbMtime = curMtime
            dbSize = curSize
            walMtime = hasWal ? curWalMtime : 0
            walSize = hasWal ? curWalSize : 0
            lastReadAt = nowTs
            loadComposerBusy(dbPath: dbPath, now: nowTs)
        }

        var busy = Set<String>()
        for label in cachedBusyLabels {
            busy.insert(label)
            busyUntil[label] = nowTs + MCConfig.composerHangover
        }
        for (label, until) in busyUntil {
            if nowTs <= until {
                busy.insert(label)
            } else {
                busyUntil.removeValue(forKey: label)
            }
        }

        return Snapshot(busyLabels: busy, infos: cachedInfos, didRead: true)
    }

    // MARK: - DB load

    private func loadComposerBusy(dbPath: String, now: TimeInterval) {
        var db: OpaquePointer?
        guard sqlite3_open_v2(
            dbPath,
            &db,
            SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX,
            nil
        ) == SQLITE_OK, let db else {
            if db != nil { sqlite3_close(db) }
            return
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 80)

        let labelsById = workspaceLabelsById(from: db)
        workspaceLabelsById = labelsById

        let joinedSQL = """
            SELECT c.key,
             json_extract(c.value,'$.status'),
             json_extract(c.value,'$.unfinishedRunAt'),
             json_extract(c.value,'$.chatGenerationUUID'),
             json_extract(c.value,'$.isContinuationInProgress'),
             json_extract(c.value,'$.lastUpdatedAt'),
             json_extract(c.value,'$.conversationCheckpointLastUpdatedAt'),
             json_extract(c.value,'$.workspaceIdentifier.uri.path'),
             json_extract(c.value,'$.workspaceIdentifier.uri.fsPath'),
             json_extract(c.value,'$.generatingBubbleIds'),
             json_extract(c.value,'$.composerId'),
             h.workspaceId
             FROM cursorDiskKV c
             LEFT JOIN composerHeaders h
               ON h.composerId = coalesce(json_extract(c.value,'$.composerId'), substr(c.key, 14))
             WHERE c.key LIKE 'composerData:%'
            """
        let legacySQL = """
            SELECT key,
             json_extract(value,'$.status'),
             json_extract(value,'$.unfinishedRunAt'),
             json_extract(value,'$.chatGenerationUUID'),
             json_extract(value,'$.isContinuationInProgress'),
             json_extract(value,'$.lastUpdatedAt'),
             json_extract(value,'$.conversationCheckpointLastUpdatedAt'),
             json_extract(value,'$.workspaceIdentifier.uri.path'),
             json_extract(value,'$.workspaceIdentifier.uri.fsPath'),
             json_extract(value,'$.generatingBubbleIds'),
             json_extract(value,'$.composerId'),
             NULL
             FROM cursorDiskKV WHERE key LIKE 'composerData:%'
            """

        var stmt: OpaquePointer?
        var prepared = sqlite3_prepare_v2(db, joinedSQL, -1, &stmt, nil) == SQLITE_OK
        if !prepared {
            prepared = sqlite3_prepare_v2(db, legacySQL, -1, &stmt, nil) == SQLITE_OK
        }
        guard prepared, let stmt else { return }
        defer { sqlite3_finalize(stmt) }

        var busy = Set<String>()
        var infos: [String: LabelInfo] = [:]
        let nowMs = now * 1000.0
        let activeMs = MCConfig.composerActiveWindow * 1000.0

        while sqlite3_step(stmt) == SQLITE_ROW {
            let status = columnText(stmt, 1) ?? ""
            let unfinished = columnDoubleOrNaN(stmt, 2)
            let chatGen = columnText(stmt, 3)
            let cont = sqlite3_column_type(stmt, 4) == SQLITE_NULL ? 0 : sqlite3_column_int(stmt, 4)
            let last = columnDoubleOrNaN(stmt, 5)
            let ckpt = columnDoubleOrNaN(stmt, 6)
            var pathText = columnText(stmt, 7)
            if pathText?.isEmpty != false {
                pathText = columnText(stmt, 8)
            }
            let gens = columnText(stmt, 9)
            let workspaceId = columnText(stmt, 11)

            guard let label = labelForComposer(
                pathText: pathText,
                workspaceId: workspaceId,
                labelsById: labelsById
            ) else { continue }

            let hasGens = jsonArrayLooksNonEmpty(gens)
            let hasUnfinished = !unfinished.isNaN
            let hasChatGen = !(chatGen?.isEmpty ?? true)

            var activity = Double.nan
            if !ckpt.isNaN { activity = ckpt }
            if !last.isNaN && (activity.isNaN || last > activity) { activity = last }
            let freshActivity =
                !activity.isNaN
                && (nowMs - activity) <= activeMs
                && (nowMs - activity) >= -5000.0

            let terminalCompleted = status == "completed"
            let terminalNone = status == "none" || status.isEmpty
            var composerBusy = false
            if !terminalCompleted {
                if hasGens || cont != 0 {
                    composerBusy = true
                } else if hasUnfinished && freshActivity {
                    composerBusy = true
                } else if hasChatGen && freshActivity && !terminalNone
                    && !ckpt.isNaN && !last.isNaN && ckpt > last + 250.0
                {
                    composerBusy = true
                }
            }

            let age = activity.isNaN ? -1.0 : (nowMs - activity) / 1000.0
            if composerBusy {
                busy.insert(label)
                let reason: String =
                    hasGens ? "composer-generating"
                    : (hasUnfinished ? "composer-unfinished" : "composer-generation")
                let prev = infos[label]
                let replace = prev == nil || prev?.reason == "idle" || (prev?.ageSeconds ?? .infinity) > age
                if replace {
                    infos[label] = LabelInfo(
                        reason: reason,
                        kind: status.isEmpty ? "none" : status,
                        ageSeconds: age
                    )
                }
            } else if infos[label] == nil && !busy.contains(label) {
                infos[label] = LabelInfo(
                    reason: "idle",
                    kind: status.isEmpty ? "none" : status,
                    ageSeconds: age
                )
            }
        }

        // Tool-loading bubbles: only when composerData did not already mark Busy.
        if busy.isEmpty {
            let loading = labelsForLoadingToolBubbles(db: db, labelsById: labelsById, now: now)
            for (label, kind) in loading {
                busy.insert(label)
                var info = infos[label] ?? LabelInfo(reason: "idle", kind: kind, ageSeconds: -1)
                info.reason = "composer-tool-loading"
                info.kind = kind
                infos[label] = info
            }
        }

        cachedBusyLabels = busy
        cachedInfos = infos
    }

    // MARK: - Loading tool bubbles

    private func labelsForLoadingToolBubbles(
        db: OpaquePointer,
        labelsById: [String: String],
        now: TimeInterval
    ) -> [String: String] {
        let sql = """
            SELECT key,
             json_extract(value,'$.createdAt'),
             json_extract(value,'$.toolFormerData.status')
             FROM cursorDiskKV
             WHERE key LIKE 'bubbleId:%'
               AND key LIKE '%/t:%'
               AND value LIKE '%"status":"loading"%'
             LIMIT ?
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return [:]
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, 40)

        var composerIds = Set<String>()
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let key = columnText(stmt, 0) else { continue }
            if let toolStatus = columnText(stmt, 2), !toolStatus.isEmpty, toolStatus != "loading" {
                continue
            }
            let created = columnText(stmt, 1)
            if ageOfISO8601(created, now: now) > MCConfig.composerLoadingMaxAge { continue }
            // bubbleId:<composerId>:<bubble...>
            let parts = key.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
            if parts.count >= 3, !parts[1].isEmpty {
                composerIds.insert(String(parts[1]))
            }
        }
        guard !composerIds.isEmpty else { return [:] }

        let mapSQL = """
            SELECT json_extract(c.value,'$.status'),
             coalesce(json_extract(c.value,'$.workspaceIdentifier.uri.path'),
                      json_extract(c.value,'$.workspaceIdentifier.uri.fsPath')),
             json_extract(c.value,'$.unfinishedRunAt'),
             json_extract(c.value,'$.conversationCheckpointLastUpdatedAt'),
             json_extract(c.value,'$.lastUpdatedAt'),
             h.workspaceId
             FROM cursorDiskKV c
             LEFT JOIN composerHeaders h ON h.composerId = ?
             WHERE c.key = ?
            """
        let legacyMapSQL = """
            SELECT json_extract(value,'$.status'),
             coalesce(json_extract(value,'$.workspaceIdentifier.uri.path'),
                      json_extract(value,'$.workspaceIdentifier.uri.fsPath')),
             json_extract(value,'$.unfinishedRunAt'),
             json_extract(value,'$.conversationCheckpointLastUpdatedAt'),
             json_extract(value,'$.lastUpdatedAt'),
             NULL
             FROM cursorDiskKV WHERE key = ?
            """

        var mapStmt: OpaquePointer?
        var joined = sqlite3_prepare_v2(db, mapSQL, -1, &mapStmt, nil) == SQLITE_OK
        if !joined {
            joined = false
            guard sqlite3_prepare_v2(db, legacyMapSQL, -1, &mapStmt, nil) == SQLITE_OK else {
                return [:]
            }
        }
        guard let mapStmt else { return [:] }
        defer { sqlite3_finalize(mapStmt) }

        let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        let nowMs = now * 1000.0
        let activeMs = MCConfig.composerActiveWindow * 1000.0
        var out: [String: String] = [:]

        for cid in composerIds {
            let key = "composerData:" + cid
            sqlite3_reset(mapStmt)
            sqlite3_clear_bindings(mapStmt)
            if joined {
                cid.withCString { sqlite3_bind_text(mapStmt, 1, $0, -1, SQLITE_TRANSIENT) }
                key.withCString { sqlite3_bind_text(mapStmt, 2, $0, -1, SQLITE_TRANSIENT) }
            } else {
                key.withCString { sqlite3_bind_text(mapStmt, 1, $0, -1, SQLITE_TRANSIENT) }
            }
            guard sqlite3_step(mapStmt) == SQLITE_ROW else { continue }

            let composerStatus = columnText(mapStmt, 0) ?? ""
            if composerStatus == "completed" { continue }

            let hasUnfinished = sqlite3_column_type(mapStmt, 2) != SQLITE_NULL
            let ckpt = columnDoubleOrNaN(mapStmt, 3)
            let last = columnDoubleOrNaN(mapStmt, 4)
            var activity = Double.nan
            if !ckpt.isNaN { activity = ckpt }
            if !last.isNaN && (activity.isNaN || last > activity) { activity = last }
            let fresh = !activity.isNaN && (nowMs - activity) <= activeMs
            if !hasUnfinished && !fresh { continue }

            let pathText = columnText(mapStmt, 1)
            let workspaceId = columnText(mapStmt, 5)
            if let label = labelForComposer(
                pathText: pathText,
                workspaceId: workspaceId,
                labelsById: labelsById
            ) {
                out[label] = "loading"
            }
        }
        return out
    }

    // MARK: - Workspace id → label

    private func workspaceLabelsById(from db: OpaquePointer) -> [String: String] {
        let sql = "SELECT value FROM ItemTable WHERE key = 'workspaceMetadata.entries' LIMIT 1"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return [:]
        }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return [:] }

        let data: Data?
        if let blob = sqlite3_column_blob(stmt, 0) {
            let len = Int(sqlite3_column_bytes(stmt, 0))
            data = Data(bytes: blob, count: len)
        } else if let cStr = sqlite3_column_text(stmt, 0) {
            data = String(cString: cStr).data(using: .utf8)
        } else {
            data = nil
        }
        guard let data, !data.isEmpty,
              let obj = try? JSONSerialization.jsonObject(with: data)
        else { return [:] }

        let entries: [[String: Any]]
        if let dict = obj as? [String: Any], let arr = dict["entries"] as? [[String: Any]] {
            entries = arr
        } else if let arr = obj as? [[String: Any]] {
            entries = arr
        } else {
            return [:]
        }

        var out: [String: String] = [:]
        for entry in entries {
            guard let wid = entry["workspaceId"] as? String, !wid.isEmpty else { continue }
            var folder: String?
            if let folderUri = entry["folderUri"] as? String { folder = folderUri }
            if folder?.isEmpty != false, let display = entry["displayPath"] as? String {
                folder = display
            }
            if folder?.isEmpty != false, let paths = entry["paths"] as? [[String: Any]],
               let first = paths.first
            {
                if let uri = first["uri"] as? [String: Any] {
                    folder = (uri["path"] as? String) ?? (uri["fsPath"] as? String)
                }
                if folder?.isEmpty != false, let dp = first["displayPath"] as? String {
                    folder = dp
                }
            }
            if let label = labelFromWorkspacePath(folder) {
                out[wid] = label
            }
        }
        return out
    }

    private func labelForComposer(
        pathText: String?,
        workspaceId: String?,
        labelsById: [String: String]
    ) -> String? {
        if let label = labelFromWorkspacePath(pathText) { return label }
        guard let workspaceId, !workspaceId.isEmpty,
              workspaceId != "empty-window",
              workspaceId != "no-workspace"
        else { return nil }
        if let mapped = labelsById[workspaceId], !mapped.isEmpty { return mapped }

        let jsonURL = MCConfig.workspaceStorageRoot
            .appendingPathComponent(workspaceId, isDirectory: true)
            .appendingPathComponent("workspace.json")
        guard let data = try? Data(contentsOf: jsonURL),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        let folder = (dict["folder"] as? String) ?? (dict["workspace"] as? String)
        return labelFromWorkspacePath(folder)
    }

    private func labelFromWorkspacePath(_ path: String?) -> String? {
        guard var normalized = path, !normalized.isEmpty else { return nil }
        if normalized.hasPrefix("file://") {
            if let url = URL(string: normalized), !url.path.isEmpty {
                normalized = url.path
            } else {
                normalized = String(normalized.dropFirst("file://".count))
            }
        }
        let trimmed = normalized.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let last = (trimmed as NSString).lastPathComponent.lowercased()
        return last.isEmpty ? nil : last
    }

    // MARK: - Helpers

    private func jsonArrayLooksNonEmpty(_ text: String?) -> Bool {
        guard let text, text.count >= 3 else { return false }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "[]" || trimmed == "null" { return false }
        return trimmed.hasPrefix("[")
    }

    private func ageOfISO8601(_ text: String?, now: TimeInterval) -> TimeInterval {
        guard let text, text.count >= 20 else { return .infinity }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        guard let date = fractional.date(from: text) ?? plain.date(from: text) else {
            return .infinity
        }
        return now - date.timeIntervalSince1970
    }

    private func columnText(_ stmt: OpaquePointer, _ idx: Int32) -> String? {
        guard sqlite3_column_type(stmt, idx) != SQLITE_NULL,
              let cStr = sqlite3_column_text(stmt, idx)
        else { return nil }
        return String(cString: cStr)
    }

    private func columnDoubleOrNaN(_ stmt: OpaquePointer, _ idx: Int32) -> Double {
        guard sqlite3_column_type(stmt, idx) != SQLITE_NULL else { return .nan }
        return sqlite3_column_double(stmt, idx)
    }
}
