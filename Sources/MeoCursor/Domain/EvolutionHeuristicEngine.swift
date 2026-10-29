import Foundation

/// Local, offline candidates so the panel is useful before Skill results arrive.
/// Always returns a full catalog of next-step prompts (完善 / 测试 / 提高 / 新需求 / 创意…).
enum EvolutionHeuristicEngine {
    static func suggestions(from context: EvolutionContext) -> [EvolutionSuggestion] {
        let prompt = context.lastPrompt
        let answer = context.lastAnswer
        let project = context.projectID
        let combined = prompt + "\n" + answer
        let gaps = detectGaps(in: combined)

        var items: [EvolutionSuggestion] = []

        // —— 完善 ——
        items.append(EvolutionSuggestion(
            id: "h-complete-gaps",
            kind: .complete,
            title: "补齐上轮未完成项",
            prompt: """
            针对项目「\(project)」上一轮对话：请对照最近一次用户需求与你的回答，列出仍未完成、未落地或含糊的点，并逐项补齐实现。不要扩大到无关需求；改完说明改了哪些文件。

            上一轮用户要点（摘要）：
            \(clip(prompt, 800))

            上一轮 AI 回答（摘要）：
            \(clip(answer, 800))
            """,
            rationale: gaps.contains(.incomplete)
                ? "检测到未完成/后续类表述"
                : "主动扫描是否仍有未闭环项",
            source: .heuristic
        ))

        items.append(EvolutionSuggestion(
            id: "h-complete-docs",
            kind: .complete,
            title: "同步 README / 方案文档",
            prompt: """
            项目「\(project)」：对照上一轮代码改动，更新 README 与相关 docs（若有 evolution/design 文档一并核对），只补与本次功能相关的使用说明，不要空写。
            """,
            rationale: "实现后文档常滞后",
            source: .heuristic
        ))

        // —— 收尾 / 测试 ——
        items.append(EvolutionSuggestion(
            id: "h-verify-build",
            kind: .verify,
            title: "编译安装并冒烟",
            prompt: """
            项目「\(project)」：请对上一轮改动做收尾验证——执行可用的构建/安装脚本（如 ./Scripts/install.sh --no-open 或 ./Scripts/build.sh），确认编译通过；并给出简短手动验收清单（点哪里、期望看到什么）。不要新开大功能。
            """,
            rationale: gaps.contains(.untested) ? "对话提示缺少验收" : "每次改动后应有编译与冒烟",
            source: .heuristic
        ))

        items.append(EvolutionSuggestion(
            id: "h-verify-ui",
            kind: .verify,
            title: "按交互路径手测 UI",
            prompt: """
            项目「\(project)」：根据上一轮涉及的 UI（如自进化区、提示词输入、拖拽分隔、悬停提示），列出并执行手测步骤：悬停、点击填入、拖拽调高、刷新/解析等。报告通过与失败项；失败则直接修。
            """,
            rationale: "Portal 交互需真机点按验证",
            source: .heuristic
        ))

        // —— 提高 ——
        items.append(EvolutionSuggestion(
            id: "h-harden-edge",
            kind: .harden,
            title: "补边界与失败路径",
            prompt: """
            项目「\(project)」：审视上一轮实现，补上未考虑的边界（空态、未选项目、权限失败、忙碌中、解析失败、列表刷新时点击等）与用户可见错误提示。保持改动最小，列出验收点。
            """,
            rationale: gaps.contains(.unconsidered) ? "对话较少谈及错误/边界" : "加固交互与失败态",
            source: .heuristic
        ))

        items.append(EvolutionSuggestion(
            id: "h-harden-perf",
            kind: .harden,
            title: "减少无谓刷新与闪烁",
            prompt: """
            项目「\(project)」：检查上一轮相关 UI 是否在 1s 扫描中被整表重建导致闪烁或点击丢失；改为按 id 增量更新，并确认悬停提示/点选填入在刷新下仍稳定。
            """,
            rationale: "监控大屏高频刷新时易抖",
            source: .heuristic
        ))

        // —— 新需求 ——
        items.append(EvolutionSuggestion(
            id: "h-related-next",
            kind: .related,
            title: "提出下一个相关需求",
            prompt: """
            基于项目「\(project)」当前功能与最近一次 AI 对话，提出 1 个紧贴现有能力的下一步需求，并直接实现其中最小可用切片（或若需先方案则先给简洁方案再问是否开写）。避免重复已完成工作。

            最近对话摘要：
            用户：\(clip(prompt, 500))
            AI：\(clip(answer, 500))
            """,
            rationale: "在现有能力旁延伸",
            source: .heuristic
        ))

        items.append(EvolutionSuggestion(
            id: "h-related-ux",
            kind: .related,
            title: "优化自进化区体验",
            prompt: """
            项目「\(project)」：针对「AI 自进化区」提出并实现 1 个小而明确的体验改进（例如提示跟随鼠标、建议分类筛选、一键复制提示词、显示条数统计等）。先说改哪一点，再最小实现并说明如何验收。
            """,
            rationale: "自进化区仍可打磨交互",
            source: .heuristic
        ))

        // —— 创意 ——
        items.append(EvolutionSuggestion(
            id: "h-explore-idea",
            kind: .explore,
            title: "一个有依据的创意",
            prompt: """
            项目「\(project)」：请结合本项目定位（多项目 Cursor 旁路监控 / Portal）与最近对话，提出 1 个有依据的产品或交互创意，说明为何值得做、最小实现路径，以及是否与现有「发提示词 / 活动流 / 自进化」能力协同。先方案后实现，等我确认再写大改动。
            """,
            rationale: "探索下一阶段产品方向",
            source: .heuristic
        ))

        items.append(EvolutionSuggestion(
            id: "h-skill-refresh",
            kind: .explore,
            title: "用 Skill 生成更高质量建议",
            prompt: EvolutionPromptFactory.metaPrompt(from: context),
            rationale: "点此项或点「刷新」均可触发 Skill 产出 JSON 建议",
            source: .heuristic
        ))

        return items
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
