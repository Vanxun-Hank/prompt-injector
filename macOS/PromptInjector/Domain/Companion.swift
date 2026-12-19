import Foundation

struct CompanionHistory: Equatable, Sendable {
    let id: String
    let title: String
}
struct CompanionMemory: Equatable, Sendable {
    let id: String
    let text: String
    var version: Int = 1
    var conflict: String? = nil
}
struct CompanionTurn: Equatable, Sendable {
    enum Status: String, Sendable { case streaming, completed, cancelled, failed, interrupted }
    let sessionID: String
    let id: String
    let attemptID: String
    let prompt: String
    var answer: String = ""
    var sequence: Int = 0
    var status: Status = .streaming
    var error: String? = nil
}
struct CompanionState: Equatable, Sendable {
    var sessionID: String? = nil
    var draft = ""
    var turns: [CompanionTurn] = [] // oldest first, bounded tail
    var hasEarlier = false
    var history: [CompanionHistory] = []
    var memories: [CompanionMemory] = []
    var error: String? = nil
    var busy = false // short-lived transition, not streaming
    var streaming: Bool { turns.last?.status == .streaming }
}
enum CompanionAction: Equatable, Sendable {
    case draft(String), send(String), stop, retry, newSession, open(String), earlier
    case importMemory(String), editMemory(CompanionMemory, String), deleteMemory(CompanionMemory)
    case resolve(CompanionMemory, accept: Bool)
    case dismissError
}
@MainActor final class CompanionModel {
    var state = CompanionState() {
        didSet {
            changed?()
            // Streaming glyphs never invalidate the management list or its editor.
            if state.busy != oldValue.busy || state.error != oldValue.error ||
                state.sessionID != oldValue.sessionID || state.history != oldValue.history || state.memories != oldValue.memories {
                libraryChanged?(state)
            }
        }
    }
    var libraryChanged: ((CompanionState) -> Void)?
    var changed: (() -> Void)?
    var perform: (CompanionAction) -> Void = { _ in }
}

struct CompanionContext: Sendable {
    var summary = ""
    var history: [CompanionTurn] = [] // earlier complete turns, oldest first, excludes current
    var memories: [CompanionMemory] = []
    var job: CompanionCompaction? = nil
}
struct CompanionCompaction: Sendable {
    let sessionID: String
    let boundary: String?  // previous last summarized turn ID
    let previous: String
    let turns: [CompanionTurn] // complete turns to fold into summary
    var attemptID: String = ""
}
struct CompanionBatch: Sendable {
    let dream: Bool
    let revision: Int
    let cursor: Int
    let through: Int
    let turns: [CompanionTurn]
    let memories: [CompanionMemory]
}
struct CompanionProposal: Codable, Sendable {
    let text: String
    let sources: [String]  // turn IDs
    let replaces: [String] // IDs of strictly synonymous memories
    let conflict: String?  // existing ID; never overwrite
}
