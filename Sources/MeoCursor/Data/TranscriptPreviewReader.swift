import Foundation

struct TranscriptPreview: Equatable {
    var prompt: String
    var answer: String

    static let empty = TranscriptPreview(prompt: "", answer: "")
}

/// Extract latest user prompt + latest assistant text answer from a jsonl transcript.
/// Reads only a tail window; never loads the whole file.
enum TranscriptPreviewReader {
    private static var cache: [String: (size: Int64, mtime: Date, preview: TranscriptPreview)] = [:]
    private static let lock = NSLock()

    static func preview(url: URL, size: Int64, mtime: Date) -> TranscriptPreview {
        let key = url.path
        lock.lock()
        defer { lock.unlock() }
        if let hit = cache[key], hit.size == size, hit.mtime == mtime {
            return hit.preview
        }
        let built = build(url: url)
        cache[key] = (size, mtime, built)
        // Bound cache size
        if cache.count > 80 {
            cache.removeAll(keepingCapacity: true)
            cache[key] = (size, mtime, built)
        }
        return built
    }

    private static func build(url: URL) -> TranscriptPreview {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return .empty }
        defer { try? handle.close() }

        let size: UInt64
        do { size = try handle.seekToEnd() } catch { return .empty }
        guard size > 0 else { return .empty }

        let readCount = min(UInt64(MCConfig.previewReadBytes), size)
        do { try handle.seek(toOffset: size - readCount) } catch { return .empty }
        let data = handle.readData(ofLength: Int(readCount))
        guard let text = String(data: data, encoding: .utf8) else { return .empty }

        var lastPrompt: String?
        var lastAnswer: String?

        // Walk forward so later messages overwrite earlier ones within the window.
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("{"), trimmed.hasSuffix("}"), let obj = parseObject(trimmed) else {
                continue
            }
            if obj["type"] as? String == "turn_ended" { continue }
            guard let role = obj["role"] as? String else { continue }
            let texts = textParts(from: obj)
            guard !texts.isEmpty else { continue }
            let joined = texts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !joined.isEmpty else { continue }

            if role == "user" {
                let cleaned = cleanUserText(joined)
                if !cleaned.isEmpty { lastPrompt = cleaned }
            } else if role == "assistant" {
                // Prefer messages that contain actual prose (skip tool-only blobs).
                let cleaned = cleanAssistantText(joined)
                if !cleaned.isEmpty { lastAnswer = cleaned }
            }
        }

        return TranscriptPreview(
            prompt: lastPrompt ?? "",
            answer: lastAnswer ?? ""
        )
    }

    private static func parseObject(_ line: String) -> [String: Any]? {
        guard let data = line.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func textParts(from obj: [String: Any]) -> [String] {
        guard let message = obj["message"] as? [String: Any] else { return [] }
        let content = message["content"]
        var out: [String] = []
        if let s = content as? String {
            out.append(s)
        } else if let arr = content as? [[String: Any]] {
            for item in arr {
                guard let type = item["type"] as? String else { continue }
                if type == "text", let t = item["text"] as? String {
                    out.append(t)
                }
            }
        }
        return out
    }

    static func cleanUserText(_ raw: String) -> String {
        var s = raw
        // Strip <timestamp>...</timestamp>
        if let re = try? NSRegularExpression(pattern: "<timestamp>[\\s\\S]*?</timestamp>", options: [.caseInsensitive]) {
            s = re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..<s.endIndex, in: s), withTemplate: "")
        }
        // Prefer inner <user_query>...</user_query>
        if let re = try? NSRegularExpression(pattern: "<user_query>\\s*([\\s\\S]*?)\\s*</user_query>", options: [.caseInsensitive]),
           let match = re.firstMatch(in: s, range: NSRange(s.startIndex..<s.endIndex, in: s)),
           match.numberOfRanges >= 2,
           let r = Range(match.range(at: 1), in: s) {
            s = String(s[r])
        }
        return collapseWhitespace(s)
    }

    static func cleanAssistantText(_ raw: String) -> String {
        collapseWhitespace(raw)
    }

    /// Last assistant message with newlines preserved (for JSON / evolution parse).
    /// Feed previews still use collapsed `preview(...)` for UI density.
    static func lastAssistantRaw(url: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        let size: UInt64
        do { size = try handle.seekToEnd() } catch { return "" }
        guard size > 0 else { return "" }
        let readCount = min(UInt64(MCConfig.previewReadBytes), size)
        do { try handle.seek(toOffset: size - readCount) } catch { return "" }
        let data = handle.readData(ofLength: Int(readCount))
        guard let text = String(data: data, encoding: .utf8) else { return "" }

        var lastAnswer: String?
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("{"), trimmed.hasSuffix("}"), let obj = parseObject(trimmed) else {
                continue
            }
            if obj["type"] as? String == "turn_ended" { continue }
            guard let role = obj["role"] as? String, role == "assistant" else { continue }
            let texts = textParts(from: obj)
            guard !texts.isEmpty else { continue }
            let joined = texts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty { lastAnswer = joined }
        }
        return lastAnswer ?? ""
    }

    private static func collapseWhitespace(_ raw: String) -> String {
        let parts = raw
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return parts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func abbreviate(_ text: String, limit: Int) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return "无" }
        if t.count <= limit { return t }
        let idx = t.index(t.startIndex, offsetBy: max(0, limit - 1))
        return String(t[..<idx]) + "…"
    }

    /// Tooltip-safe length (AppKit tooltips get unwieldy past a few KB).
    static func tooltipText(_ text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return "（空）" }
        if t.count <= MCConfig.tooltipMaxChars { return t }
        let idx = t.index(t.startIndex, offsetBy: MCConfig.tooltipMaxChars)
        return String(t[..<idx]) + "\n…（已截断）"
    }
}
