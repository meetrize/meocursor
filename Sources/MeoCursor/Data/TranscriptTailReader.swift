import Foundation

struct TranscriptTailResult: Equatable {
    /// True only when the **last complete JSON line** has top-level `type == turn_ended`.
    var sawTurnEnded: Bool
    var endedStatus: String?
    /// `error` string from a `turn_ended` row (Connection failed / deadline / …).
    var endedError: String?
    /// Rough role/type of the last complete line: turn_ended / user / assistant / other.
    var lastLineKind: String
    /// True when the file ends with a partial (not yet closed) JSONL line — strong Busy signal.
    var hasIncompleteTrailer: Bool
}

enum TranscriptTailReader {
    /// Read at most `MCConfig.tailReadBytes` from the end of the file.
    static func inspect(url: URL) -> TranscriptTailResult {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return TranscriptTailResult(
                sawTurnEnded: false,
                endedStatus: nil,
                endedError: nil,
                lastLineKind: "missing",
                hasIncompleteTrailer: false
            )
        }
        defer { try? handle.close() }

        let size: UInt64
        do {
            size = try handle.seekToEnd()
        } catch {
            return TranscriptTailResult(
                sawTurnEnded: false,
                endedStatus: nil,
                endedError: nil,
                lastLineKind: "error",
                hasIncompleteTrailer: false
            )
        }
        guard size > 0 else {
            return TranscriptTailResult(
                sawTurnEnded: false,
                endedStatus: nil,
                endedError: nil,
                lastLineKind: "empty",
                hasIncompleteTrailer: false
            )
        }

        let readCount = min(UInt64(MCConfig.tailReadBytes), size)
        let offset = size - readCount
        do {
            try handle.seek(toOffset: offset)
        } catch {
            return TranscriptTailResult(
                sawTurnEnded: false,
                endedStatus: nil,
                endedError: nil,
                lastLineKind: "error",
                hasIncompleteTrailer: false
            )
        }
        let data = handle.readData(ofLength: Int(readCount))
        guard let text = decodeTailUTF8(data) else {
            // Should be rare after lossy fallback; treat as unknown (not open-turn).
            return TranscriptTailResult(
                sawTurnEnded: false,
                endedStatus: nil,
                endedError: nil,
                lastLineKind: "error",
                hasIncompleteTrailer: false
            )
        }

        let incomplete = hasIncompleteTrailer(in: text)

        // Only the last complete JSON object counts.
        // Must parse top-level keys — never substring-match `"type":"turn_ended"`
        // (assistant text / tool payloads often embed that string and caused false Idle).
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        for line in lines.reversed() {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("{"), trimmed.hasSuffix("}") else { continue }
            guard let obj = parseObject(trimmed) else { continue }

            if let type = obj["type"] as? String, type == "turn_ended" {
                let status = obj["status"] as? String
                let err = (obj["error"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return TranscriptTailResult(
                    sawTurnEnded: true,
                    endedStatus: status,
                    endedError: (err?.isEmpty == false) ? err : nil,
                    lastLineKind: "turn_ended",
                    hasIncompleteTrailer: incomplete
                )
            }
            if let role = obj["role"] as? String {
                if role == "user" {
                    return TranscriptTailResult(
                        sawTurnEnded: false,
                        endedStatus: nil,
                        endedError: nil,
                        lastLineKind: "user",
                        hasIncompleteTrailer: incomplete
                    )
                }
                if role == "assistant" {
                    return TranscriptTailResult(
                        sawTurnEnded: false,
                        endedStatus: nil,
                        endedError: nil,
                        lastLineKind: "assistant",
                        hasIncompleteTrailer: incomplete
                    )
                }
            }
            if let type = obj["type"] as? String {
                return TranscriptTailResult(
                    sawTurnEnded: false,
                    endedStatus: nil,
                    endedError: nil,
                    lastLineKind: type,
                    hasIncompleteTrailer: incomplete
                )
            }
            return TranscriptTailResult(
                sawTurnEnded: false,
                endedStatus: nil,
                endedError: nil,
                lastLineKind: "other",
                hasIncompleteTrailer: incomplete
            )
        }

        return TranscriptTailResult(
            sawTurnEnded: false,
            endedStatus: nil,
            endedError: nil,
            lastLineKind: "unknown",
            hasIncompleteTrailer: incomplete
        )
    }

    /// Skip leading UTF-8 continuation bytes so a mid-codepoint cut does not fail the whole decode.
    /// Falls back to lossy decoding — never return nil solely because the window split a Chinese char
    /// (that used to make `sawTurnEnded` false and stick Busy for up to `activeTurnWindow`).
    static func decodeTailUTF8(_ data: Data) -> String? {
        guard !data.isEmpty else { return "" }
        var start = data.startIndex
        let end = data.endIndex
        while start < end && (data[start] & 0xC0) == 0x80 {
            start = data.index(after: start)
        }
        let sliced = data[start..<end]
        if sliced.isEmpty { return "" }
        if let strict = String(data: Data(sliced), encoding: .utf8) {
            return strict
        }
        return String(decoding: sliced, as: UTF8.self)
    }

    /// Non-whitespace content after the last complete `{…}` line ⇒ next JSONL row still buffering.
    static func hasIncompleteTrailer(in text: String) -> Bool {
        guard let last = text.lastIndex(where: { !$0.isWhitespace && !$0.isNewline }) else {
            return false
        }
        return text[last] != "}"
    }

    private static func parseObject(_ jsonLine: String) -> [String: Any]? {
        guard let data = jsonLine.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}
