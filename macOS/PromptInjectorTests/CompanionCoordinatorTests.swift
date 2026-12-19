import XCTest
import Carbon
@testable import PromptInjector

private actor ScriptedChat: CompanionAPI {
    var calls = 0
    var summaries = 0
    var jobs: [Bool] = []
    var hold = true
    var sentLast = false

    func release() { hold = false }
    func chat(_ turn: CompanionTurn, context: CompanionContext,
              receive: @escaping @Sendable (String) async throws -> Void) async throws {
        calls += 1
        if turn.prompt.hasPrefix("burst:") {
            try await receive(String(turn.prompt.dropFirst(6)))
            return
        }
        if turn.prompt.hasPrefix("mixed:") {
            for part in ["中文拼音", " & Swift", " 编程", "示例一", "👩🏽‍💻保持", "英文与中文", "格式。", "Test finished."] {
                try await receive(part)
                try await Task.sleep(for: .milliseconds(28))
            }
            return
        }
        try await receive("前")
        try await receive("后")
        sentLast = true
        if turn.prompt == "A" {
            while hold { try await Task.sleep(for: .milliseconds(2)) }
        }
    }
    func summarize(_ job: CompanionCompaction) async throws -> String {
        summaries += 1
        return "概述"
    }
    func extract(_ batch: CompanionBatch) async throws -> [CompanionProposal] {
        jobs.append(batch.dream)
        return batch.dream ? [.init(text: "读论文时中英对照", sources: batch.turns.map(\.id), replaces: [], conflict: nil)] : []
    }
}

@MainActor final class CompanionCoordinatorTests: XCTestCase {
    private func setupRuntime(budget: Int = 128_000) async throws -> (CompanionCoordinator, ScriptedChat, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("chat.sqlite")
        let api = ScriptedChat()
        let runtime = CompanionCoordinator(store: try CompanionStore(url: url), api: api,
                                           budget: budget, autoSchedule: false)
        try await runtime.restore()
        return (runtime, api, url)
    }
    private func waitFor(_ predicate: () async -> Bool) async throws {
        let cutoff = ContinuousClock.now + .seconds(4)
        while !(await predicate()) {
            if ContinuousClock.now >= cutoff { throw URLError(.timedOut) }
            try await Task.sleep(for: .milliseconds(5))
        }
    }
    func testShortcutOwnership() async {
        XCTAssertEqual(CompanionShortcut.route(CompanionShortcut.chatID), .chat)
        for number: UInt32 in [1, 2] {
            XCTAssertEqual(CompanionShortcut.route(.init(signature: 0x50494E4A, id: number)), .launcher)
        }
        XCTAssertNil(CompanionShortcut.route(.init(signature: 123, id: 3)))
        XCTAssertNil(CompanionShortcut.route(.init(signature: 0x50494E4A, id: 99)))
    }
    func testSwitchWhileStreamingAndPreventDuplicateSend() async throws {
        let (runtime, api, url) = try await setupRuntime()
        let model = runtime.model
        let a = try XCTUnwrap(model.state.sessionID)
        model.perform(.send("A"))
        model.perform(.send("A"))
        try await waitFor { !model.state.busy && model.state.streaming }
        model.perform(.newSession)
        try await waitFor { !model.state.busy }
        let b = try XCTUnwrap(model.state.sessionID)
        XCTAssertNotEqual(a, b)
        model.perform(.send("B"))
        try await waitFor { !model.state.busy && model.state.turns.last?.status == .completed }
        model.perform(.draft("下一轮"))
        await api.release()
        try await waitFor {
            let count = await api.calls
            return count == 2
        }
        model.perform(.open(a))
        try await waitFor { !model.state.busy && model.state.turns.last?.status == .completed }
        XCTAssertEqual(model.state.turns.map(\.answer), ["前后"])
        model.perform(.open(b))
        try await waitFor { !model.state.busy }
        XCTAssertEqual(model.state.draft, "下一轮")
        let drained = await runtime.shutdown()
        XCTAssertTrue(drained)
        let reopened = try await CompanionStore(url: url).state(limit: 24)
        XCTAssertEqual(reopened.sessionID, b)
        XCTAssertEqual(reopened.turns.map(\.prompt), ["B"])
    }
    func testShutdownFlushesPendingTextAndDraft() async throws {
        let (runtime, api, url) = try await setupRuntime()
        runtime.model.perform(.send("A"))
        try await waitFor { await api.sentLast }
        runtime.model.perform(.draft("未发送"))
        let drained = await runtime.shutdown()
        XCTAssertTrue(drained)
        let reopened = try await CompanionStore(url: url).state(limit: 24)
        XCTAssertEqual(reopened.turns.first?.status, .interrupted)
        XCTAssertEqual(reopened.turns.first?.answer, "前后")
        XCTAssertEqual(reopened.draft, "未发送")
    }
    func testStopAndRetryKeepsNextDraft() async throws {
        let (runtime, api, _) = try await setupRuntime()
        let model = runtime.model
        model.perform(.send("A"))
        try await waitFor { await api.sentLast }
        let initial = try XCTUnwrap(model.state.turns.first)
        model.perform(.stop)
        try await waitFor { model.state.turns.first?.status == .cancelled }
        await api.release()
        model.perform(.draft("保留下一条"))
        model.perform(.retry)
        try await waitFor { model.state.turns.first?.status == .completed }
        XCTAssertEqual(model.state.turns.map(\.id), [initial.id])
        XCTAssertNotEqual(model.state.turns.first?.attemptID, initial.attemptID)
        XCTAssertEqual(model.state.draft, "保留下一条")
    }
    func testRepeatedCompactionAndNoDuplicateDream() async throws {
        let (runtime, api, _) = try await setupRuntime(budget: 90)
        let model = runtime.model
        for _ in 0..<2 {
            for _ in 0..<5 {
                model.perform(.send("请用中英对照读论文"))
                try await waitFor { !model.state.busy && model.state.turns.last?.status == .completed }
            }
            XCTAssertEqual(model.state.turns.count, 5)
            model.perform(.newSession)
            try await waitFor { !model.state.busy }
        }
        let count = await api.summaries
        XCTAssertGreaterThanOrEqual(count, 2)
        try await runtime.processMemories(dream: false)
        try await runtime.processMemories(dream: true)
        try await runtime.processMemories(dream: true)
        XCTAssertEqual(model.state.memories.map(\.text), ["读论文时中英对照"])
        let jobs = await api.jobs
        XCTAssertEqual(jobs, [false, true])
    }

