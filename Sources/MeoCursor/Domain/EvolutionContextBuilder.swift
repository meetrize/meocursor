import Foundation

enum EvolutionContextBuilder {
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
            if let readme = readHead(root.appendingPathComponent("README.md"), maxChars: 600) {
                parts.append("README:\n\(readme)")
            }
            if let rules = readHead(root.appendingPathComponent(".cursorrules"), maxChars: 400) {
                parts.append("规则:\n\(rules)")
            }
            let skill = root.appendingPathComponent(".cursor/skills/ai-self-evolve/SKILL.md")
            if FileManager.default.fileExists(atPath: skill.path) {
                parts.append("本仓库含 ai-self-evolve Skill")
            }
            break
        }
        if parts.isEmpty {
            return "（未在常见路径找到工作区，仅依据对话）"
        }
        return parts.joined(separator: "\n\n")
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
}
