import Foundation

/// In-memory cache of parsed suggestions + P2 wait-for-turn state.
enum EvolutionStore {
    private static var parsedByProject: [String: [EvolutionSuggestion]] = [:]
    /// Last assistant answer fingerprint we already auto-parsed (success or skip).
    private static var autoParsedFingerprintByProject: [String: String] = [:]
    private static var wait: EvolutionWait?
    private static let lock = NSLock()

    static func parsedSuggestions(for projectID: String) -> [EvolutionSuggestion]? {
        lock.lock()
        defer { lock.unlock() }
        return parsedByProject[projectID]
    }

    static func setParsedSuggestions(_ items: [EvolutionSuggestion], for projectID: String) {
        lock.lock()
        defer { lock.unlock() }
        parsedByProject[projectID] = items
    }

    static func lastAutoParsedFingerprint(for projectID: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return autoParsedFingerprintByProject[projectID]
    }

    static func setLastAutoParsedFingerprint(_ fingerprint: String, for projectID: String) {
        lock.lock()
        defer { lock.unlock() }
        autoParsedFingerprintByProject[projectID] = fingerprint
    }

    /// Back-compat name used by older call sites.
    static func skillSuggestions(for projectID: String) -> [EvolutionSuggestion]? {
        parsedSuggestions(for: projectID)
    }

    static func setSkillSuggestions(_ items: [EvolutionSuggestion], for projectID: String) {
        setParsedSuggestions(items, for: projectID)
    }

    static func clearSkillSuggestions(for projectID: String) {
        lock.lock()
        defer { lock.unlock() }
        parsedByProject[projectID] = nil
        autoParsedFingerprintByProject[projectID] = nil
    }

    static func currentWait() -> EvolutionWait? {
        lock.lock()
        defer { lock.unlock() }
        return wait
    }

    static func isWaiting(for projectID: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return wait?.projectID == projectID
    }

    static func beginWait(from snapshot: PortalSnapshot, context: EvolutionContext) {
        let session = snapshot.feed.first { $0.projectLabel == context.projectID }
            ?? snapshot.feed.first { $0.id == context.sessionID }
        let raw = session.map { TranscriptPreviewReader.lastAssistantRaw(url: $0.fileURL) } ?? context.lastAnswer
        lock.lock()
        defer { lock.unlock() }
        wait = EvolutionWait(
            projectID: context.projectID,
            startedAt: Date(),
            baselineSessionID: context.sessionID ?? session?.id,
            baselineModifiedAt: session?.modifiedAt,
            baselineAnswerFingerprint: EvolutionPromptFactory.answerFingerprint(raw),
            sawStreaming: false
        )
    }

    static func markSawStreaming() {
        lock.lock()
        defer { lock.unlock() }
        wait?.sawStreaming = true
    }

    static func clearWait() {
        lock.lock()
        defer { lock.unlock() }
        wait = nil
    }
}

enum EvolutionPresenter {
    static func state(
        from snapshot: PortalSnapshot,
        metaFilled: Bool = false,
        parseError: String? = nil
    ) -> EvolutionState {
        guard let context = EvolutionContextBuilder.build(snapshot: snapshot) else {
            return .empty
        }

        let fixed = EvolutionFixedPrompts.all(for: context)
        let parsed = EvolutionStore.parsedSuggestions(for: context.projectID) ?? []

        if let parseError {
            return EvolutionState(
                projectID: context.projectID,
                status: .parseFailed(parseError),
                fixedPrompts: fixed,
                parsedSuggestions: parsed,
                statusDetail: "解析失败"
            )
        }

        if EvolutionStore.isWaiting(for: context.projectID) {
            let detail = context.turnStatus == .streaming ? "等待 AI 回答…" : "等待 turn 结束…"
            return EvolutionState(
                projectID: context.projectID,
                status: .waiting,
                fixedPrompts: fixed,
                parsedSuggestions: parsed,
                statusDetail: detail
            )
        }

        if context.turnStatus == .streaming {
            return EvolutionState(
                projectID: context.projectID,
                status: .busy,
                fixedPrompts: fixed,
                parsedSuggestions: parsed,
                statusDetail: "对话进行中…"
            )
        }

        let detail: String
        if metaFilled {
            detail = "固定提问已填入 · 发送后解析"
        } else if !parsed.isEmpty {
            detail = "已拆解 \(parsed.count) 条"
        } else {
            detail = "点固定提问 → 发送 → 自动拆解"
        }

        let status: EvolutionPanelStatus
        if metaFilled {
            status = .metaFilled
        } else if context.lastPrompt.isEmpty && context.lastAnswer.isEmpty {
            status = .needConversation
        } else {
            status = .ready
        }

        return EvolutionState(
            projectID: context.projectID,
            status: status,
            fixedPrompts: fixed,
            parsedSuggestions: parsed,
            statusDetail: detail
        )
    }

