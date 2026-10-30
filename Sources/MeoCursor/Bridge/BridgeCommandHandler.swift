import Foundation

struct BridgeCommandOutcome {
    var status: String // executed | failed
    var code: String?
    var message: String?
}

enum BridgeCommandHandler {
    static func handlePromptSend(projectId: String, text: String, viewModel: PortalViewModel) -> BridgeCommandOutcome {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return BridgeCommandOutcome(status: "failed", code: "prompt_empty", message: "empty prompt")
        }
        guard !projectId.isEmpty else {
            return BridgeCommandOutcome(status: "failed", code: "project_not_open", message: "missing projectId")
        }

        // Ensure composer target matches remote selection.
        viewModel.selectProjectForRemotePrompt(projectId)

        if let err = viewModel.sendPrompt(trimmed) {
            return mapFocusError(err)
        }
        return BridgeCommandOutcome(status: "executed", code: nil, message: nil)
    }

    static func handleProjectOpen(projectId: String, viewModel: PortalViewModel) -> BridgeCommandOutcome {
        let path = projectId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else {
            return BridgeCommandOutcome(status: "failed", code: "project_missing", message: "missing path")
        }

        if let hist = viewModel.snapshot.historicalProjects.first(where: { $0.id == path || $0.label == path }) {
            viewModel.openHistoricalProject(hist)
            if let err = viewModel.lastFocusError, !err.isEmpty {
                return mapFocusError(err)
            }
            return BridgeCommandOutcome(status: "executed", code: nil, message: nil)
        }

        // Allow absolute path even if not in historical list.
        if path.hasPrefix("/") {
            let fake = HistoricalProject(label: (path as NSString).lastPathComponent, path: path)
            viewModel.openHistoricalProject(fake)
            if let err = viewModel.lastFocusError, !err.isEmpty {
                return mapFocusError(err)
            }
            return BridgeCommandOutcome(status: "executed", code: nil, message: nil)
        }

        return BridgeCommandOutcome(
            status: "failed",
            code: "project_missing",
            message: "historical project not found: \(path)"
        )
    }

    private static func mapFocusError(_ err: String) -> BridgeCommandOutcome {
        let lower = err.lowercased()
        if err.contains("辅助功能") || lower.contains("accessibility") {
            return BridgeCommandOutcome(status: "failed", code: "needs_accessibility", message: err)
        }
        if err.contains("未找到 Cursor 进程") || err.contains("未找到 Cursor 应用") {
            return BridgeCommandOutcome(status: "failed", code: "no_cursor", message: err)
        }
        if err.contains("未找到标题") {
            return BridgeCommandOutcome(status: "failed", code: "no_matching_window", message: err)
        }
        if err.contains("请先") || err.contains("路径不存在") {
            return BridgeCommandOutcome(status: "failed", code: "project_not_open", message: err)
        }
        return BridgeCommandOutcome(status: "failed", code: "failed", message: err)
    }
}
