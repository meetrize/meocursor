import Foundation

enum EvolutionResultParser {
    struct ParseResult {
        var suggestions: [EvolutionSuggestion]
        var error: String?
    }

    static func parse(_ raw: String) -> ParseResult {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return ParseResult(suggestions: [], error: "最近回答为空")
        }

        if let fromFence = extractJSONFence(text), let items = decodeArray(fromFence) {
            return ParseResult(suggestions: items, error: items.isEmpty ? "JSON 数组为空" : nil)
        }
        if let fromBracket = extractFirstArray(text), let items = decodeArray(fromBracket) {
            return ParseResult(suggestions: items, error: items.isEmpty ? "JSON 数组为空" : nil)
        }
        return ParseResult(suggestions: [], error: "未能从回答中解析出建议 JSON")
    }

    // MARK: - Extract

    private static func extractJSONFence(_ text: String) -> String? {
        guard let startRange = text.range(of: "```json", options: .caseInsensitive)
                ?? text.range(of: "```JSON") else {
            // Generic fence: ``` … ```
            guard let generic = text.range(of: "```") else { return nil }
            let after = text[generic.upperBound...]
            guard let end = after.range(of: "```") else { return nil }
            return String(after[..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let after = text[startRange.upperBound...]
        // Skip optional newline after language tag
        var body = after
        if body.first == "\n" { body = body.dropFirst() }
        guard let end = body.range(of: "```") else {
            return String(body).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return String(body[..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func extractFirstArray(_ text: String) -> String? {
        guard let start = text.firstIndex(of: "[") else { return nil }
        var depth = 0
        var inString = false
        var escape = false
        for i in text[start...].indices {
            let ch = text[i]
            if inString {
                if escape {
                    escape = false
                } else if ch == "\\" {
                    escape = true
                } else if ch == "\"" {
                    inString = false
                }
                continue
            }
            switch ch {
            case "\"":
                inString = true
            case "[":
                depth += 1
            case "]":
                depth -= 1
                if depth == 0 {
                    return String(text[start...i])
                }
            default:
                break
            }
        }
        return nil
    }

    // MARK: - Decode

    private static func decodeArray(_ json: String) -> [EvolutionSuggestion]? {
        guard let data = json.data(using: .utf8),
              let any = try? JSONSerialization.jsonObject(with: data) else { return nil }

        let rows: [[String: Any]]
        if let arr = any as? [[String: Any]] {
            rows = arr
        } else if let obj = any as? [String: Any],
                  let arr = obj["suggestions"] as? [[String: Any]] {
            rows = arr
        } else {
            return nil
        }

        var out: [EvolutionSuggestion] = []
        for (index, row) in rows.enumerated() {
            guard let prompt = stringValue(row["prompt"])?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !prompt.isEmpty else { continue }
            let kindRaw = stringValue(row["kind"])?.lowercased() ?? "related"
            let kind = EvolutionKind(rawValue: kindRaw) ?? .related
            let id = stringValue(row["id"]).flatMap { $0.isEmpty ? nil : $0 } ?? "item-\(index + 1)"
            let title = stringValue(row["title"]).flatMap { $0.isEmpty ? nil : $0 } ?? kind.label
            let rationale = stringValue(row["rationale"]) ?? ""
            out.append(EvolutionSuggestion(
                id: id,
                kind: kind,
                title: title,
                prompt: prompt,
                rationale: rationale,
                source: .skill
            ))
        }
        return out
    }

    private static func stringValue(_ any: Any?) -> String? {
        if let s = any as? String { return s }
        if let n = any as? NSNumber { return n.stringValue }
        return nil
    }
}
