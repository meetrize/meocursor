import Foundation

/// Local, offline candidates so the panel is useful before Skill results arrive.
enum EvolutionHeuristicEngine {
    static func suggestions(from context: EvolutionContext) -> [EvolutionSuggestion] {
        let prompt = context.lastPrompt
        let answer = context.lastAnswer
        let project = context.projectID
        let combined = prompt + "\n" + answer

        var items: [EvolutionSuggestion] = []
        let gaps = detectGaps(in: combined)

        if !prompt.isEmpty || !answer.isEmpty {
            if gaps.contains(.incomplete) {
                items.append(EvolutionSuggestion(
                    id: "h-complete",
                    kind: .complete,
                    title: "补齐上轮未完成项",
                    prompt: """
                    针对项目「\(project)」上一轮对话：请对照最近一次用户需求与你的回答，列出仍未完成、未落地或含糊的点，并逐项补齐实现。不要扩大到无关需求；改完说明改了哪些文件。

                    上一轮用户要点（摘要）：
                    \(clip(prompt, 800))
                    """,
                    rationale: "检测到未完成/后续类表述或半截交付信号",
                    source: .heuristic
                ))
            }

            if gaps.contains(.untested) || gaps.contains(.incomplete) {
                items.append(EvolutionSuggestion(
                    id: "h-verify",
                    kind: .verify,
                    title: "编译并给出验收步骤",
                    prompt: """
                    项目「\(project)」：请对上一轮改动做收尾验证——能编译/安装的请跑现有脚本（如有 ./Scripts/install.sh 或 build 脚本请执行），并给出简短手动验收清单（点哪里、期望看到什么）。不要新开大功能。
                    """,
                    rationale: "实现后缺明确验收路径",
                    source: .heuristic
                ))
            }

            if gaps.contains(.unconsidered) {
                items.append(EvolutionSuggestion(
                    id: "h-harden",
                    kind: .harden,
                    title: "补边界与失败路径",
                    prompt: """
                    项目「\(project)」：审视上一轮实现，补上未考虑的边界（空态、未选项目、权限失败、忙碌中、解析失败等）与用户可见错误提示。保持改动最小，列出验收点。
                    """,
                    rationale: "对话中较少涉及错误/边界",
                    source: .heuristic
                ))
            }
        }

        items.append(EvolutionSuggestion(
            id: "h-related",
            kind: .related,
            title: "提出下一个相关需求",
            prompt: """
            基于项目「\(project)」当前功能与最近一次 AI 对话，提出 1 个紧贴现有能力的下一步需求，并直接实现其中最小可用切片（或若需先方案则先给简洁方案再问是否开写）。避免重复已完成工作。

            最近对话摘要：
            用户：\(clip(prompt, 500))
            AI：\(clip(answer, 500))
            """,
            rationale: "在现有能力旁延伸，而非另起炉灶",
            source: .heuristic
        ))

        if gaps.isEmpty || gaps == [.polished] {
            items.append(EvolutionSuggestion(
                id: "h-explore",
                kind: .explore,
                title: "一个有依据的创意",
                prompt: """
                项目「\(project)」上一轮看起来已较完整。请结合本项目定位（多项目 Cursor 旁路监控 / Portal）与最近对话，提出 1 个有依据的产品或交互创意，说明为何值得做、最小实现路径，以及是否与现有「发提示词 / 活动流」能力协同。先方案后实现，等我确认再写大改动。
                """,
                rationale: "上轮缺口信号弱，转向创意探索",
                source: .heuristic
            ))
        }

        items.append(EvolutionSuggestion(
            id: "h-skill-refresh",
            kind: .explore,
            title: "用 Skill 生成更高质量建议",
            prompt: EvolutionPromptFactory.metaPrompt(from: context),
            rationale: "点击「刷新」也会填入同类元提示词；解析回答后可替换本列表",
            source: .heuristic
        ))

        // Cap 7
        return Array(items.prefix(7))
    }

    private enum Gap: Hashable {
        case incomplete
        case untested
        case unconsidered
        case polished
    }

    private static func detectGaps(in text: String) -> Set<Gap> {
        let lower = text.lowercased()
        var gaps = Set<Gap>()

        let incompleteKeys = ["todo", "未完成", "未实现", "后续", "下一步", "暂时", "先不", "可选", "尚未", "待补", "半截", "未完善"]
        let testKeys = ["未测", "未测试", "没有测", "待验证", "验收", "手动测", "冒烟", "未跑"]
        let edgeKeys = ["边界", "失败", "错误", "权限", "空态", "兜底", "异常"]

        if incompleteKeys.contains(where: { lower.contains($0.lowercased()) }) {
            gaps.insert(.incomplete)
        }
        if testKeys.contains(where: { lower.contains($0.lowercased()) }) {
            gaps.insert(.untested)
        }
        // If answer is long but never mentions edge/error — soft signal
        if text.count > 200 && !edgeKeys.contains(where: { lower.contains($0.lowercased()) }) {
            gaps.insert(.unconsidered)
        }
        if gaps.isEmpty {
            gaps.insert(.polished)
        }
        return gaps
    }

    private static func clip(_ text: String, _ limit: Int) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return "（无）" }
        guard t.count > limit else { return t }
        let idx = t.index(t.startIndex, offsetBy: limit)
        return String(t[..<idx]) + "…"
    }
}
