import Foundation

enum BridgeGitService {
    static func status(projectId: String, snapshot: PortalSnapshot) -> BridgeCommandOutcome {
        guard Preferences.remoteAllowGitStatus else {
            return .fail("rejected_by_preference", "remote git status disabled")
        }
        switch ProjectPathResolver.resolveRoot(projectId: projectId, snapshot: snapshot) {
        case .failure(let err):
            return .fail(err.code, err.errorDescription)
        case .success(let root):
            guard isGitRepo(root) else {
                return .fail("not_a_git_repo", "no .git directory")
            }
            guard let porcelain = runGit(root: root, args: ["status", "--porcelain=v2", "-b"]),
                  let shortstat = runGit(root: root, args: ["diff", "--stat"]),
                  let cachedStat = runGit(root: root, args: ["diff", "--cached", "--stat"])
            else {
                return .fail("failed", "git status failed")
            }

            var branch = "HEAD"
            var upstream: String?
            var ahead: Int?
            var behind: Int?
            var staged: [[String: Any]] = []
            var unstaged: [[String: Any]] = []
            var untracked: [[String: Any]] = []

            for line in porcelain.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
                if line.hasPrefix("# branch.head ") {
                    branch = String(line.dropFirst("# branch.head ".count))
                    continue
                }
                if line.hasPrefix("# branch.upstream ") {
                    upstream = String(line.dropFirst("# branch.upstream ".count))
                    continue
                }
                if line.hasPrefix("# branch.ab ") {
                    let rest = String(line.dropFirst("# branch.ab ".count))
                    let parts = rest.split(separator: " ")
                    if parts.count >= 2 {
                        ahead = Int(parts[0].trimmingCharacters(in: CharacterSet(charactersIn: "+")))
                        behind = Int(parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "-")))
                    }
                    continue
                }
                if line.hasPrefix("1 ") || line.hasPrefix("2 ") {
                    // 1 <XY> <sub> <mH> <mI> <mW> <hH> <hI> <path>
                    let parts = line.split(separator: " ", maxSplits: 8, omittingEmptySubsequences: false)
                    guard parts.count >= 9 else { continue }
                    let xy = String(parts[1])
                    let path = String(parts[8]).split(separator: "\t").last.map(String.init) ?? String(parts[8])
                    let x = xy.prefix(1)
                    let y = xy.suffix(1)
                    if x != "." {
                        staged.append(["path": path, "status": String(x)])
                    }
                    if y != "." {
                        unstaged.append(["path": path, "status": String(y)])
                    }
                    continue
                }
                if line.hasPrefix("? ") {
                    let path = String(line.dropFirst(2))
                    untracked.append(["path": path, "status": "?"])
                }
            }

            let dirty = !staged.isEmpty || !unstaged.isEmpty || !untracked.isEmpty
            let combinedStat: String = {
                let a = cachedStat.trimmingCharacters(in: .whitespacesAndNewlines)
                let b = shortstat.trimmingCharacters(in: .whitespacesAndNewlines)
                if !a.isEmpty { return a }
                return b
            }()

            var data: [String: Any] = [
                "branch": branch,
                "dirty": dirty,
                "staged": staged,
                "unstaged": unstaged,
                "untracked": untracked,
                "shortstat": combinedStat,
            ]
            if let upstream { data["upstream"] = upstream }
            if let ahead { data["ahead"] = ahead }
            if let behind { data["behind"] = behind }
            return .ok(data)
        }
    }

    static func diff(
        projectId: String,
        relPath: String,
        staged: Bool,
        snapshot: PortalSnapshot,
        maxBytes: Int?
    ) -> BridgeCommandOutcome {
        guard Preferences.remoteAllowGitStatus else {
            return .fail("rejected_by_preference", "remote git status disabled")
        }
        let cap = min(max(maxBytes ?? 131_072, 1), 262_144)
        switch ProjectPathResolver.resolveRoot(projectId: projectId, snapshot: snapshot) {
        case .failure(let err):
            return .fail(err.code, err.errorDescription)
        case .success(let root):
            guard isGitRepo(root) else {
                return .fail("not_a_git_repo", "no .git directory")
            }
            // Jail the path even though git receives it as pathspec.
            if !relPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if case .failure(let err) = ProjectPathResolver.resolveFile(root: root, relPath: relPath) {
                    // Untracked deleted paths may not exist — still allow if no escape.
                    let parts = relPath.split(separator: "/").map(String.init)
                    if parts.contains("..") || parts.contains("") {
                        return .fail(err.code, err.errorDescription)
                    }
                }
            }
            var args = ["diff"]
            if staged { args.append("--cached") }
            args.append("--")
            if !relPath.isEmpty { args.append(relPath) }
            guard let out = runGit(root: root, args: args) else {
                return .fail("failed", "git diff failed")
            }
            var truncated = false
            var text = out
            if text.utf8.count > cap {
                let idx = text.utf8.index(text.utf8.startIndex, offsetBy: cap)
                text = String(text.utf8[..<idx])! + "\n…(truncated)"
                truncated = true
            }
            return .ok([
                "relPath": relPath,
                "staged": staged,
                "truncated": truncated,
                "diff": text,
            ])
        }
    }

    /// Local git commit of staged changes only.
    static func commitLocal(projectId: String, message: String, snapshot: PortalSnapshot) -> BridgeCommandOutcome {
        guard Preferences.remoteAllowGitCommit else {
            return .fail("rejected_by_preference", "remote git commit disabled")
        }
        let msg = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !msg.isEmpty, msg.count <= 4000 else {
            return .fail("failed", "invalid commit message")
        }
        switch ProjectPathResolver.resolveRoot(projectId: projectId, snapshot: snapshot) {
        case .failure(let err):
            return .fail(err.code, err.errorDescription)
        case .success(let root):
            guard isGitRepo(root) else {
                return .fail("not_a_git_repo", "no .git directory")
            }
            // Ensure something is staged.
            guard let cached = runGit(root: root, args: ["diff", "--cached", "--name-only"]),
                  !cached.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else {
                return .fail("nothing_staged", "stage files in Cursor before committing")
            }
            let before = runGit(root: root, args: ["rev-parse", "HEAD"])?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard runGit(root: root, args: ["commit", "-m", msg]) != nil else {
                return .fail("commit_failed", "git commit failed")
            }
            let after = runGit(root: root, args: ["rev-parse", "--short", "HEAD"])?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let fullMsg = runGit(root: root, args: ["log", "-1", "--pretty=%B"])?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? msg
            let branch = runGit(root: root, args: ["rev-parse", "--abbrev-ref", "HEAD"])?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if let before, let now = runGit(root: root, args: ["rev-parse", "HEAD"])?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               before == now {
                return .fail("commit_failed", "HEAD unchanged after commit")
            }
            return .ok([
                "mode": "local_git",
                "commitHash": after,
                "message": fullMsg,
                "branch": branch,
            ])
        }
    }

    static func draftMessageFromStaged(root: URL) -> String? {
        guard let stat = runGit(root: root, args: ["diff", "--cached", "--stat"])?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !stat.isEmpty
        else { return nil }
        let files = runGit(root: root, args: ["diff", "--cached", "--name-only"])?
            .split(separator: "\n")
            .map(String.init)
            .filter { !$0.isEmpty } ?? []
        let head = files.prefix(3).joined(separator: ", ")
        let more = files.count > 3 ? " 等 \(files.count) 个文件" : ""
        let firstLine = files.isEmpty ? "更新项目" : "更新 \(head)\(more)"
        return firstLine
    }

    static func isGitRepo(_ root: URL) -> Bool {
        FileManager.default.fileExists(atPath: root.appendingPathComponent(".git").path)
    }

    static func shortHead(_ root: URL) -> String? {
        runGit(root: root, args: ["rev-parse", "--short", "HEAD"])?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func currentMessage(_ root: URL) -> String? {
        runGit(root: root, args: ["log", "-1", "--pretty=%B"])?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func hasStaged(_ root: URL) -> Bool {
        guard let cached = runGit(root: root, args: ["diff", "--cached", "--name-only"]) else { return false }
        return !cached.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Any working-tree change (staged / unstaged / untracked), ignoring .gitignore.
    static func hasDirty(_ root: URL) -> Bool {
        guard let porcelain = runGit(root: root, args: ["status", "--porcelain"]) else { return false }
        return !porcelain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Stage all tracked + untracked changes (`git add -A`, still respects .gitignore).
    /// Returns true when the index has something staged afterward.
    @discardableResult
    static func stageAllChanges(root: URL) -> Bool {
        // `-A` = updates + removals + new files under the work tree.
        _ = runGit(root: root, args: ["add", "-A"])
        return hasStaged(root)
    }

    /// Ensure the index has staged changes for Cursor「生成提交消息」/ commit.
    /// Auto-stages dirty files when nothing is staged yet.
    /// - Returns: `nil` if staged OK; otherwise a short Chinese error for the UI.
    static func ensureStaged(root: URL) -> String? {
        if hasStaged(root) { return nil }
        if !hasDirty(root) {
            return "工作区没有可提交的修改"
        }
        NSLog("[MeoCursor] auto-staging dirty files in %@", root.path)
        if stageAllChanges(root: root) { return nil }
        return "自动暂存失败（请在 Cursor 中手动 Stage）"
    }

    /// Push current branch. Returns nil on success, or an error string.
    static func pushLocal(root: URL) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", root.path, "push", "-u", "origin", "HEAD"]
        process.environment = [
            "PATH": "/usr/bin:/bin:/usr/local/bin",
            "GIT_TERMINAL_PROMPT": "0",
            "GIT_OPTIONAL_LOCKS": "0",
        ]
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return error.localizedDescription
        }
        if process.terminationStatus == 0 { return nil }
        let errData = stderr.fileHandleForReading.readDataToEndOfFile()
        let outData = stdout.fileHandleForReading.readDataToEndOfFile()
        let errText = String(data: errData, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let outText = String(data: outData, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let detail = errText.isEmpty ? outText : errText
        return detail.isEmpty ? "git push exited \(process.terminationStatus)" : detail
    }

    @discardableResult
    static func runGit(root: URL, args: [String]) -> String? {
        // Hard deny dangerous patterns.
        for a in args {
            if a.hasPrefix("-c") || a.contains("!") || a == "--exec-path" { return nil }
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", root.path] + args
        process.environment = [
            "PATH": "/usr/bin:/bin:/usr/local/bin",
            "GIT_TERMINAL_PROMPT": "0",
            "GIT_OPTIONAL_LOCKS": "0",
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
        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        if process.terminationStatus != 0 {
            // commit may write to stderr on success hooks; still treat non-zero as fail
            return nil
        }
        return String(data: data, encoding: .utf8) ?? ""
    }
}
