import Foundation

/// In-memory cache of Skill-parsed suggestions + P2 wait-for-turn state.
enum EvolutionStore {
    private static var skillByProject: [String: [EvolutionSuggestion]] = [:]
    private static var wait: EvolutionWait?
    private static let lock = NSLock()

    static func skillSuggestions(for projectID: String) -> [EvolutionSuggestion]? {
        lock.lock()
        defer { lock.unlock() }
        return skillByProject[projectID]
    }

    static func setSkillSuggestions(_ items: [EvolutionSuggestion], for projectID: String) {
        lock.lock()
        defer { lock.unlock() }
        skillByProject[projectID] = items
    }

    static func clearSkillSuggestions(for projectID: String) {
        lock.lock()
        defer { lock.unlock() }
        skillByProject[projectID] = nil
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

    static func beginWait(projectID: String, context: EvolutionContext, session: TranscriptSession?) {
        lock.lock()
        defer { lock.unlock() }
        wait = EvolutionWait(
            projectID: projectID,
            startedAt: Date(),
            baselineSessionID: context.sessionID ?? session?.id,
            baselineModifiedAt: session?.modifiedAt,
            baselineAnswerFingerprint: EvolutionPromptFactory.answerFingerprint(
                context.lastAnswer.isEmpty ? (session.map { _ in "" } ?? "") : context.lastAnswer
            ),
            sawStreaming: false
        )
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

        if let parseError {
            return EvolutionState(
                projectID: context.projectID,
                status: .parseFailed(parseError),
                suggestions: displaySuggestions(context: context),
                statusDetail: "解析失败"
            )
        }

        if EvolutionStore.isWaiting(for: context.projectID) {
            let detail = context.turnStatus == .streaming ? "等待 Skill 回答中…" : "等待 turn 结束…"
            return EvolutionState(
                projectID: context.projectID,
                status: .waiting,
                suggestions: displaySuggestions(context: context),
                statusDetail: detail
            )
        }

        if context.turnStatus == .streaming {
            return EvolutionState(
                projectID: context.projectID,
                status: .busy,
                suggestions: displaySuggestions(context: context),
                statusDetail: "对话进行中…"
            )
        }

        if context.lastPrompt.isEmpty && context.lastAnswer.isEmpty {
            return EvolutionState(
                projectID: context.projectID,
                status: .needConversation,
                suggestions: displaySuggestions(context: context),
                statusDetail: context.projectID
            )
        }

        let skill = EvolutionStore.skillSuggestions(for: context.projectID)
        let detail: String
        if metaFilled {
            detail = "元提示词已填入 · 发送后自动解析"
        } else if let skill, !skill.isEmpty {
            detail = "Skill · \(skill.count) 条"
        } else {
            detail = "本地启发 · 可刷新"
        }

        return EvolutionState(
            projectID: context.projectID,
            status: metaFilled ? .metaFilled : .ready,
            suggestions: displaySuggestions(context: context),
            statusDetail: detail
        )
    }

    private static func displaySuggestions(context: EvolutionContext) -> [EvolutionSuggestion] {
        // Prefer Skill JSON only when it returned a reasonably full set; otherwise
        // show the local full catalog (完善/测试/提高/新需求/创意…).
        if let skill = EvolutionStore.skillSuggestions(for: context.projectID), skill.count >= 4 {
            return skill
        }
        return EvolutionHeuristicEngine.suggestions(from: context)
    }

    @discardableResult
    static func parseLatestAnswer(snapshot: PortalSnapshot) -> (EvolutionState, String?) {
        guard let context = EvolutionContextBuilder.build(snapshot: snapshot) else {
            return (.empty, "请先点选项目")
        }
        let rawAnswer = rawAnswerText(snapshot: snapshot, context: context)
        let result = EvolutionResultParser.parse(rawAnswer)
        if result.suggestions.isEmpty {
            let err = result.error ?? "无建议"
            return (state(from: snapshot, parseError: err), err)
        }
        EvolutionStore.setSkillSuggestions(result.suggestions, for: context.projectID)
        EvolutionStore.clearWait()
        return (state(from: snapshot), nil)
    }

    /// Prefer newline-preserving transcript read so JSON fences survive.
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

    /// Drive P2 auto-parse from each portal snapshot tick.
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

        // Refresh local wait copy after possible markSawStreaming
        wait = EvolutionStore.currentWait() ?? wait

        let session = snapshot.feed.first { $0.projectLabel == context.projectID }
        let raw = rawAnswerText(snapshot: snapshot, context: context)
        let fingerprint = EvolutionPromptFactory.answerFingerprint(raw)
        let promptIsMeta = EvolutionPromptFactory.looksLikeMetaPrompt(context.lastPrompt)
        let answerLooks = EvolutionPromptFactory.looksLikeEvolutionAnswer(raw)

        let sessionChanged = (session?.id ?? context.sessionID) != wait.baselineSessionID
        let mtimeAdvanced: Bool = {
            guard let now = session?.modifiedAt, let base = wait.baselineModifiedAt else {
                return sessionChanged
            }
            return now > base.addingTimeInterval(0.5)
        }()
        let answerChanged = fingerprint != wait.baselineAnswerFingerprint
        let progressed = wait.sawStreaming || sessionChanged || mtimeAdvanced || answerChanged || promptIsMeta

        guard progressed else { return .stillWaiting }

        // Only parse when this looks like our evolution turn.
        guard promptIsMeta || answerLooks else {
            // New unrelated turn finished while we waited — abandon wait.
            if wait.sawStreaming || sessionChanged {
                EvolutionStore.clearWait()
                return .failed("最近一轮不是进化元提示词，已取消等待")
            }
            return .stillWaiting
        }

        // Still open / unknown with empty answer — keep waiting.
        if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .stillWaiting
        }

        // Prefer ended; allow idleUnknown if answer already looks like JSON.
        if context.turnStatus != .ended && !answerLooks {
            return .stillWaiting
        }

        let result = EvolutionResultParser.parse(raw)
        if result.suggestions.isEmpty {
            let err = result.error ?? "无建议"
            EvolutionStore.clearWait()
            return .failed(err)
        }
        EvolutionStore.setSkillSuggestions(result.suggestions, for: context.projectID)
        EvolutionStore.clearWait()
        return .parsed(state(from: snapshot))
    }
}
