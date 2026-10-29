import Foundation

struct TranscriptTailResult: Equatable {
    /// True only when the **last complete JSON line** is `turn_ended`.
    var sawTurnEnded: Bool
    var endedStatus: String?
    /// Rough role/type of the last complete line: turn_ended / user / assistant / other.
    var lastLineKind: String
}

enum TranscriptTailReader {
    /// Read at most `MCConfig.tailReadBytes` from the end of the file.
    static func inspect(url: URL) -> TranscriptTailResult {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return TranscriptTailResult(sawTurnEnded: false, endedStatus: nil, lastLineKind: "missing")
        }
        defer { try? handle.close() }

        let size: UInt64
        do {
            size = try handle.seekToEnd()
        } catch {
            return TranscriptTailResult(sawTurnEnded: false, endedStatus: nil, lastLineKind: "error")
        }
        guard size > 0 else {
            return TranscriptTailResult(sawTurnEnded: false, endedStatus: nil, lastLineKind: "empty")
        }

        let readCount = min(UInt64(MCConfig.tailReadBytes), size)
        let offset = size - readCount
        do {
            try handle.seek(toOffset: offset)
        } catch {
            return TranscriptTailResult(sawTurnEnded: false, endedStatus: nil, lastLineKind: "error")
        }
        let data = handle.readData(ofLength: Int(readCount))
        guard let text = String(data: data, encoding: .utf8) else {
            return TranscriptTailResult(sawTurnEnded: false, endedStatus: nil, lastLineKind: "error")
        }

        // IMPORTANT: only the last complete JSON object counts.
        // Older `turn_ended` still sitting in the 8KB window must NOT win.
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        for line in lines.reversed() {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("{"), trimmed.hasSuffix("}") else { continue }

            if isTurnEnded(trimmed) {
                return TranscriptTailResult(
                    sawTurnEnded: true,
                    endedStatus: extractJSONStringValue(trimmed, key: "status"),
                    lastLineKind: "turn_ended"
                )
            }
            if trimmed.contains("\"role\":\"user\"") || trimmed.contains("\"role\": \"user\"")
                || trimmed.contains("user_query") {
                return TranscriptTailResult(sawTurnEnded: false, endedStatus: nil, lastLineKind: "user")
            }
            if trimmed.contains("\"role\":\"assistant\"") || trimmed.contains("\"role\": \"assistant\"") {
                return TranscriptTailResult(sawTurnEnded: false, endedStatus: nil, lastLineKind: "assistant")
            }
            return TranscriptTailResult(sawTurnEnded: false, endedStatus: nil, lastLineKind: "other")
        }

        return TranscriptTailResult(sawTurnEnded: false, endedStatus: nil, lastLineKind: "unknown")
    }

    private static func isTurnEnded(_ jsonLine: String) -> Bool {
        jsonLine.contains("\"type\":\"turn_ended\"")
            || jsonLine.contains("\"type\": \"turn_ended\"")
    }

    private static func extractJSONStringValue(_ jsonLine: String, key: String) -> String? {
        let patterns = [
            "\"\(key)\"\\s*:\\s*\"([^\"]+)\"",
            "\"\(key)\"\\s*:\\s*([A-Za-z0-9_\\-]+)",
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(jsonLine.startIndex..<jsonLine.endIndex, in: jsonLine)
            if let match = regex.firstMatch(in: jsonLine, range: range), match.numberOfRanges >= 2,
               let r = Range(match.range(at: 1), in: jsonLine) {
                return String(jsonLine[r])
            }
        }
        return nil
    }
}
