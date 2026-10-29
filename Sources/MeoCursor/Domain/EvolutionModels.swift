import Foundation

enum EvolutionKind: String, CaseIterable, Equatable {
    case complete
    case verify
    case harden
    case related
    case explore

    var label: String {
        switch self {
        case .complete: return "完善"
        case .verify: return "收尾"
        case .harden: return "提高"
        case .related: return "新需求"
        case .explore: return "创意"
        }
    }
}

struct EvolutionSuggestion: Identifiable, Equatable {
    var id: String
    var kind: EvolutionKind
    var title: String
    var prompt: String
    var rationale: String
    var source: Source

    enum Source: String, Equatable {
        case fixed
        case parsed
        case skill
        case heuristic
        case demo
    }
}

struct EvolutionContext: Equatable {
    var projectID: String
    var lastPrompt: String
    var lastAnswer: String
    var turnStatus: TurnStatus
    var projectHints: String
    var sessionID: String?
}

enum EvolutionPanelStatus: Equatable {
    case needProject
    case needConversation
    case ready
    case metaFilled
    case waiting
    case parseFailed(String)
    case busy
}

/// In-flight watch for a Skill reply after an evolution meta-prompt was sent.
struct EvolutionWait: Equatable {
    var projectID: String
    var startedAt: Date
    var baselineSessionID: String?
    var baselineModifiedAt: Date?
    var baselineAnswerFingerprint: String
    var sawStreaming: Bool
}

struct EvolutionState: Equatable {
    var projectID: String?
    var status: EvolutionPanelStatus
    /// Always-on catalog: ask Cursor how to evolve the project.
    var fixedPrompts: [EvolutionSuggestion]
    /// Split from the latest Cursor answer after a fixed / skill ask.
    var parsedSuggestions: [EvolutionSuggestion]
    var statusDetail: String

    static let empty = EvolutionState(
        projectID: nil,
        status: .needProject,
        fixedPrompts: [],
        parsedSuggestions: [],
        statusDetail: "先在左侧点选一个项目"
    )
}
