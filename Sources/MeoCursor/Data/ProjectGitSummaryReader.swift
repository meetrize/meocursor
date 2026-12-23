import Foundation

/// Scans open project roots for a compact git status suitable for wall cards.
/// Recomputes each enrich pass — open project count is small and working-tree
/// edits are not reliably reflected in `.git` mtimes alone.
final class ProjectGitSummaryReader {
    /// Attach git summaries to fused open projects (returns a new array).
    func enrich(projects: [CursorProject], snapshot: PortalSnapshot) -> [CursorProject] {
        projects.map { project in
            var copy = project
            switch ProjectPathResolver.resolveRoot(projectId: project.id, snapshot: snapshot) {
            case .failure:
                copy.git = nil
            case .success(let root):
                copy.git = summary(for: root)
            }
            return copy
        }
    }

    func summary(for root: URL) -> ProjectGitSummary? {
        guard BridgeGitService.isGitRepo(root) else { return nil }
        return readSummary(root: root)
    }

    // MARK: - Read

    private func readSummary(root: URL) -> ProjectGitSummary? {
        guard let porcelain = BridgeGitService.runGit(
            root: root,
            args: ["status", "--porcelain=v2", "-b"]
        ) else {
            return nil
        }

        var branch = "HEAD"
        var ahead: Int?
        var behind: Int?
        var changedPaths = Set<String>()
        var hasConflict = false

        for line in porcelain.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if line.hasPrefix("# branch.head ") {
                branch = String(line.dropFirst("# branch.head ".count))
                continue
            }
            if line.hasPrefix("# branch.ab ") {
                // `# branch.ab +2 -1`
                let rest = String(line.dropFirst("# branch.ab ".count))
                let parts = rest.split(separator: " ")
                if parts.count >= 2 {
                    ahead = Int(parts[0].trimmingCharacters(in: CharacterSet(charactersIn: "+")))
                    behind = Int(parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "-")))
                }
                continue
            }
            if line.hasPrefix("u ") {
                hasConflict = true
                let parts = line.split(separator: " ", maxSplits: 10, omittingEmptySubsequences: false)
                if let path = parts.last.map(String.init) {
                    changedPaths.insert(path.split(separator: "\t").last.map(String.init) ?? path)
                }
                continue
            }
            if line.hasPrefix("1 ") || line.hasPrefix("2 ") {
                let parts = line.split(separator: " ", maxSplits: 8, omittingEmptySubsequences: false)
                guard parts.count >= 9 else { continue }
                let path = String(parts[8]).split(separator: "\t").last.map(String.init) ?? String(parts[8])
                changedPaths.insert(path)
                continue
            }
            if line.hasPrefix("? ") {
                changedPaths.insert(String(line.dropFirst(2)))
            }
        }

        if !hasConflict {
            hasConflict = mergeInProgress(root: root)
        }

        let dirty = !changedPaths.isEmpty || hasConflict
        // Skip numstat when clean — status alone is enough for「干净」.
        let (insertions, deletions) = dirty ? numstatTotals(root: root) : (0, 0)
        return ProjectGitSummary(
            branch: branch,
            dirty: dirty,
            changedFileCount: changedPaths.count,
            insertions: insertions,
            deletions: deletions,
            ahead: ahead,
            behind: behind,
            hasConflict: hasConflict,
            recentCommits: recentCommits(root: root, limit: 12),
            githubCommitBaseURL: githubCommitBaseURL(root: root)
        )
    }

    /// `%h` short / `%H` full / `%at` unix / `%ad` display date / `%s` subject — NUL-separated.
    private func recentCommits(root: URL, limit: Int) -> [GitCommitEntry] {
        guard let text = BridgeGitService.runGit(
            root: root,
            args: [
                "log",
                "-n", "\(limit)",
                "--date=format:%Y-%m-%d %H:%M",
                "--pretty=format:%h%x00%H%x00%at%x00%ad%x00%s",
            ]
        ) else {
            return []
        }
        return text
            .split(separator: "\n", omittingEmptySubsequences: true)
            .compactMap { line -> GitCommitEntry? in
                let parts = String(line).split(separator: "\0", omittingEmptySubsequences: false)
                    .map(String.init)
                guard parts.count >= 5 else { return nil }
                let short = parts[0].trimmingCharacters(in: .whitespaces)
                let full = parts[1].trimmingCharacters(in: .whitespaces)
                let unix = TimeInterval(parts[2].trimmingCharacters(in: .whitespaces))
                let date = parts[3].trimmingCharacters(in: .whitespaces)
                let subject = parts[4...].joined(separator: "\0")
                    .trimmingCharacters(in: .whitespaces)
                guard !short.isEmpty else { return nil }
                return GitCommitEntry(
                    shortHash: short,
                    fullHash: full.isEmpty ? short : full,
                    subject: subject,
                    authoredAt: date,
                    authoredDate: unix.map { Date(timeIntervalSince1970: $0) }
                )
            }
    }

    /// Resolve `origin` (or first remote) into `https://github.com/owner/repo/commit`.
    private func githubCommitBaseURL(root: URL) -> String? {
        let raw = BridgeGitService.runGit(root: root, args: ["remote", "get-url", "origin"])
            ?? BridgeGitService.runGit(root: root, args: ["remote", "get-url", "upstream"])
        guard let raw else { return nil }
        return Self.parseGitHubCommitBase(from: raw.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Supports `git@github.com:o/r.git`, `ssh://git@github.com/o/r.git`, `https://github.com/o/r.git`.
    static func parseGitHubCommitBase(from remote: String) -> String? {
        let s = remote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }

        if s.hasPrefix("git@") {
            // git@github.com:owner/repo.git
            guard let at = s.firstIndex(of: "@"), let colon = s[at...].firstIndex(of: ":") else { return nil }
            let host = String(s[s.index(after: at)..<colon]).lowercased()
            guard host == "github.com" || host.hasSuffix(".github.com") else { return nil }
            var path = String(s[s.index(after: colon)...])
            if path.hasSuffix(".git") { path = String(path.dropLast(4)) }
            guard path.contains("/") else { return nil }
            return "https://github.com/\(path)/commit"
        }

        // ssh://git@github.com/owner/repo.git  or  https://github.com/owner/repo.git
        let normalized = s.hasPrefix("ssh://git@")
            ? "https://" + String(s.dropFirst("ssh://git@".count))
            : s
        guard let url = URL(string: normalized), let host = url.host?.lowercased() else { return nil }
        guard host == "github.com" || host.hasSuffix(".github.com") else { return nil }
        var parts = url.path.split(separator: "/").map(String.init).filter { !$0.isEmpty }
        guard parts.count >= 2 else { return nil }
        if parts[1].hasSuffix(".git") {
            parts[1] = String(parts[1].dropLast(4))
        }
        return "https://github.com/\(parts[0])/\(parts[1])/commit"
    }

    private func numstatTotals(root: URL) -> (Int, Int) {
        // Prefer vs HEAD (staged + unstaged tracked). Fall back when no commits yet.
        if let text = BridgeGitService.runGit(root: root, args: ["diff", "--numstat", "HEAD"]) {
            return sumNumstat(text)
        }
        let unstaged = BridgeGitService.runGit(root: root, args: ["diff", "--numstat"]) ?? ""
        let staged = BridgeGitService.runGit(root: root, args: ["diff", "--cached", "--numstat"]) ?? ""
        let a = sumNumstat(unstaged)
        let b = sumNumstat(staged)
        return (a.0 + b.0, a.1 + b.1)
    }

    private func sumNumstat(_ text: String) -> (Int, Int) {
        var ins = 0
        var del = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let parts = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count >= 2 else { continue }
            // Binary files show `-` `-`.
            if let a = Int(parts[0]) { ins += a }
            if let b = Int(parts[1]) { del += b }
        }
        return (ins, del)
    }

    private func mergeInProgress(root: URL) -> Bool {
        let git = root.appendingPathComponent(".git")
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: git.path, isDirectory: &isDir) else {
            return false
        }
        let base: URL
        if isDir.boolValue {
            base = git
        } else {
            guard let dir = readGitDirPointer(git) else { return false }
            base = dir
        }
        let markers = ["MERGE_HEAD", "REBASE_HEAD", "CHERRY_PICK_HEAD", "REVERT_HEAD"]
        for name in markers {
            if FileManager.default.fileExists(atPath: base.appendingPathComponent(name).path) {
                return true
            }
        }
        if FileManager.default.fileExists(atPath: base.appendingPathComponent("rebase-merge").path)
            || FileManager.default.fileExists(atPath: base.appendingPathComponent("rebase-apply").path)
        {
            return true
        }
        return false
    }

    private func readGitDirPointer(_ gitFile: URL) -> URL? {
        guard let raw = try? String(contentsOf: gitFile, encoding: .utf8) else { return nil }
        for line in raw.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.lowercased().hasPrefix("gitdir:") {
                let path = trimmed.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
                let url = URL(fileURLWithPath: path, relativeTo: gitFile.deletingLastPathComponent())
                return url.resolvingSymlinksInPath().standardizedFileURL
            }
        }
        return nil
    }
}
