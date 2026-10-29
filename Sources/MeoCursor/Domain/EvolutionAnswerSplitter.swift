import Foundation

/// Prototype: turn a Cursor evolution answer into clickable next-step prompts.
/// Order: JSON (skill) → numbered list → markdown headings → bullets.
enum EvolutionAnswerSplitter {
    static func split(_ raw: String) -> EvolutionResultParser.ParseResult {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return EvolutionResultParser.ParseResult(suggestions: [], error: "最近回答为空")
        }

        let json = EvolutionResultParser.parse(text)
        if !json.suggestions.isEmpty {
            return json
        }

        if let numbered = parseNumberedList(text), numbered.count >= 1 {
            return EvolutionResultParser.ParseResult(suggestions: numbered, error: nil)
        }
        if let heads = parseMarkdownHeadings(text), heads.count >= 1 {
            return EvolutionResultParser.ParseResult(suggestions: heads, error: nil)
        }
        if let bullets = parseBullets(text), bullets.count >= 1 {
            return EvolutionResultParser.ParseResult(suggestions: bullets, error: nil)
        }

        // Last resort: whole answer as one “继续完善” prompt.
        let fallback = EvolutionSuggestion(
            id: "parsed-whole",
            kind: .related,
            title: "根据回答继续推进",
            prompt: """
            请根据你上一条关于本项目自进化的建议回答，选出其中最值得先做的 1～2 点并直接实现；若回答里已有可执行步骤则按步骤落地。改完说明文件与验收方式。

            --- 上一条回答 ---
            \(clip(text, 3500))
            """,
            rationale: "未能拆出列表，整段回答作为上下文",
            source: .parsed
        )
        return EvolutionResultParser.ParseResult(
            suggestions: [fallback],
            error: json.error.map { "结构化解析弱：\($0)；已提供整段回退项" }
        )
    }

    // MARK: - Numbered: "1. **title**" / "1、标题"

    private static func parseNumberedList(_ text: String) -> [EvolutionSuggestion]? {
        let pattern = #"(?m)^(?:#{1,3}\s*)?(\d+)[\.、\)]\s+\*?\*?([^\n*]+?)\*?\*?\s*$"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        let matches = re.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard matches.count >= 2 || (matches.count == 1 && text.count > 80) else { return nil }

        var items: [EvolutionSuggestion] = []
        for (i, m) in matches.enumerated() {
            guard m.numberOfRanges >= 3,
                  let titleRange = Range(m.range(at: 2), in: text) else { continue }
            let title = String(text[titleRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }

            let bodyStart = m.range.upperBound
            let bodyEnd: Int
            if i + 1 < matches.count {
                bodyEnd = matches[i + 1].range.location
            } else {
                bodyEnd = ns.length
            }
            var detail = ""
            if bodyEnd > bodyStart {
                detail = ns.substring(with: NSRange(location: bodyStart, length: bodyEnd - bodyStart))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            // Drop trailing JSON fence from last item detail if present.
            if let fence = detail.range(of: "```") {
                detail = String(detail[..<fence.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            }

            let prompt: String
            if detail.count > 20 {
                prompt = """
                请执行以下任务（来自项目自进化建议「\(title)」）：

                \(clip(detail, 2500))

                约束：紧贴当前仓库，改完说明文件与如何验收。
                """
            } else {
                prompt = """
                请实现：\(title)

                结合本仓库现状直接落地最小可用改动；不要扩大范围；完成后说明改了哪些文件以及如何手动验收。
                """
            }

            items.append(EvolutionSuggestion(
                id: "parsed-num-\(i + 1)",
                kind: guessKind(title: title, detail: detail),
                title: String(title.prefix(28)),
                prompt: prompt,
                rationale: "从编号列表拆解",
                source: .parsed
            ))
        }
        return items.isEmpty ? nil : Array(items.prefix(10))
    }

    // MARK: - ## Heading blocks

    private static func parseMarkdownHeadings(_ text: String) -> [EvolutionSuggestion]? {
        let pattern = #"(?m)^(#{2,3})\s+(.+)$"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        let matches = re.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard matches.count >= 2 else { return nil }

        var items: [EvolutionSuggestion] = []
        for (i, m) in matches.enumerated() {
            guard m.numberOfRanges >= 3,
                  let titleRange = Range(m.range(at: 2), in: text) else { continue }
            let title = String(text[titleRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard title.count >= 2, !title.lowercased().contains("输出要求") else { continue }

            let bodyStart = m.range.upperBound
            let bodyEnd = i + 1 < matches.count ? matches[i + 1].range.location : ns.length
            let detail = bodyEnd > bodyStart
                ? ns.substring(with: NSRange(location: bodyStart, length: bodyEnd - bodyStart))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                : ""

            items.append(EvolutionSuggestion(
                id: "parsed-h-\(i + 1)",
                kind: guessKind(title: title, detail: detail),
                title: String(title.prefix(28)),
                prompt: """
                请执行：\(title)

                \(clip(detail.isEmpty ? "结合本仓库实现最小可用改动并验收。" : detail, 2500))
                """,
                rationale: "从 Markdown 标题拆解",
                source: .parsed
            ))
        }
        return items.count >= 2 ? Array(items.prefix(10)) : nil
    }

    // MARK: - Bullets

    private static func parseBullets(_ text: String) -> [EvolutionSuggestion]? {
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        var titles: [String] = []
        for line in lines {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("- ") || t.hasPrefix("* ") || t.hasPrefix("• ") else { continue }
            var body = String(t.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            body = body.trimmingCharacters(in: CharacterSet(charactersIn: "*"))
            if body.count >= 4 { titles.append(body) }
        }
        guard titles.count >= 2 else { return nil }
        return titles.prefix(10).enumerated().map { i, title in
            EvolutionSuggestion(
                id: "parsed-b-\(i + 1)",
                kind: guessKind(title: title, detail: ""),
                title: String(title.prefix(28)),
                prompt: """
                请实现：\(title)

                结合本仓库现状直接落地；完成后说明文件与验收方式。
                """,
                rationale: "从要点列表拆解",
                source: .parsed
            )
        }
    }

    private static func guessKind(title: String, detail: String) -> EvolutionKind {
        let t = (title + detail).lowercased()
        if t.contains("测") || t.contains("验收") || t.contains("编译") || t.contains("冒烟") { return .verify }
        if t.contains("边界") || t.contains("失败") || t.contains("性能") || t.contains("债") { return .harden }
        if t.contains("创意") || t.contains("创新") || t.contains("探索") { return .explore }
        if t.contains("完善") || t.contains("补齐") || t.contains("缺口") { return .complete }
        return .related
    }

    private static func clip(_ text: String, _ limit: Int) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count > limit else { return t }
        let idx = t.index(t.startIndex, offsetBy: limit)
        return String(t[..<idx]) + "…"
    }
}