    func testOversizedMessageDoesNotSendOrLoseDraft() async throws {
        let (runtime, api, _) = try await setupRuntime(budget: 2)
        runtime.model.perform(.send("备忘"))
        try await waitFor { !runtime.model.state.busy }
        XCTAssertNotNil(runtime.model.state.error)
        XCTAssertEqual(runtime.model.state.draft, "备忘")
        let count = await api.calls
        XCTAssertEqual(count, 0)
    }

    func testFailedCompletionCommitDoesNotStrandAStreamingTurn() async throws {
        let (runtime, _, url) = try await setupRuntime()
        let db = try CompanionSQLite(url: url, log: nil)
        try db.execute("CREATE TRIGGER fault BEFORE INSERT ON completed BEGIN SELECT RAISE(ABORT,'fixture'); END")
        let model = runtime.model
        model.perform(.send("B"))
        try await waitFor { model.state.error != nil || model.state.turns.last?.status == .failed }
        XCTAssertFalse(model.state.streaming)
        XCTAssertEqual(model.state.turns.last?.answer, "前后")
        XCTAssertEqual(model.state.turns.last?.status, .failed)
        try db.execute("DROP TRIGGER fault")
        guard !model.state.streaming else { return }
        model.perform(.retry)
        try await waitFor { model.state.turns.first?.status == .completed }
        XCTAssertEqual(model.state.turns.count, 1)
    }

    func testPersistentWriteFaultBlocksQuitUntilRecoveryWithoutResend() async throws {
        let (runtime, api, url) = try await setupRuntime()
        let db = try CompanionSQLite(url: url, log: nil)
        try db.execute("CREATE TRIGGER fault BEFORE UPDATE ON turns BEGIN SELECT RAISE(ABORT,'fixture'); END")
        runtime.model.perform(.send("B"))
        try await waitFor { runtime.model.state.turns.last?.status == .failed }
        let quit = await runtime.shutdown()
        XCTAssertFalse(quit)
        try db.execute("DROP TRIGGER fault")
        let recovered = await runtime.shutdown()
        XCTAssertTrue(recovered)
        let calls = await api.calls
        XCTAssertEqual(calls, 1)
        let reopened = try await CompanionStore(url: url).state(limit: 1)
        XCTAssertEqual(reopened.turns.last?.status, .failed)
        XCTAssertEqual(reopened.turns.last?.answer, "前")
    }

