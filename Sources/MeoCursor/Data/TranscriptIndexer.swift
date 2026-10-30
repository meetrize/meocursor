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

        // Side-channel activity (tools / terminals) — earlier Busy than transcript flush.
        var sideHotBySlug: [String: Bool] = [:]
        for slug in bySlug.keys {
            let projectDir = root.appendingPathComponent(slug, isDirectory: true)
            sideHotBySlug[slug] = hasRecentSideActivity(projectDir: projectDir, now: now)
        }

        for (slug, entries) in bySlug {
            let sorted = entries.sorted { $0.mtime > $1.mtime }
            let limited = Array(sorted.prefix(MCConfig.maxSessionsPerProject))
            let label = PathSlug.resolveLabel(slug: slug, openLabels: openLabels)
            let sideHot = sideHotBySlug[slug] ?? false
            if sideHot, openLabels.contains(label) {
                growingLabels.insert(label)
            }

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
                // Soft open turn: last complete JSON is not turn_ended, and either
                // recently touched, still buffering, or side tools/terminals are hot.
                // Cap quiet open turns so abandoned chats without turn_ended don't stick Busy.
                let openTurn =
                    inspectOK
                    && !tail.sawTurnEnded
                    && (
                        age <= MCConfig.openTurnSoftWindow
                        || incomplete
                        || sideHot
                    )

                let hotGrowth =
                    inspectOK
                    && !tail.sawTurnEnded
                    && delta
                    && age <= MCConfig.growingWindow
                let catchUpGrowth =
                    inspectOK
                    && !tail.sawTurnEnded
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
                if tail.sawTurnEnded {
                    growing = postEndedGrowth || bufferingAfterEnd
                } else if !inspectOK {
                    growing = false
                } else {
                    growing = openTurn || hotGrowth || catchUpGrowth || incomplete
                }

                let nextEndedSize: Int64? = {
                    if tail.sawTurnEnded && !incomplete {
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
                            hotGrowth ? "hot" : nil,
                            catchUpGrowth ? "catchup" : nil,
                            postEndedGrowth ? "pastEnded" : nil,
                            incomplete ? "partial" : nil,
                            sideHot ? "tools" : nil,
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
                    sawEnded: tail.sawTurnEnded,
                    inspectOK: inspectOK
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

        // Open workspaces with hot tools but no transcript rows still count as growing.
        for projectDir in (try? fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? [] {
            let slug = projectDir.lastPathComponent
            guard hasRecentSideActivity(projectDir: projectDir, now: now) else { continue }
            let label = PathSlug.resolveLabel(slug: slug, openLabels: openLabels)
            guard openLabels.contains(label) else { continue }
            growingLabels.insert(label)
            if !growthHints.contains(where: { $0.hasPrefix("\(label):") }) {
                growthHints.append("\(label):tools:age=0s:gap=-1s:ended=0:kind=side")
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
        inspectOK: Bool
    ) -> TurnStatus {
        if !inspectOK {
            // Don't invent an open turn from a decode failure (historical false-Busy).
            if age <= MCConfig.staleWindow { return .idleUnknown }
            return .idleUnknown
        }
        if sawEnded && !justGrew && !incomplete {
            return .ended
        }
        if openTurn || justGrew || incomplete {
            return .streaming
        }
        if sawEnded {
            return .ended
        }
        if age <= MCConfig.staleWindow {
            return .streaming
        }
        return .idleUnknown
    }

    /// Recent writes under `agent-tools` / `terminals` for this project slug folder.
    private func hasRecentSideActivity(projectDir: URL, now: Date) -> Bool {
        let fm = FileManager.default
        for name in ["agent-tools", "terminals"] {
            let dir = projectDir.appendingPathComponent(name, isDirectory: true)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else {
                continue
            }
            guard let files = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for file in files {
                let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey])
                guard values?.isRegularFile == true else { continue }
                let mtime = values?.contentModificationDate ?? .distantPast
                if now.timeIntervalSince(mtime) <= MCConfig.sideActivityWindow {
                    return true
                }
            }
        }
        return false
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
                    if file.path.contains("/subagents/") { continue }
                    guard file.pathExtension.lowercased() == "jsonl" else { continue }
                    results.append(file)
                }
            }
        }
        return results
    }
}