    @discardableResult
    static func parseLatestAnswer(snapshot: PortalSnapshot) -> (EvolutionState, String?) {
        guard let context = EvolutionContextBuilder.build(snapshot: snapshot) else {
            return (.empty, "请先点选项目")
        }
        let rawAnswer = rawAnswerText(snapshot: snapshot, context: context)
        let result = EvolutionAnswerSplitter.split(rawAnswer)
        if result.suggestions.isEmpty {
            let err = result.error ?? "无建议"
            return (state(from: snapshot, parseError: err), err)
        }
        EvolutionStore.setParsedSuggestions(result.suggestions, for: context.projectID)
        EvolutionStore.setLastAutoParsedFingerprint(
            EvolutionPromptFactory.answerFingerprint(rawAnswer),
            for: context.projectID
        )
        EvolutionStore.clearWait()
        // Soft warning only matters when nothing usable was produced.
        return (state(from: snapshot), result.suggestions.isEmpty ? result.error : nil)
    }

    /// Watch every new assistant answer: if it matches fixed-ask output shape, parse into chips.
    @discardableResult
    static func autoParseIfFormattedAnswer(snapshot: PortalSnapshot) -> Bool {
        guard let context = EvolutionContextBuilder.build(snapshot: snapshot) else { return false }
        guard context.turnStatus != .streaming else { return false }
        // Active wait path is owned by tickWait (status + baseline).
        if EvolutionStore.isWaiting(for: context.projectID) { return false }

        let raw = rawAnswerText(snapshot: snapshot, context: context)
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        guard EvolutionPromptFactory.looksLikeListOrJSONAnswer(raw) else { return false }

        let fingerprint = EvolutionPromptFactory.answerFingerprint(raw)
        if EvolutionStore.lastAutoParsedFingerprint(for: context.projectID) == fingerprint {
            return false
        }

        let result = EvolutionAnswerSplitter.split(raw)
        // Ignore weak whole-answer fallback — only structured list/JSON.
        let structured = result.suggestions.filter { $0.id != "parsed-whole" }
        EvolutionStore.setLastAutoParsedFingerprint(fingerprint, for: context.projectID)
        guard !structured.isEmpty else { return false }

        EvolutionStore.setParsedSuggestions(structured, for: context.projectID)
        return true
    }

    static func rawAnswerText(snapshot: PortalSnapshot, context: EvolutionContext) -> String {
        if let session = snapshot.feed.first(where: { $0.projectLabel == context.projectID })
            ?? snapshot.feed.first(where: { $0.id == context.sessionID }) {
            let raw = TranscriptPreviewReader.lastAssistantRaw(url: session.fileURL)
            if !raw.isEmpty { return raw }
        }
        return context.lastAnswer
    }

    enum WaitTick {
        case idle
        case stillWaiting
        case parsed(EvolutionState)
        case failed(String)
        case timedOut
    }

    static func tickWait(snapshot: PortalSnapshot) -> WaitTick {
        guard var wait = EvolutionStore.currentWait() else { return .idle }

        if Date().timeIntervalSince(wait.startedAt) > MCConfig.evolutionWaitTimeout {
            EvolutionStore.clearWait()
            return .timedOut
        }

        guard let context = EvolutionContextBuilder.build(snapshot: snapshot),
              context.projectID == wait.projectID else {
            return .stillWaiting
        }

        if context.turnStatus == .streaming {
            EvolutionStore.markSawStreaming()
            return .stillWaiting
        }

        wait = EvolutionStore.currentWait() ?? wait

        let session = snapshot.feed.first { $0.projectLabel == context.projectID }
        let raw = rawAnswerText(snapshot: snapshot, context: context)
        let fingerprint = EvolutionPromptFactory.answerFingerprint(raw)
        let promptIsAsk = EvolutionFixedPrompts.looksLikeFixedPrompt(context.lastPrompt)
        let answerLooks = EvolutionPromptFactory.looksLikeEvolutionAnswer(raw)
            || looksLikeListAnswer(raw)

        let sessionChanged = (session?.id ?? context.sessionID) != wait.baselineSessionID
        let mtimeAdvanced: Bool = {
            guard let now = session?.modifiedAt, let base = wait.baselineModifiedAt else {
                return sessionChanged
            }
            return now > base.addingTimeInterval(0.5)
        }()
        let answerChanged = fingerprint != wait.baselineAnswerFingerprint
        let progressed = wait.sawStreaming || sessionChanged || mtimeAdvanced || answerChanged || promptIsAsk

        guard progressed else { return .stillWaiting }

        guard promptIsAsk || answerLooks else {
            if wait.sawStreaming || sessionChanged {
                EvolutionStore.clearWait()
                return .failed("最近一轮不是自进化提问，已取消等待")
            }
            return .stillWaiting
        }

        if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .stillWaiting
        }

        if context.turnStatus != .ended && !answerLooks {
            return .stillWaiting
        }

        let result = EvolutionAnswerSplitter.split(raw)
        if result.suggestions.isEmpty {
            let err = result.error ?? "无建议"
            EvolutionStore.clearWait()
            return .failed(err)
        }
        EvolutionStore.setParsedSuggestions(result.suggestions, for: context.projectID)
        EvolutionStore.setLastAutoParsedFingerprint(fingerprint, for: context.projectID)
        EvolutionStore.clearWait()
        return .parsed(state(from: snapshot))
    }

    private static func looksLikeListAnswer(_ text: String) -> Bool {
        let lines = text.split(whereSeparator: \.isNewline).prefix(40)
        var numbered = 0
        for line in lines {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.range(of: #"^\d+[\.、\)]\s+"#, options: .regularExpression) != nil {
                numbered += 1
            }
        }
        return numbered >= 2
    }
}