    func testShortBurstAndMixedStreamAreDisplayedProgressively() async throws {
        let payload = String(repeating: "翻译一段中英文混排。", count: 4)
        let mixed = "中文拼音 & Swift 编程示例一👩🏽‍💻保持英文与中文格式。Test finished."
        for (kind, expected) in [("burst",payload), ("mixed", mixed)] {
            let (runtime, _, url) = try await setupRuntime()
            let model = runtime.model
            var frames: [(Int,TimeInterval)] = []
            var seen = ""
            let start = ProcessInfo.processInfo.systemUptime
            model.changed = { [weak model] in
                guard let answer = model?.state.turns.last?.answer, answer != seen else { return }
                XCTAssertTrue(expected.hasPrefix(answer) && answer.hasPrefix(seen))
                frames.append((answer.count - seen.count, (ProcessInfo.processInfo.systemUptime - start) * 1000))
                seen = answer
            }
            model.perform(.send(kind + ":" + expected))
            try await waitFor { model.state.turns.last?.status == .completed }
            XCTAssertEqual(seen, expected)
            let gaps = zip(frames, frames.dropFirst()).map { $1.1 - $0.1 }.sorted()
            let p95 = gaps.isEmpty ? 0 : gaps[Int(Double(gaps.count - 1) * 0.95)]
            print("Companion \(kind) chars=\(expected.count) increments=\(frames.map { $0.0 }) firstMS=\(Int(frames.first?.1 ?? 0)) p95GapMS=\(Int(p95)) endMS=\(Int(frames.last?.1 ?? 0))")
            XCTAssertGreaterThanOrEqual(frames.count, 5)
            XCTAssertLessThanOrEqual(frames.map { $0.0 }.max() ?? 0, expected.count / 5)
            let reopened = try await CompanionStore(url: url).state(limit: 1)
            XCTAssertEqual(reopened.turns.first?.answer, expected)
        }
    }

    func testLastDeltaDoesNotWaitForAnotherNetworkPacket() async throws {
        let (runtime, api, _) = try await setupRuntime()
        runtime.model.perform(.send("A"))
        try await waitFor { await api.sentLast }
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(runtime.model.state.turns.last?.answer, "前后")
        XCTAssertTrue(runtime.model.state.streaming)
        await api.release()
        try await waitFor { runtime.model.state.turns.last?.status == .completed }
    }

    func testSwitchDiscardsQueuedFramesAndRestoresCompleteAnswer() async throws {
        let (runtime, _, _) = try await setupRuntime()
        let model = runtime.model
        let id = try XCTUnwrap(model.state.sessionID)
        let text = String(repeating: "中英混排 e\u{301}👩🏽‍💻", count: 28)
        model.perform(.send("burst:" + text))
        try await waitFor { model.state.turns.last?.answer.isEmpty == false }
        XCTAssertNotEqual(model.state.turns.last?.answer, text)
        model.perform(.newSession)
        try await waitFor { !model.state.busy && model.state.sessionID != id }
        model.perform(.draft("下一条草稿"))
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(model.state.turns.isEmpty)
        XCTAssertEqual(model.state.draft, "下一条草稿")
        model.perform(.open(id))
        try await waitFor { !model.state.busy }
        XCTAssertEqual(model.state.turns.last?.answer, text)
        XCTAssertEqual(model.state.turns.last?.status, .completed)
    }

    func testStopDuringBufferedDisplayLeavesNoLateFrames() async throws {
        let (runtime, _, _) = try await setupRuntime()
        let model = runtime.model
        let text = String(repeating: "完整接收，分段显示。", count: 8)
        model.perform(.send("burst:" + text))
        try await waitFor { model.state.turns.last?.answer.isEmpty == false }
        model.perform(.stop)
        try await waitFor { !model.state.streaming }
        let stopped = try XCTUnwrap(model.state.turns.last)
        XCTAssertEqual(stopped.answer, text)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(model.state.turns.last, stopped)
    }
}
