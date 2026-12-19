import XCTest
@testable import PromptInjector

extension CompanionStoreTests {
    func testRepeatedCompactionMovesBoundaryOnceAndKeepsTranscript() async throws {
        let store = try CompanionStore(url: url)
        let session = try await newSession(store)
        var raw = [CompanionTurn]()
        for i in 1...4 { raw.append(try await completed(store, session, "\(i)", "abc")) }
        for i in 1...2 {
            var pending = try await store.start(sessionID: session, prompt: "X", retry: false)
            let before = try await store.context(for: pending, budget: 12)
            let job = try XCTUnwrap(before.job)
            XCTAssertEqual(job.previous, i == 1 ? "" : "1")
            XCTAssertEqual(job.turns, i == 1 ? Array(raw.prefix(3)) : Array(raw[3...4]))
            let committed = try await store.compact(job, summary: "\(i)")
            XCTAssertTrue(committed)
            let duplicate = try await store.compact(job, summary: "wrong")
            XCTAssertFalse(duplicate)
            let after = try await store.context(for: pending, budget: 12)
            XCTAssertEqual(after.summary, "\(i)")
            XCTAssertEqual(after.history, [raw.last!])
            pending.sequence = 1
            pending.answer = "abc"
            pending.status = .completed
            _ = try await store.update(pending)
            raw.append(pending)
            raw.append(try await completed(store, session, "Z", "abc"))
        }
        let history = try await CompanionStore(url: url).state(limit: 50)
        XCTAssertEqual(history.turns, raw)
    }

    func testOversizedInputEmptySummaryAndCancelledAttempt() async throws {
        let store = try CompanionStore(url: url)
        let session = try await newSession(store)
        try await completed(store, session, "ok", "abc")
        var turn = try await store.start(sessionID: session, prompt: "中文", retry: false)
        do {
            _ = try await store.context(for: turn, budget: 5)
            XCTFail("accepted a prompt exceeding the byte budget")
        } catch CompanionStoreError.tooLong { }
        let context = try await store.context(for: turn, budget: 8)
        let job = try XCTUnwrap(context.job)
        let blank = try await store.compact(job, summary: "  ")
        XCTAssertFalse(blank)
        turn.sequence = 1
        turn.status = .cancelled
        _ = try await store.update(turn)
        let stale = try await store.compact(job, summary: "wrong")
        XCTAssertFalse(stale)
    }
}
