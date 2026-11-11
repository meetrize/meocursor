import Foundation

struct BridgeCommandOutcome {
    var status: String // executed | failed
    var code: String?
    var message: String?
    var data: [String: Any]?

    static func ok(_ data: [String: Any]? = nil, message: String? = nil) -> BridgeCommandOutcome {
        BridgeCommandOutcome(status: "executed", code: nil, message: message, data: data)
    }

    static func fail(_ code: String, _ message: String? = nil) -> BridgeCommandOutcome {
        BridgeCommandOutcome(status: "failed", code: code, message: message ?? code, data: nil)
    }
}

enum BridgeCommandHandler {
    static func handlePromptSend(projectId: String, text: String, viewModel: PortalViewModel) -> BridgeCommandOutcome {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .fail("prompt_empty", "empty prompt")
        }
        guard !projectId.isEmpty else {
            return .fail("project_not_open", "missing projectId")
        }

        viewModel.selectProjectForRemotePrompt(projectId)

        if let err = viewModel.sendPrompt(trimmed) {
            return mapFocusError(err)
        }
        return .ok()
    }

    static func handleProjectOpen(projectId: String, viewModel: PortalViewModel) -> BridgeCommandOutcome {
        let path = projectId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else {
            return .fail("project_missing", "missing path")
        }

        if let hist = viewModel.snapshot.historicalProjects.first(where: { $0.id == path || $0.label == path }) {
            viewModel.openHistoricalProject(hist)
            if let err = viewModel.lastFocusError, !err.isEmpty {
                return mapFocusError(err)
            }
            return .ok()
        }

        if path.hasPrefix("/") {
            let fake = HistoricalProject(label: (path as NSString).lastPathComponent, path: path)
            viewModel.openHistoricalProject(fake)
            if let err = viewModel.lastFocusError, !err.isEmpty {
                return mapFocusError(err)
            }
            return .ok()
        }

        return .fail("project_missing", "historical project not found: \(path)")
    }

    static func handleFSList(payload: [String: Any], viewModel: PortalViewModel) -> BridgeCommandOutcome {
        let projectId = string(payload, "projectId")
        let relPath = string(payload, "relPath")
        let includeHidden = bool(payload, "includeHidden")
        let limit = int(payload, "limit") ?? 200
        return BridgeFSService.list(
            projectId: projectId,
            relPath: relPath,
            snapshot: viewModel.snapshot,
            includeHidden: includeHidden,
            limit: limit
        )
    }

    static func handleFSRead(payload: [String: Any], viewModel: PortalViewModel) -> BridgeCommandOutcome {
        let projectId = string(payload, "projectId")
        let relPath = string(payload, "relPath")
        let maxBytes = int(payload, "maxBytes")
        return BridgeFSService.read(
            projectId: projectId,
            relPath: relPath,
            snapshot: viewModel.snapshot,
            maxBytes: maxBytes
        )
    }

    static func handleGitStatus(payload: [String: Any], viewModel: PortalViewModel) -> BridgeCommandOutcome {
        let projectId = string(payload, "projectId")
        return BridgeGitService.status(projectId: projectId, snapshot: viewModel.snapshot)
    }

    static func handleGitDiff(payload: [String: Any], viewModel: PortalViewModel) -> BridgeCommandOutcome {
        let projectId = string(payload, "projectId")
        let relPath = string(payload, "relPath")
        let staged = bool(payload, "staged")
        let maxBytes = int(payload, "maxBytes")
        return BridgeGitService.diff(
            projectId: projectId,
            relPath: relPath,
            staged: staged,
            snapshot: viewModel.snapshot,
            maxBytes: maxBytes
        )
    }

    /// Prefer Cursor SCM AX; fall back to local_git with draft or override message.
    static func handleGitCommit(payload: [String: Any], viewModel: PortalViewModel) -> BridgeCommandOutcome {
        guard Preferences.remoteAllowGitCommit else {
            return .fail("rejected_by_preference", "remote git commit disabled on Mac")
        }
        let projectId = string(payload, "projectId")
        let mode = string(payload, "mode").ifEmpty("cursor_scm")
        let override = string(payload, "messageOverride")

        switch ProjectPathResolver.resolveRoot(projectId: projectId, snapshot: viewModel.snapshot) {
        case .failure(let err):
            return .fail(err.code, err.errorDescription)
        case .success(let root):
            let label: String = {
                if let p = viewModel.snapshot.projects.first(where: { $0.id == projectId }) {
                    return p.label
                }
                return root.lastPathComponent
            }()

            if mode == "local_git" {
                let msg = override.ifEmpty(BridgeGitService.draftMessageFromStaged(root: root) ?? "")
                guard !msg.isEmpty else {
                    return .fail("failed", "empty commit message")
                }
                return BridgeGitService.commitLocal(projectId: projectId, message: msg, snapshot: viewModel.snapshot)
            }

            // cursor_scm (default) with local fallback
            switch BridgeCursorSCMAutomator.generateAndCommit(projectLabel: label, root: root) {
            case .success(let data):
                return .ok(data)
            case .failure(let scmErr):
                if scmErr == .nothingStaged || scmErr == .needsAccessibility {
                    return .fail(scmErr.code, scmErr.errorDescription)
                }
                let msg = override.ifEmpty(BridgeGitService.draftMessageFromStaged(root: root) ?? "")
                if msg.isEmpty {
                    return .fail(scmErr.code, "\(scmErr.errorDescription ?? "")；且无法生成本地草稿")
                }
                let local = BridgeGitService.commitLocal(
                    projectId: projectId,
                    message: msg,
                    snapshot: viewModel.snapshot
                )
                if local.status == "executed", var data = local.data {
                    data["fallbackFrom"] = scmErr.code
                    data["mode"] = "local_git"
                    return .ok(data, message: "Cursor SCM 失败，已降级本机 git 提交")
                }
                return local.status == "executed" ? local : .fail(scmErr.code, scmErr.errorDescription)
            }
        }
    }

    private static func mapFocusError(_ err: String) -> BridgeCommandOutcome {
        let lower = err.lowercased()
        if err.contains("辅助功能") || lower.contains("accessibility") {
            return .fail("needs_accessibility", err)
        }
        if err.contains("未找到 Cursor 进程") || err.contains("未找到 Cursor 应用") {
            return .fail("no_cursor", err)
        }
        if err.contains("未找到标题") {
            return .fail("no_matching_window", err)
        }
        if err.contains("请先") || err.contains("路径不存在") {
            return .fail("project_not_open", err)
        }
        return .fail("failed", err)
    }

    private static func string(_ payload: [String: Any], _ key: String) -> String {
        if let s = payload[key] as? String { return s }
        return ""
    }

    private static func bool(_ payload: [String: Any], _ key: String) -> Bool {
        if let b = payload[key] as? Bool { return b }
        if let n = payload[key] as? NSNumber { return n.boolValue }
        return false
    }

    private static func int(_ payload: [String: Any], _ key: String) -> Int? {
        if let i = payload[key] as? Int { return i }
        if let n = payload[key] as? NSNumber { return n.intValue }
        return nil
    }
}

private extension String {
    func ifEmpty(_ fallback: String) -> String {
        trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? fallback : self
    }
}
