import Foundation

final class TranscriptIndexer {
    private var samples: [String: FileSample] = [:] // path → last sample
    private let clock: Clock

    init(clock: Clock = SystemClock()) {
        self.clock = clock
    }

    /// Drop growth baselines so the next snapshot re-evaluates Busy from current file state.
    func resetSamples() {
        samples.removeAll(keepingCapacity: true)
    }

    func snapshot(openLabels: Set<String>, now: Date = Date()) -> TranscriptIndexSnapshot {
        let root = MCConfig.projectsRoot
        let fm = FileManager.default

        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else {
            return TranscriptIndexSnapshot(
                sessions: [],
                sessionsByLabel: [:],
                growingLabels: [],
                scanError: "无法读取会话目录：\(root.path)"
            )
        }

        let files: [URL]
        do {
            files = try collectTranscriptFiles(root: root)
        } catch {
            return TranscriptIndexSnapshot(
                sessions: [],
                sessionsByLabel: [:],
                growingLabels: [],
                scanError: error.localizedDescription
            )
        }

        var sessions: [TranscriptSession] = []
        var growingLabels = Set<String>()
        var byLabel: [String: [TranscriptSession]] = [:]
        var growthHints: [String] = []

        var bySlug: [String: [(url: URL, size: Int64, mtime: Date)]] = [:]
        for url in files {
            guard let slug = PathSlug.projectSlug(fromTranscriptFile: url) else { continue }
            let values = (try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]))
            let size = Int64(values?.fileSize ?? 0)
            let mtime = values?.contentModificationDate ?? .distantPast
            bySlug[slug, default: []].append((url, size, mtime))
        }

        // Side-channel activity (tools / terminals / AgentStores / parentless sessions)
        // — earlier Busy than transcript flush; sustains Busy after premature turn_ended.
        var sideHotBySlug: [String: String] = [:] // slug → reason tag
        let slugsToProbe = Set(bySlug.keys).union(openProjectSlugs(root: root, openLabels: openLabels))
        for slug in slugsToProbe {
            let projectDir = root.appendingPathComponent(slug, isDirectory: true)
            if let reason = sideActivityReason(projectDir: projectDir, now: now) {
                sideHotBySlug[slug] = reason
            }
        }

        for (slug, entries) in bySlug {
            let sorted = entries.sorted { $0.mtime > $1.mtime }
            let limited = Array(sorted.prefix(MCConfig.maxSessionsPerProject))
            let label = PathSlug.resolveLabel(slug: slug, openLabels: openLabels)
            let sideReason = sideHotBySlug[slug]
            let sideHot = sideReason != nil
            // Do not insert growingLabels from sideHot here — wait until transcript
            // turns are classified, then only sustain Busy for live turns.

            for entry in limited {
                let pathKey = entry.url.path
                let prev = samples[pathKey]

                let age = now.timeIntervalSince(entry.mtime)
                let tail = TranscriptTailReader.inspect(url: entry.url)
                let sizeGrew = prev.map { entry.size > $0.size } ?? false
                let mtimeGrew = prev.map { entry.mtime > $0.mtime } ?? false
                let sampleGap = prev.map { now.timeIntervalSince($0.sampledAt) } ?? .infinity
                let delta = sizeGrew || mtimeGrew
                let endedAnchor = prev?.sizeAtTurnEnded
                let incomplete = tail.hasIncompleteTrailer
                let inspectOK = tail.lastLineKind != "error" && tail.lastLineKind != "missing"

                // --- Busy signals ---
                //
                // Soft-ended: complete assistant tail that has been *quiet* long enough.
                // Do NOT soft-end merely because the last complete line is assistant —
                // streaming chats emit many complete assistant rows; on first launch
                // there is also no size delta yet, which previously forced Idle mid-chat.
                let softEndedAssistant =
                    inspectOK
                    && !tail.sawTurnEnded
                    && !incomplete
                    && !delta
                    && tail.lastLineKind == "assistant"
                    && age > MCConfig.assistantSoftEndGrace

                // Fresh assistant activity (still streaming or just finished a chunk).
                let recentAssistant =
                    inspectOK
                    && !tail.sawTurnEnded
                    && !softEndedAssistant
                    && tail.lastLineKind == "assistant"
                    && age <= MCConfig.assistantSoftEndGrace

                // Waiting for the model: last complete line is user.
                let awaitingReply =
                    inspectOK
                    && !tail.sawTurnEnded
                    && !softEndedAssistant
                    && tail.lastLineKind == "user"
                    && age <= MCConfig.openTurnSoftWindow

                let openTurn =
                    inspectOK
                    && !tail.sawTurnEnded
                    && !softEndedAssistant
                    && (
                        awaitingReply
                        || recentAssistant
                        || incomplete
                        // Side tools sustain user-wait or still-fresh assistant turns.
                        || (sideHot && (
                            tail.lastLineKind == "user"
                            || recentAssistant
                            || incomplete
                        ))
                    )

                let hotGrowth =
                    inspectOK
                    && !tail.sawTurnEnded
                    && !softEndedAssistant
                    && delta
                    && age <= MCConfig.growingWindow
                let catchUpGrowth =
                    inspectOK
                    && !tail.sawTurnEnded
                    && !softEndedAssistant
                    && delta
                    && sampleGap >= MCConfig.catchUpSampleGap
                    && age <= MCConfig.activeTurnWindow

                // After turn_ended: incomplete next line OR size past ended anchor ⇒ Busy.
                let postEndedGrowth =
                    tail.sawTurnEnded
                    && (
                        incomplete
                        || (
                            delta
                            && (endedAnchor.map { entry.size > $0 } ?? false)
                            && age <= MCConfig.growingWindow
                        )
                    )

                let bufferingAfterEnd = tail.sawTurnEnded && incomplete
                let justGrew = hotGrowth || catchUpGrowth || postEndedGrowth || bufferingAfterEnd
                let growing: Bool
                if softEndedAssistant {
                    growing = false
                } else if tail.sawTurnEnded {
                    growing = postEndedGrowth || bufferingAfterEnd
                } else if !inspectOK {
                    growing = false
                } else {
                    growing = openTurn || hotGrowth || catchUpGrowth || incomplete
                }

                let nextEndedSize: Int64? = {
                    if (tail.sawTurnEnded || softEndedAssistant) && !incomplete {
                        return entry.size
                    }
                    // Keep prior anchor while the next line is still buffering.
                    if tail.sawTurnEnded {
                        return endedAnchor ?? entry.size
                    }
                    return nil
                }()

                samples[pathKey] = FileSample(
                    size: entry.size,
                    mtime: entry.mtime,
                    sampledAt: now,
                    sizeAtTurnEnded: nextEndedSize
                )

                if growing {
                    growingLabels.insert(label)
                    if openLabels.contains(label) {
                        let flags = [
                            openTurn ? "open" : nil,
                            recentAssistant ? "asst" : nil,
                            hotGrowth ? "hot" : nil,
                            catchUpGrowth ? "catchup" : nil,
                            postEndedGrowth ? "pastEnded" : nil,
                            incomplete ? "partial" : nil,
                            sideReason.map { "side(\($0))" },
                        ].compactMap { $0 }.joined(separator: "+")
                        growthHints.append(
                            "\(label):\(flags):age=\(Int(age))s:gap=\(prev == nil ? -1 : Int(sampleGap))s:ended=\(tail.sawTurnEnded ? 1 : 0):kind=\(tail.lastLineKind)"
                        )
                    }
                }

                let turnStatus = resolveTurnStatus(
                    growing: growing,
                    openTurn: openTurn,
                    justGrew: justGrew,
                    incomplete: incomplete,
                    age: age,
                    sawEnded: softEndedAssistant || tail.sawTurnEnded,
                    inspectOK: inspectOK,
                    softEndedAssistant: softEndedAssistant
                )

                let session = TranscriptSession(
                    id: PathSlug.sessionID(fromTranscriptFile: entry.url),
                    projectLabel: label,
                    projectSlug: slug,
                    fileURL: entry.url,
                    byteSize: entry.size,
                    modifiedAt: entry.mtime,
                    turnStatus: turnStatus,
                    endedStatus: tail.endedStatus,
                    projectCurrentlyOpen: openLabels.contains(label)
                )
                sessions.append(session)
                byLabel[label, default: []].append(session)
            }
        }

        // Subagent jsonl growth (not shown in feed) — parent may be silent/missing.
        for url in collectSubagentTranscriptFiles(root: root) {
            guard let slug = PathSlug.projectSlug(fromTranscriptFile: url) else { continue }
            let label = PathSlug.resolveLabel(slug: slug, openLabels: openLabels)
            guard openLabels.contains(label) else { continue }
            let values = (try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]))
            let size = Int64(values?.fileSize ?? 0)
            let mtime = values?.contentModificationDate ?? .distantPast
            let pathKey = "sub:" + url.path
            let prev = samples[pathKey]
            let age = now.timeIntervalSince(mtime)
            let tail = TranscriptTailReader.inspect(url: url)
            let sizeGrew = prev.map { size > $0.size } ?? false
            let mtimeGrew = prev.map { mtime > $0.mtime } ?? false
            let delta = sizeGrew || mtimeGrew
            let incomplete = tail.hasIncompleteTrailer
            let inspectOK = tail.lastLineKind != "error" && tail.lastLineKind != "missing"
            let softEnded =
                inspectOK
                && !tail.sawTurnEnded
                && !incomplete
                && !delta
                && tail.lastLineKind == "assistant"
                && age > MCConfig.assistantSoftEndGrace
            let recentAssistant =
                inspectOK
                && !tail.sawTurnEnded
                && !softEnded
                && tail.lastLineKind == "assistant"
                && age <= MCConfig.assistantSoftEndGrace
            let openTurn =
                inspectOK
                && !tail.sawTurnEnded
                && !softEnded
                && (
                    (tail.lastLineKind == "user" && age <= MCConfig.openTurnSoftWindow)
                    || recentAssistant
                    || incomplete
                    || (sideHotBySlug[slug] != nil && (
                        tail.lastLineKind == "user" || recentAssistant
                    ))
                )
            let hot =
                (!softEnded && inspectOK && !tail.sawTurnEnded && delta && age <= MCConfig.growingWindow)
                || incomplete
                || (tail.sawTurnEnded && incomplete)
            samples[pathKey] = FileSample(
                size: size,
                mtime: mtime,
                sampledAt: now,
                sizeAtTurnEnded: (tail.sawTurnEnded || softEnded) && !incomplete ? size : prev?.sizeAtTurnEnded
            )
            if openTurn || hot {
                growingLabels.insert(label)
                if !growthHints.contains(where: { $0.hasPrefix("\(label):") }) {
                    growthHints.append(
                        "\(label):subagent:age=\(Int(age))s:ended=\(tail.sawTurnEnded || softEnded ? 1 : 0):kind=\(tail.lastLineKind)"
                    )
                }
            }
        }

        // Side-channels alone must not flip a project Busy when every transcript for
        // that label looks soft-ended / idle — otherwise background `npm start` sticks Busy.
        for (slug, reason) in sideHotBySlug {
            let label = PathSlug.resolveLabel(slug: slug, openLabels: openLabels)
            guard openLabels.contains(label) else { continue }
            let labelSessions = byLabel[label] ?? []
            let anyLiveTurn = labelSessions.contains { $0.turnStatus == .streaming }
            guard anyLiveTurn || labelSessions.isEmpty else { continue }
            growingLabels.insert(label)
            if !growthHints.contains(where: { $0.hasPrefix("\(label):") }) {
                growthHints.append("\(label):side(\(reason)):age=0s:gap=-1s:ended=0:kind=side")
            }
        }

        let crumbExtra = URL(fileURLWithPath: "/tmp/meocursor-growth.txt")
        let body = growthHints.isEmpty
            ? "-\n"
            : growthHints.sorted().joined(separator: "\n") + "\n"
        try? body.write(to: crumbExtra, atomically: true, encoding: .utf8)

        sessions.sort { $0.modifiedAt > $1.modifiedAt }
        let feed = Array(sessions.prefix(MCConfig.feedLimit)).map { s -> TranscriptSession in
            var copy = s
            copy.projectCurrentlyOpen = openLabels.contains(s.projectLabel)
            // Only enrich visible feed rows (keeps scan cheap).
            let preview = TranscriptPreviewReader.preview(
                url: copy.fileURL,
                size: copy.byteSize,
                mtime: copy.modifiedAt
            )
            copy.lastPrompt = preview.prompt
            copy.lastAnswer = preview.answer
            return copy
        }

        return TranscriptIndexSnapshot(
            sessions: feed,
            sessionsByLabel: byLabel,
            growingLabels: growingLabels,
            scanError: nil
        )
    }

    private func resolveTurnStatus(
        growing: Bool,
        openTurn: Bool,
        justGrew: Bool,
        incomplete: Bool,
        age: TimeInterval,
        sawEnded: Bool,
        inspectOK: Bool,
        softEndedAssistant: Bool
    ) -> TurnStatus {
        if !inspectOK {
            // Don't invent an open turn from a decode failure (historical false-Busy).
            return .idleUnknown
        }
        if softEndedAssistant {
            return .ended
        }
        if sawEnded && !justGrew && !incomplete {
            return .ended
        }
        if openTurn || justGrew || incomplete || growing {
            return .streaming
        }
        if sawEnded {
            return .ended
        }
        // Quiet non-ended tails are idle — do not keep streaming for staleWindow age alone.
        return .idleUnknown
    }

    /// Human-readable side-channel hit, or nil when quiet.
    private func sideActivityReason(projectDir: URL, now: Date) -> String? {
        if let r = recentToolOrTerminalActivity(projectDir: projectDir, now: now) {
            return r
        }
        if hasRunningTerminal(projectDir: projectDir, now: now) {
            return "term-run"
        }
        if hasHotAgentStore(projectDir: projectDir, now: now) {
            return "agent-store"
        }
        if hasParentlessActiveSession(projectDir: projectDir, now: now) {
            return "parentless"
        }
        return nil
    }

    /// Recent writes under `agent-tools` only.
    /// Terminals are not judged by mtime alone (finished agent shells keep updating metadata).
    private func recentToolOrTerminalActivity(projectDir: URL, now: Date) -> String? {
        let fm = FileManager.default
        let dir = projectDir.appendingPathComponent("agent-tools", isDirectory: true)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else {
            return nil
        }
        guard let files = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        for file in files {
            let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey])
            guard values?.isRegularFile == true else { continue }
            let mtime = values?.contentModificationDate ?? .distantPast
            if now.timeIntervalSince(mtime) <= MCConfig.sideActivityWindow {
                return "agent-tools"
            }
        }
        return nil
    }

    /// Cursor terminal snapshot still actively running (fresh output).
    private func hasRunningTerminal(projectDir: URL, now: Date) -> Bool {
        let dir = projectDir.appendingPathComponent("terminals", isDirectory: true)
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else {
            return false
        }
        guard let files = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return false }

        for file in files {
            guard file.pathExtension.lowercased() == "txt" else { continue }
            let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey])
            guard values?.isRegularFile == true else { continue }
            let mtime = values?.contentModificationDate ?? .distantPast
            let mtimeAge = now.timeIntervalSince(mtime)
            guard mtimeAge <= MCConfig.terminalRunningWindow else { continue }
            if terminalLooksRunning(file: file, now: now, mtimeAge: mtimeAge) {
                return true
            }
        }
        return false
    }

    /// Parse the `---` header block.
    /// Supports classic shell headers (`last_exit_code`) and agent terminals (`status:`).
    private func terminalLooksRunning(file: URL, now: Date, mtimeAge: TimeInterval) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        let data = handle.readData(ofLength: 1024)
        guard let text = String(data: data, encoding: .utf8) else { return false }
        guard text.hasPrefix("---") else { return false }
        let after = text.dropFirst(3)
        guard let endRange = after.range(of: "\n---") else { return false }
        let header = String(after[..<endRange.lowerBound])

        var hasPid = false
        var hasExit = false
        var status: String?
        var startedAt: Date?
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoBasic = ISO8601DateFormatter()

        for line in header.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("pid:") { hasPid = true }
            if trimmed.hasPrefix("last_exit_code:") { hasExit = true }
            if trimmed.hasPrefix("status:") {
                status = trimmed.dropFirst("status:".count)
                    .trimmingCharacters(in: .whitespaces)
                    .lowercased()
            }
            if trimmed.hasPrefix("started_at:") {
                let raw = trimmed.dropFirst("started_at:".count)
                    .trimmingCharacters(in: .whitespaces)
                startedAt = iso.date(from: raw) ?? isoBasic.date(from: raw)
            }
        }

        // Agent terminal schema: status succeeded/failed ⇒ done; running ⇒ maybe Busy.
        if let status {
            if status == "succeeded" || status == "failed" || status == "cancelled" || status == "canceled" {
                return false
            }
            if status == "running" {
                // Fresh output always counts.
                if mtimeAge <= MCConfig.terminalRunningWindow {
                    // Long-lived background servers: only count shortly after start,
                    // unless the file is still being written very recently.
                    if let startedAt {
                        let startAge = now.timeIntervalSince(startedAt)
                        if startAge > MCConfig.terminalFreshStartWindow
                            && mtimeAge > MCConfig.growingWindow {
                            return false
                        }
                    }
                    return hasPid
                }
                return false
            }
        }

        // Classic interactive shell: pid without exit code, while still fresh.
        return hasPid && !hasExit
    }

    /// AgentStores wal **size growth** for sessions that are still open (parentless / not turn_ended).
    /// Never use `sync.lock` mtime — Cursor heartbeats it continuously after the chat ends.
    private func hasHotAgentStore(projectDir: URL, now: Date) -> Bool {
        let fm = FileManager.default
        let transcriptsRoot = projectDir.appendingPathComponent("agent-transcripts", isDirectory: true)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: transcriptsRoot.path, isDirectory: &isDir), isDir.boolValue else {
            return false
        }
        guard let sessionDirs = try? fm.contentsOfDirectory(
            at: transcriptsRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return false }

        let storesRoot = MCConfig.agentStoresRoot
        var anyGrowth = false
        for sessionDir in sessionDirs {
            let sessionID = sessionDir.lastPathComponent
            let parentJSONL = sessionDir.appendingPathComponent("\(sessionID).jsonl", isDirectory: false)
            if fm.fileExists(atPath: parentJSONL.path) {
                let tail = TranscriptTailReader.inspect(url: parentJSONL)
                // Stable ended parent → ignore store churn for this session.
                if tail.sawTurnEnded && !tail.hasIncompleteTrailer {
                    // Still refresh the sample baseline so a later reopen can detect growth.
                    _ = noteAgentStoreWalSample(sessionID: sessionID, now: now, requireGrowth: false)
                    continue
                }
            }

            if noteAgentStoreWalSample(sessionID: sessionID, now: now, requireGrowth: true) {
                anyGrowth = true
            }
        }
        return anyGrowth
    }

    /// Sample `index.sqlite-wal` size. When `requireGrowth`, only returns true on a real size jump.
    @discardableResult
    private func noteAgentStoreWalSample(sessionID: String, now: Date, requireGrowth: Bool) -> Bool {
        let wal = MCConfig.agentStoresRoot
            .appendingPathComponent(sessionID, isDirectory: true)
            .appendingPathComponent(".sync", isDirectory: true)
            .appendingPathComponent("index.sqlite-wal")
        let values = try? wal.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let size = Int64(values?.fileSize ?? 0)
        let mtime = values?.contentModificationDate ?? .distantPast
        let pathKey = "astore-wal:" + sessionID
        let prev = samples[pathKey]
        let grew = prev.map { size >= $0.size + MCConfig.agentStoreMinGrowthBytes } ?? false
        let age = now.timeIntervalSince(mtime)
        samples[pathKey] = FileSample(
            size: size,
            mtime: mtime,
            sampledAt: now,
            sizeAtTurnEnded: nil
        )
        guard requireGrowth else { return false }
        return grew && age <= MCConfig.agentStoreActivityWindow
    }

    /// New Cursor agents often create `agent-transcripts/<uuid>/` (and subagents) before the
    /// parent `<uuid>.jsonl` exists — treat recent parentless sessions as Busy.
    private func hasParentlessActiveSession(projectDir: URL, now: Date) -> Bool {
        let fm = FileManager.default
        let transcriptsRoot = projectDir.appendingPathComponent("agent-transcripts", isDirectory: true)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: transcriptsRoot.path, isDirectory: &isDir), isDir.boolValue else {
            return false
        }
        guard let sessionDirs = try? fm.contentsOfDirectory(
            at: transcriptsRoot,
            includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return false }

        for sessionDir in sessionDirs {
            let parentJSONL = sessionDir.appendingPathComponent(
                "\(sessionDir.lastPathComponent).jsonl",
                isDirectory: false
            )
            if fm.fileExists(atPath: parentJSONL.path) { continue }

            let dirMtime = (try? sessionDir.resourceValues(forKeys: [.contentModificationDateKey]))
                .flatMap(\.contentModificationDate) ?? .distantPast
            if now.timeIntervalSince(dirMtime) <= MCConfig.parentlessSessionWindow {
                return true
            }
            // Any descendant write (subagents, etc.) within the soft window.
            if let enumerator = fm.enumerator(
                at: sessionDir,
                includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) {
                var checked = 0
                for case let fileURL as URL in enumerator {
                    checked += 1
                    if checked > 40 { break }
                    let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey])
                    guard values?.isRegularFile == true else { continue }
                    let mtime = values?.contentModificationDate ?? .distantPast
                    if now.timeIntervalSince(mtime) <= MCConfig.parentlessSessionWindow {
                        return true
                    }
                }
            }
        }
        return false
    }

    /// Slugs for currently open labels (so side-channels work even with zero transcript files).
    private func openProjectSlugs(root: URL, openLabels: Set<String>) -> Set<String> {
        guard !openLabels.isEmpty else { return [] }
        let fm = FileManager.default
        guard let projectDirs = try? fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var out: Set<String> = []
        for projectDir in projectDirs {
            let slug = projectDir.lastPathComponent
            let label = PathSlug.resolveLabel(slug: slug, openLabels: openLabels)
            if openLabels.contains(label) {
                out.insert(slug)
            }
        }
        return out
    }

    private func collectTranscriptFiles(root: URL) throws -> [URL] {
        var results: [URL] = []
        let fm = FileManager.default
        guard let projectDirs = try? fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        for projectDir in projectDirs {
            let transcriptsRoot = projectDir.appendingPathComponent("agent-transcripts", isDirectory: true)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: transcriptsRoot.path, isDirectory: &isDir), isDir.boolValue else {
                continue
            }
            guard let sessionDirs = try? fm.contentsOfDirectory(
                at: transcriptsRoot,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for sessionDir in sessionDirs {
                guard let files = try? fm.contentsOfDirectory(
                    at: sessionDir,
                    includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey],
                    options: [.skipsHiddenFiles]
                ) else { continue }

                for file in files {
                    // Feed / session cards: parent jsonl only (subagents scanned separately).
                    guard file.pathExtension.lowercased() == "jsonl" else { continue }
                    results.append(file)
                }
            }
        }
        return results
    }

    /// Subagent transcripts only — Busy side input, never shown in the activity feed.
    private func collectSubagentTranscriptFiles(root: URL) -> [URL] {
        var results: [URL] = []
        let fm = FileManager.default
        guard let projectDirs = try? fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        for projectDir in projectDirs {
            let transcriptsRoot = projectDir.appendingPathComponent("agent-transcripts", isDirectory: true)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: transcriptsRoot.path, isDirectory: &isDir), isDir.boolValue else {
                continue
            }
            guard let sessionDirs = try? fm.contentsOfDirectory(
                at: transcriptsRoot,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for sessionDir in sessionDirs {
                let subRoot = sessionDir.appendingPathComponent("subagents", isDirectory: true)
                var subIsDir: ObjCBool = false
                guard fm.fileExists(atPath: subRoot.path, isDirectory: &subIsDir), subIsDir.boolValue else {
                    continue
                }
                guard let subs = try? fm.contentsOfDirectory(
                    at: subRoot,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles]
                ) else { continue }
                for file in subs where file.pathExtension.lowercased() == "jsonl" {
                    results.append(file)
                }
            }
        }
        return results
    }
}
