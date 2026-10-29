import Foundation

enum EvolutionPromptFactory {
    static let skillName = "ai-self-evolve"

    /// Meta-prompt that asks Cursor Agent to run the skill and emit JSON suggestions.
    static func metaPrompt(from context: EvolutionContext) -> String {
        let prompt = clip(context.lastPrompt, limit: 3500)
        let answer = clip(context.lastAnswer, limit: 4500)
        let hints = clip(context.projectHints, limit: 2400)

        return """
        请严格按 skill `\(skillName)` 执行。

        ## EvolutionContext
        - project: \(context.projectID)
        - turn_status: \(context.turnStatus.shortLabel)
        - session_id: \(context.sessionID ?? "无")

        ### last_user_prompt
        \(prompt.isEmpty ? "（空）" : prompt)

        ### last_assistant_answer
        \(answer.isEmpty ? "（空）" : answer)

        ### project_hints
        （含 README / 规则 / 近期 git oneline 摘要；非全量历史。建议先据此定位，再按需 git show / 读源码。）
        \(hints)

        ## 要求
        只输出 3–7 条下一步提示词建议的 JSON 数组（可包在 ```json 围栏中），字段含 id/kind/title/prompt/rationale。建议须贴合近期演进，不要空泛口号。不要写前言或总结。
        """
    }

    /// Detect whether an assistant answer looks like our evolution meta reply (for parse CTA).
    static func looksLikeEvolutionAnswer(_ text: String) -> Bool {
        let t = text.lowercased()
        if t.contains("\"kind\"") && t.contains("\"prompt\"") { return true }
        if t.contains("\"rationale\"") && t.contains("\"title\"") { return true }
        if t.contains(skillName) && t.contains("\"prompt\"") { return true }
        return false
    }

    /// User message that asked the Agent to run the self-evolve skill / fixed ask.
    static func looksLikeMetaPrompt(_ text: String) -> Bool {
        EvolutionFixedPrompts.looksLikeFixedPrompt(text)
    }

    /// Soft signal that an assistant reply is list/JSON shaped for evolution.
    static func looksLikeListOrJSONAnswer(_ text: String) -> Bool {
        if looksLikeEvolutionAnswer(text) { return true }
        let lines = text.split(whereSeparator: \.isNewline).prefix(40)
        var n = 0
        for line in lines {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.range(of: #"^\d+[\.、\)]\s+"#, options: .regularExpression) != nil { n += 1 }
        }
        return n >= 2
    }

    static func answerFingerprint(_ text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(t.count):\(t.prefix(80))"
    }

    private static func clip(_ text: String, limit: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return trimmed }
        let idx = trimmed.index(trimmed.startIndex, offsetBy: limit)
        return String(trimmed[..<idx]) + "\n…（已截断）"
    }
}
