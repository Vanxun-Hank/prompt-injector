import Foundation
import XCTest
@testable import PromptInjector

final class CompanionStoreTests: XCTestCase {
    private let dir = FileManager.default.temporaryDirectory.appendingPathComponent("CompanionStore-" + UUID().uuidString)
    var url: URL { dir.appendingPathComponent("companion.sqlite3") }
    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: dir.path) { try FileManager.default.removeItem(at: dir) }
    }

    func newSession(_ store: CompanionStore) async throws -> String {
        try await store.open(nil)
        let state = try await store.state(limit: 5)
        return try XCTUnwrap(state.sessionID)
    }

    @discardableResult
    func completed(_ store: CompanionStore, _ id: String, _ prompt: String, _ answer: String = "answer") async throws -> CompanionTurn {
        var turn = try await store.start(sessionID: id, prompt: prompt, retry: false)
        turn.sequence = 1
        turn.status = .completed
        turn.answer = answer
        let accepted = try await store.update(turn)
        XCTAssertTrue(accepted)
        return turn
    }

    func testBackgroundStreamDoesNotStealFocusOrOverwriteNewAttempt() async throws {
        let store = try CompanionStore(url: url)
        let a = try await newSession(store)
        var old = try await store.start(sessionID: a, prompt: "A", retry: false)
        old.sequence = 1
        old.answer = "A\u{0}👩"
        let first = try await store.update(old)
        let duplicate = try await store.update(old)
        XCTAssertTrue(first)
        XCTAssertFalse(duplicate)
        let b = try await newSession(store)
        let second = try await completed(store, b, "B")
        old.sequence = 2
        old.answer += "🏽"
        old.status = .cancelled
        let accepted = try await store.update(old)
        XCTAssertTrue(accepted)
        let state = try await store.state(limit: 1)
        XCTAssertEqual(state.turns, [second])
        XCTAssertEqual(state.history.map(\.id), [b, a])
        try await store.open(a)
        try await store.draft(sessionID: a, text: "next")
        let next = try await store.start(sessionID: a, prompt: "", retry: true)
        XCTAssertEqual(next.id, old.id)
        XCTAssertNotEqual(next.attemptID, old.attemptID)
        old.sequence = 1
        let stale = try await store.update(old)
        XCTAssertFalse(stale)
        let resumed = try await CompanionStore(url: url).state(limit: 1)
        XCTAssertEqual(resumed.sessionID, a)
        XCTAssertEqual(resumed.draft, "next")
        XCTAssertEqual(resumed.turns.first?.status, .interrupted)
    }

    func testExplicitInterruptionRetainsPartialAnswerAndRejectsLateCompletion() async throws {
        let store = try CompanionStore(url: url)
        let id = try await newSession(store)
        var turn = try await store.start(sessionID: id, prompt: "question", retry: false)
        turn.sequence = 1
        turn.answer = "partial"
        turn.status = .interrupted
        let accepted = try await store.update(turn)
        XCTAssertTrue(accepted)
        var late = turn
        late.sequence += 1
        late.status = .completed
        let result = try await store.update(late)
        XCTAssertFalse(result)
        let state = try await CompanionStore(url: url).state(limit: 2)
        XCTAssertEqual(state.turns, [turn])
    }

    func testInvalidUpdateAndStartLeavePreviousAttemptIntact() async throws {
        let store = try CompanionStore(url: url)
        let id = try await newSession(store)
        var first = try await store.start(sessionID: id, prompt: "first", retry: false)
        first.answer = "part"
        first.sequence = 1
        let accepted = try await store.update(first)
        XCTAssertTrue(accepted)
        do {
            _ = try await store.start(sessionID: id, prompt: "second", retry: false)
            XCTFail("Concurrent request accepted")
        } catch CompanionStoreError.busy { }
        var invalid = first
        invalid.sequence = 2
        invalid.answer = "unrelated"
        let replaced = try await store.update(invalid)
        XCTAssertFalse(replaced)
        let state = try await store.state(limit: 1)
        XCTAssertEqual(state.turns, [first])
    }

    func testEmptySessionDraftAndPagedHistorySurviveRestart() async throws {
        let store = try CompanionStore(url: url)
        let id = try await newSession(store)
        try await store.draft(sessionID: id, text: "draft")
        let next = try await newSession(store)
        let reopened = try CompanionStore(url: url)
        let empty = try await reopened.state(limit: 1)
        XCTAssertEqual(empty.sessionID, next)
        XCTAssertEqual(empty.history.map(\.id), [id])
        try await reopened.open(id)
        let current = try await reopened.state(limit: 2)
        XCTAssertEqual(current.draft, "draft")
        let first = try await completed(reopened, id, "1")
        let second = try await completed(reopened, id, "2")
        let tail = try await reopened.state(limit: 1)
        XCTAssertTrue(tail.hasEarlier)
        XCTAssertEqual(tail.turns, [second])
        XCTAssertEqual(tail.draft, "")
        let full = try await reopened.state(limit: 2)
        XCTAssertFalse(full.hasEarlier)
        XCTAssertEqual(full.turns, [first, second])
    }

    func testFailedStartRollsBackInsertedTurnAndLeavesDraft() async throws {
        let store = try CompanionStore(url: url)
        let id = try await newSession(store)
        try await store.draft(sessionID: id, text: "must survive")
        let db = try CompanionSQLite(url: url, log: nil)
        try db.execute("CREATE TRIGGER failDraft BEFORE UPDATE OF draft ON sessions BEGIN SELECT RAISE(ABORT,'injected'); END")
        do {
            _ = try await store.start(sessionID: id, prompt: "must survive", retry: false)
            XCTFail("Injected write failure was hidden")
        } catch is SQLiteFailure {}
        let after = try await CompanionStore(url: url).state(limit: 1)
        XCTAssertEqual(after.draft, "must survive")
        XCTAssertTrue(after.turns.isEmpty)
    }

    func testRefusesAnotherDatabase() throws {
        let db = try CompanionSQLite(url: url, log: nil)
        try db.execute("CREATE TABLE other(id INTEGER)")
        XCTAssertThrowsError(try CompanionStore(url: url))
        XCTAssertEqual(try db.scalar("SELECT count(*) FROM sqlite_master WHERE name='other'"), 1)
        XCTAssertEqual(try db.scalar("PRAGMA user_version"), 0)
    }
}
