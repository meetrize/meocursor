import Foundation

enum BridgeMessageType {
    static let auth = "auth"
    static let authOk = "auth.ok"
    static let snapshotFull = "snapshot.full"
    static let snapshotDiff = "snapshot.diff"
    static let commandPromptSend = "command.prompt.send"
    static let commandProjectOpen = "command.project.open"
    static let commandFsList = "command.fs.list"
    static let commandFsRead = "command.fs.read"
    static let commandGitStatus = "command.git.status"
    static let commandGitDiff = "command.git.diff"
    static let commandGitCommit = "command.git.commit"
    static let commandResult = "command.result"
    static let commandProgress = "command.progress"
    static let ping = "ping"
    static let pong = "pong"
    static let error = "error"
    static let deviceJoined = "device.joined"
    static let agentPresence = "agent.presence"
}

struct BridgeEnvelope: Codable {
    var v: Int
    var id: String?
    var type: String
    var ts: Int
    var payload: [String: AnyCodable]?

    init(type: String, payload: [String: Any] = [:], id: String? = nil) {
        self.v = 1
        self.id = id
        self.type = type
        self.ts = Int(Date().timeIntervalSince1970)
        self.payload = payload.mapValues { AnyCodable($0) }
    }

    func jsonData() throws -> Data {
        try JSONEncoder().encode(self)
    }

    static func decode(_ data: Data) throws -> BridgeEnvelope {
        try JSONDecoder().decode(BridgeEnvelope.self, from: data)
    }
}

/// Minimal type-erased Codable for mixed JSON payloads.
struct AnyCodable: Codable {
    let value: Any

    init(_ value: Any) {
        self.value = value
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { value = NSNull(); return }
        if let v = try? c.decode(Bool.self) { value = v; return }
        if let v = try? c.decode(Int.self) { value = v; return }
        if let v = try? c.decode(Double.self) { value = v; return }
        if let v = try? c.decode(String.self) { value = v; return }
        if let v = try? c.decode([String: AnyCodable].self) {
            value = v.mapValues { $0.value }
            return
        }
        if let v = try? c.decode([AnyCodable].self) {
            value = v.map { $0.value }
            return
        }
        throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unsupported")
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch value {
        case is NSNull:
            try c.encodeNil()
        case let v as Bool:
            try c.encode(v)
        case let v as Int:
            try c.encode(v)
        case let v as Double:
            try c.encode(v)
        case let v as String:
            try c.encode(v)
        case let v as [String: Any]:
            try c.encode(v.mapValues { AnyCodable($0) })
        case let v as [Any]:
            try c.encode(v.map { AnyCodable($0) })
        default:
            try c.encode(String(describing: value))
        }
    }
}

extension BridgeEnvelope {
    func payloadString(_ key: String) -> String? {
        payload?[key]?.value as? String
    }

    func payloadDict() -> [String: Any] {
        var out: [String: Any] = [:]
        payload?.forEach { out[$0.key] = $0.value.value }
        return out
    }
}
