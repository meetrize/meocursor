import Foundation

enum EvolutionContextBuilder {
    private static let readmeMaxChars = 600
    private static let rulesMaxChars = 400
    private static let gitLogCount = 35
    private static let gitDigestMaxChars = 2200
    private static let hintsMaxChars = 3600

    /// Build context for the prompt target (or feed filter), using that project's latest feed session.
    static func build(snapshot: PortalSnapshot) -> EvolutionContext? {
        let projectID = snapshot.promptTargetProjectID ?? snapshot.filteredProjectID
        guard let projectID, !projectID.isEmpty else { return nil }

        let session = snapshot.feed.first { $0.projectLabel == projectID }
            ?? snapshot.feed.first { $0.id.hasPrefix(projectID) || $0.projectSlug.contains(projectID) }

        let hints = projectHints(for: projectID)
        guard let session else {
            return EvolutionContext(
                projectID: projectID,
                lastPrompt: "",
                lastAnswer: "",
                turnStatus: .idleUnknown,
                projectHints: hints,
                sessionID: nil
            )
        }

        return EvolutionContext(
            projectID: projectID,
            lastPrompt: session.lastPrompt,
            lastAnswer: session.lastAnswer,
            turnStatus: session.turnStatus,
            projectHints: hints,
            sessionID: session.id
        )
    }

    private static func projectHints(for projectID: String) -> String {
        var parts: [String] = []
        // Best-effort: workspace label often matches folder name under ~/Projects or common roots.
        let candidates = [
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Projects/\(projectID)"),
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Developer/\(projectID)"),
            URL(fileURLWithPath: "/Users/meetrice/Projects/\(projectID)"),
        ]
        for root in candidates {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else {
                continue
            }
            if let readme = readHead(root.appendingPathComponent("README.md"), maxChars: readmeMaxChars) {
                parts.append("README:\n\(readme)")
            }
            if let rules = readHead(root.appendingPathComponent(".cursorrules"), maxChars: rulesMaxChars) {
                parts.append("规则:\n\(rules)")
            }
            let skill = root.appendingPathComponent(".cursor/skills/ai-self-evolve/SKILL.md")
            if FileManager.default.fileExists(atPath: skill.path) {
                parts.append("本仓库含 ai-self-evolve Skill")
            }
            if let digest = gitDigest(repoRoot: root) {
                parts.append(digest)
            }
            break
        }
        if parts.isEmpty {
            return "（未在常见路径找到工作区，仅依据对话）"
        }
        return clipJoined(parts.joined(separator: "\n\n"), maxChars: hintsMaxChars)
    }

    /// Bounded recent history — enough for evolution targeting, not a full dump.
    private static func gitDigest(repoRoot: URL) -> String? {
        let gitDir = repoRoot.appendingPathComponent(".git")
        guard FileManager.default.fileExists(atPath: gitDir.path) else { return nil }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = [
            "-C", repoRoot.path,
            "log",
            "--oneline",
            "--no-decorate",
            "-n", "\(gitLogCount)",
        ]
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return nil
        }
        guard process.terminationStatus == 0 else { return nil }

        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        guard var text = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !text.isEmpty
        else { return nil }

        if text.count > gitDigestMaxChars {
            let idx = text.index(text.startIndex, offsetBy: gitDigestMaxChars)
            text = String(text[..<idx]) + "\n…"
        }
        return """
        近期 git（最近至多 \(gitLogCount) 条 oneline，已截断；非全量历史）：
        \(text)
        """
    }

    private static func readHead(_ url: URL, maxChars: Int) -> String? {
        guard let data = try? Data(contentsOf: url),
              var text = String(data: data, encoding: .utf8) else { return nil }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.count > maxChars {
            let idx = text.index(text.startIndex, offsetBy: maxChars)
            return String(text[..<idx]) + "…"
        }
        return text
    }

    private static func clipJoined(_ text: String, maxChars: Int) -> String {
        guard text.count > maxChars else { return text }
        let idx = text.index(text.startIndex, offsetBy: maxChars)
        return String(text[..<idx]) + "\n…（项目要点已截断）"
    }
}
