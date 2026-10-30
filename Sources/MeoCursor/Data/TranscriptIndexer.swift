import Foundation

final class TranscriptIndexer {
    private var samples: [String: FileSample] = [:] // path → last sample
    private let clock: Clock

    init(clock: Clock = SystemClock()) {
        self.clock = clock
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

        for (slug, entries) in bySlug {
            let sorted = entries.sorted { $0.mtime > $1.mtime }
            let limited = Array(sorted.prefix(MCConfig.maxSessionsPerProject))
            let label = PathSlug.resolveLabel(slug: slug, openLabels: openLabels)

            for entry in limited {
                let pathKey = entry.url.path
                let prev = samples[pathKey]

                let age = now.timeIntervalSince(entry.mtime)
                let tail = TranscriptTailReader.inspect(url: entry.url)
                let sizeGrew = prev.map { entry.size > $0.size } ?? false
                let mtimeGrew = prev.map { entry.mtime > $0.mtime } ?? false
                let sampleGap = prev.map { now.timeIntervalSince($0.sampledAt) } ?? .infinity

                // Hot path: pump is healthy (~1Hz) and mtime is fresh.
                let hotGrowth = (sizeGrew || mtimeGrew) && age <= MCConfig.growingWindow
                // After App Nap / lid sleep the catch-up scan may see mtime already >3s old;
                // still treat size/mtime advance vs the stale baseline as growth.
                let catchUpGrowth =
                    (sizeGrew || mtimeGrew)
                    && sampleGap >= MCConfig.catchUpSampleGap
                    && age <= MCConfig.activeTurnWindow

                // Last complete line is still turn_ended, but bytes grew past the ended marker
                // → next JSON line is buffering / new turn started.
                let endedAnchor = prev?.sizeAtTurnEnded
                let grewPastEnded: Bool = {
                    guard let endedAnchor else { return false }
                    return entry.size > endedAnchor
                }()
                let postEndedGrowth = grewPastEnded && age <= MCConfig.activeTurnWindow

                // Live turn: last *top-level* line is not turn_ended.
                // Age is only a safety cap for abandoned files; do not require "fresh" mtime —
                // agents often run tools for minutes without appending to jsonl.
                let openTurn = !tail.sawTurnEnded && age <= MCConfig.activeTurnWindow
                let justGrew = hotGrowth || catchUpGrowth || postEndedGrowth
                let growing = justGrew || openTurn

                let nextEndedSize: Int64? = {
                    if !tail.sawTurnEnded {
                        return nil
                    }
                    if let endedAnchor, entry.size > endedAnchor {
                        // Still ended as last complete line, but file grew — keep old anchor.
                        return endedAnchor
                    }
                    return entry.size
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
                        ].compactMap { $0 }.joined(separator: "+")
                        growthHints.append(
                            "\(label):\(flags):age=\(Int(age))s:gap=\(prev == nil ? -1 : Int(sampleGap))s"
                        )
                    }
                }

                let turnStatus = resolveTurnStatus(
                    growing: growing,
                    openTurn: openTurn,
                    justGrew: justGrew,
                    age: age,
                    sawEnded: tail.sawTurnEnded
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

        // Expose compact growth diagnostics for the scan breadcrumb (open projects only).
        if !growthHints.isEmpty {
            let crumbExtra = URL(fileURLWithPath: "/tmp/meocursor-growth.txt")
            let body = growthHints.sorted().joined(separator: "\n") + "\n"
            try? body.write(to: crumbExtra, atomically: true, encoding: .utf8)
        }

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
        age: TimeInterval,
        sawEnded: Bool
    ) -> TurnStatus {
        if openTurn || justGrew {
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
