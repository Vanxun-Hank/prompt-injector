import Foundation
import XCTest
@testable import PromptInjector

/// Faults occur between asynchronous work and commit, using only synthetic conversations.
final class CompanionAcceptanceTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var url: URL { directory.appendingPathComponent("qa.sqlite3") }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    private func newSession(_ store: CompanionStore) async throws -> String {
        try await store.open(nil)
        let snapshot = try await store.state(limit: 1)
        return try XCTUnwrap(snapshot.sessionID)
    }

    @discardableResult
    private func reply(_ store: CompanionStore, _ sessionID: String, _ text: String) async throws -> CompanionTurn {
        var turn = try await store.start(sessionID: sessionID, prompt: text, retry: false)
        turn.answer = "已完成：" + text
        turn.sequence = 1
        turn.status = .completed
        let accepted = try await store.update(turn)
        XCTAssertTrue(accepted)
        return turn
    }

    // V07. First stream finishes last and needs a replay after a skipped sequence.
    func testMissingChunkRecoversWithoutSelectingBackgroundConversation() async throws {
        let store = try CompanionStore(url: url)
        let a = try await newSession(store)
        var turn = try await store.start(sessionID: a, prompt: "对话 A", retry: false)
        turn.sequence = 1
        turn.answer = "翻"
        let started = try await store.update(turn)
        XCTAssertTrue(started)
        let b = try await newSession(store)
        let other = try await reply(store, b, "对话 B")
        try await store.draft(sessionID: b, text: "继续追问")
        var final = turn
        final.sequence = 3
        final.answer = "翻译🪟"
        final.status = .completed
        let acceptedGap = try await store.update(final)
        XCTAssertFalse(acceptedGap)
        turn.sequence = 2
        turn.answer = "翻译"
        let replay = try await store.update(turn)
        let complete = try await store.update(final)
        let late = try await store.update(turn)
        XCTAssertTrue(replay && complete)
        XCTAssertFalse(late)

        let reopened = try CompanionStore(url: url)
        let latest = try await reopened.state(limit: 10)
        XCTAssertEqual(latest.sessionID, b)
        XCTAssertEqual(latest.draft, "继续追问")
        XCTAssertEqual(latest.turns, [other])
        try await reopened.open(a)
        let restored = try await reopened.state(limit: 10)
        XCTAssertEqual(restored.turns, [final])
    }
    // V12. A retry can ask for the exact same range as the cancelled request.
    func testCancelledSummaryDoesNotCommitAgainstNewAttemptAtSameBoundary() async throws {
        let store = try CompanionStore(url: url)
        let session = try await newSession(store)
        for i in 1...3 {
            try await reply(store, session, "Question number \(i)")
        }
        var turn = try await store.start(sessionID: session, prompt: "more", retry: false)
        let old = try await store.context(for: turn, budget: 64)
        let oldJob = try XCTUnwrap(old.job)
        turn.sequence = 1
        turn.status = .cancelled
        let stopped = try await store.update(turn)
        XCTAssertTrue(stopped)
        let new = try await store.start(sessionID: session, prompt: "", retry: true)
        let retry = try await store.context(for: new, budget: 64)
        let newJob = try XCTUnwrap(retry.job)
        XCTAssertEqual(newJob.turns, oldJob.turns)
        let stale = try await store.compact(oldJob, summary: "stale")
        let valid = try await store.compact(newJob, summary: "current")
        XCTAssertFalse(stale)
        XCTAssertTrue(valid)
    }

    func testSecondSummaryWriteFailurePreservesBoundaryDraftAndAllRawTurnsOnReopen() async throws {
        let store = try CompanionStore(url: url)
        let session = try await newSession(store)
        var originals = [CompanionTurn]()
        for i in 1...3 {
            originals.append(try await reply(store, session, "Question number \(i)"))
        }
        let request = try await store.start(sessionID: session, prompt: "more", retry: false)
        try await store.draft(sessionID: session, text: "next prompt")
        let first = try await store.context(for: request, budget: 64)
        let committed = try await store.compact(XCTUnwrap(first.job), summary: "first")
        XCTAssertTrue(committed)

        let second = try await store.context(for: request, budget: 64)
        let failed = try XCTUnwrap(second.job)
        XCTAssertEqual(failed.previous, "first")
        XCTAssertEqual(failed.boundary, originals[0].id)
        let fault = try CompanionSQLite(url: url, log: nil)
        try fault.execute("CREATE TRIGGER failSummary AFTER UPDATE OF summary ON sessions BEGIN SELECT RAISE(ABORT,'injected'); END")
        do {
            _ = try await store.compact(failed, summary: "should not persist")
            XCTFail("Expected the summary write to fail")
        } catch is SQLiteFailure {}
        let restarted = try CompanionStore(url: url)
        let snapshot = try await restarted.state(limit: 10)
        XCTAssertEqual(Array(snapshot.turns.dropLast()), originals)
        XCTAssertEqual(snapshot.turns.last?.status, .interrupted)
        XCTAssertEqual(snapshot.draft, "next prompt")
        let retry = try await restarted.start(sessionID: session, prompt: "", retry: true)
        let resumed = try await restarted.context(for: retry, budget: 64)
        XCTAssertEqual(resumed.job?.previous, "first")
        XCTAssertEqual(resumed.job?.boundary, failed.boundary)
        XCTAssertEqual(resumed.job?.turns, failed.turns)
    }

    // V16. A shared verb must not make a paper-only preference apply to ordinary translations.
    func testPaperTranslationPreferenceDoesNotLeakIntoMenuTranslation() async throws {
        let store = try CompanionStore(url: url)
        let preference = "翻译论文时提供中英对照"
        try await store.memory(.importMemory(preference))
        let paper = try await newSession(store)
        let first = try await store.start(sessionID: paper, prompt: "请翻译这篇论文", retry: false)
        let paperContext = try await store.context(for: first, budget: 512)
        XCTAssertEqual(paperContext.memories.map(\.text), [preference])
        let menu = try await newSession(store)
        let second = try await store.start(sessionID: menu, prompt: "翻译这个菜单", retry: false)
        let menuContext = try await store.context(for: second, budget: 512)
        XCTAssertTrue(menuContext.memories.isEmpty)
    }

    private func prepareDream(_ store: CompanionStore) async throws -> (CompanionBatch, CompanionProposal) {
        let a = try await newSession(store)
        let first = try await reply(store, a, "读论文时优先中英对照")
        let b = try await newSession(store)
        let second = try await reply(store, b, "读论文时希望中英文并排")
        let raw = try await store.batch(dream: false)
        let extraction = try XCTUnwrap(raw)
        let accepted = try await store.commit(extraction, proposals: [first, second].map {
            .init(text: $0.prompt, sources: [$0.id], replaces: [], conflict: nil)
        })
        XCTAssertTrue(accepted)
        let pending = try await store.batch(dream: true)
        let batch = try XCTUnwrap(pending)
        XCTAssertEqual(batch.memories.count, 2)
        XCTAssertEqual(batch.turns.map(\.id), [first.id, second.id])
        XCTAssertTrue(batch.turns.allSatisfy { $0.answer.isEmpty })
        let merge = CompanionProposal(text: "阅读论文时采用中英对照", sources: [first.id, second.id],
                                      replaces: batch.memories.map(\.id), conflict: nil)
        return (batch, merge)
    }

    // V15. A request sent before a deletion can return after it or be replayed after restart.
    func testDreamCannotRestoreDeletedOrOverwriteEditedMemory() async throws {
        let store = try CompanionStore(url: url)
        let (pending, merge) = try await prepareDream(store)
        let removed = try XCTUnwrap(pending.memories.first)
        let edited = try XCTUnwrap(pending.memories.last)
        try await store.memory(.deleteMemory(removed))
        try await store.memory(.editMemory(edited, "读论文时仅显示摘要"))
        let late = try await store.commit(pending, proposals: [merge])
        XCTAssertFalse(late)
        let reopened = try CompanionStore(url: url)
        let replay = try await reopened.commit(pending, proposals: [merge])
        XCTAssertFalse(replay)
        for turn in pending.turns { try await reopened.open(turn.sessionID) }
        let stale = try await reopened.batch(dream: true)
        XCTAssertNil(stale)
        let id = try await newSession(reopened)
        let question = try await reopened.start(sessionID: id, prompt: "帮我阅读论文", retry: false)
        let context = try await reopened.context(for: question, budget: 512)
        XCTAssertEqual(context.memories.map(\.id), [edited.id])
        XCTAssertEqual(context.memories.map(\.text), ["读论文时仅显示摘要"])
        XCTAssertTrue(context.history.isEmpty)
    }

    // V16. Fail after the SQL changes but before the cursor transaction can commit.
    func testFailedDreamRollsBackMergeAndCursorThenRetriesOnce() async throws {
        let store = try CompanionStore(url: url)
        let (pending, merge) = try await prepareDream(store)
        let fault = try CompanionSQLite(url: url, log: nil)
        try fault.execute("CREATE TRIGGER failDream AFTER UPDATE OF dream ON progress BEGIN SELECT RAISE(ABORT,'injected'); END")
        do {
            _ = try await store.commit(pending, proposals: [merge])
            XCTFail("Expected the transaction to abort")
        } catch is SQLiteFailure {}
        try fault.execute("DROP TRIGGER failDream")
        let reopened = try CompanionStore(url: url)
        let next = try await reopened.batch(dream: true)
        let retry = try XCTUnwrap(next)
        XCTAssertEqual(retry.cursor, pending.cursor)
        XCTAssertEqual(retry.turns, pending.turns)
        XCTAssertEqual(retry.memories, pending.memories)
        let accepted = try await reopened.commit(retry, proposals: [merge])
        let duplicate = try await reopened.commit(pending, proposals: [merge])
        XCTAssertTrue(accepted)
        XCTAssertFalse(duplicate)
        let finished = try await reopened.batch(dream: true)
        let saved = try await reopened.memories()
        XCTAssertNil(finished)
        XCTAssertEqual(saved.map(\.text), [merge.text])
    }
}
