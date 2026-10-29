import Foundation

struct TranscriptTailResult: Equatable {
    /// True only when the **last complete JSON line** has top-level `type == turn_ended`.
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
                return TranscriptTailResult(
                    sawTurnEnded: true,
                    endedStatus: status,
                    lastLineKind: "turn_ended"
                )
            }
            if let role = obj["role"] as? String {
                if role == "user" {
                    return TranscriptTailResult(sawTurnEnded: false, endedStatus: nil, lastLineKind: "user")
                }
                if role == "assistant" {
                    return TranscriptTailResult(sawTurnEnded: false, endedStatus: nil, lastLineKind: "assistant")
                }
            }
            if let type = obj["type"] as? String {
                return TranscriptTailResult(sawTurnEnded: false, endedStatus: nil, lastLineKind: type)
            }
            return TranscriptTailResult(sawTurnEnded: false, endedStatus: nil, lastLineKind: "other")
        }

        return TranscriptTailResult(sawTurnEnded: false, endedStatus: nil, lastLineKind: "unknown")
    }

    private static func parseObject(_ jsonLine: String) -> [String: Any]? {
        guard let data = jsonLine.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}
