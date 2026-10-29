import Foundation

/// Catalog of always-available “ask Cursor how to evolve this project” prompts.
enum EvolutionFixedPrompts {
    /// Embedded in every fixed prompt so we can detect send → wait → parse.
    static let marker = "【MeoCursor自进化·固定提问】"

    static let analysisContract = """
    ## 分析要求（提高针对性）
    1. 优先依据下方「项目要点」中的 README / 规则 / **近期 git 摘要**，归纳当前能力地图与近期演进，再给建议。
    2. **不要**假设已读完全部提交历史；也不要空转「请阅读所有 commits」。若某条建议依赖具体改动，再按需 `git show <hash>` 或阅读相关源码 / `docs/`。
    3. 建议须贴合本仓库真实模块与近期意图，避免空泛产品口号。
    """

    static let outputContract = """
    ## 输出要求（便于 MeoCursor 拆成可点选提示词）
    1. 先简要分析（可短），再给出 **3～8 条** 可执行建议。
    2. 每条建议用编号列表，格式严格如下：
       1. **短标题**
          可直接发给 Agent 的完整提示词（含目标、约束、验收；一两段即可）
    3. 若方便，文末再附一段 ```json 数组，元素字段：id, kind(complete|verify|harden|related|explore), title, prompt, rationale。
    4. 不要只给空泛口号；每条 prompt 应可单独复制执行。
    """

    static func all(for context: EvolutionContext) -> [EvolutionSuggestion] {
        let p = context.projectID
        let hints = context.projectHints.trimmingCharacters(in: .whitespacesAndNewlines)
        let hintBlock = hints.isEmpty || hints.contains("未在常见路径")
            ? ""
            : "\n\n### 项目要点（自动摘录，含近期 git；可能不完整）\n\(clip(hints, 2400))\n"

        return [
            make(
                id: "fixed-next-step",
                kind: .related,
                title: "下一步该做什么",
                body: """
                \(marker)
                结合本项目「\(p)」的代码结构、近期改动意图（见 git 摘要），以及最近一次对话中暴露的问题，请建议我**下一步最该做什么**（按优先级排序）。
                \(analysisContract)
                \(hintBlock)
                \(recentBlock(context))
                \(outputContract)
                """
            ),
            make(
                id: "fixed-improve",
                kind: .complete,
                title: "有哪些可完善",
                body: """
                \(marker)
                结合项目「\(p)」当前功能与进度（以 README + 近期 git 为准），请指出**可以完善的地方**（功能缺口、体验、稳定性、文档等），并给出可执行的下一步提示词。
                \(analysisContract)
                \(hintBlock)
                \(recentBlock(context))
                \(outputContract)
                """
            ),
            make(
                id: "fixed-innovate",
                kind: .explore,
                title: "创新方向",
                body: """
                \(marker)
                结合项目「\(p)」已有功能与定位（多项目 Cursor 旁路监控 Portal）及近期演进，请提出**有依据的创新方向**（不要脱离本产品），每条说明价值与最小落地路径，并写成可发给 Agent 的提示词。
                \(analysisContract)
                \(hintBlock)
                \(outputContract)
                """
            ),
            make(
                id: "fixed-test",
                kind: .verify,
                title: "测试与收尾缺口",
                body: """
                \(marker)
                针对项目「\(p)」最近实现（git 摘要）与对话，请列出**测试 / 验收 / 收尾**上仍缺的事项（编译、安装、手测路径、边界用例），并写成可直接执行的提示词列表。
                \(analysisContract)
                \(hintBlock)
                \(recentBlock(context))
                \(outputContract)
                """
            ),
            make(
                id: "fixed-ux",
                kind: .harden,
                title: "交互与体验痛点",
                body: """
                \(marker)
                从真实使用角度审视项目「\(p)」（项目墙、活动流、自进化区、提示词发送、拖拽布局等），结合近期改动，指出**交互痛点与易错点**，并给出可点选的修复提示词。
                \(analysisContract)
                \(hintBlock)
                \(outputContract)
                """
            ),
            make(
                id: "fixed-debt",
                kind: .harden,
                title: "技术债与风险",
                body: """
                \(marker)
                结合「\(p)」代码、架构与近期提交，指出当前最值得还的**技术债 / 风险**（信号误判、权限、刷新性能、解析脆弱等），每条给出最小修复提示词与验收点。
                \(analysisContract)
                \(hintBlock)
                \(outputContract)
                """
            ),
            make(
                id: "fixed-skill-json",
                kind: .explore,
                title: "按 Skill 只出 JSON",
                body: EvolutionPromptFactory.metaPrompt(from: context)
            ),
        ]
    }

    static func looksLikeFixedPrompt(_ text: String) -> Bool {
        let t = text.lowercased()
        return text.contains(marker)
            || t.contains(EvolutionPromptFactory.skillName)
            || t.contains("evolutioncontext")
    }

    // MARK: - Helpers

    private static func make(id: String, kind: EvolutionKind, title: String, body: String) -> EvolutionSuggestion {
        EvolutionSuggestion(
            id: id,
            kind: kind,
            title: title,
            prompt: body.trimmingCharacters(in: .whitespacesAndNewlines),
            rationale: "固定提问 · 发送后解析回答可得拆解列表",
            source: .fixed
        )
    }

    private static func recentBlock(_ context: EvolutionContext) -> String {
        let u = clip(context.lastPrompt, 600)
        let a = clip(context.lastAnswer, 600)
        if u == "（无）", a == "（无）" { return "" }
        return """

        ### 最近一轮对话（摘要）
        用户：\(u)
        AI：\(a)
        """
    }

    private static func clip(_ text: String, _ limit: Int) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return "（无）" }
        guard t.count > limit else { return t }
        let idx = t.index(t.startIndex, offsetBy: limit)
        return String(t[..<idx]) + "…"
    }
}
