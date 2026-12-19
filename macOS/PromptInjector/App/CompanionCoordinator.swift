import Foundation

/// The active screen is a projection. Each in-flight answer belongs to its original
/// session even while the user types in a different window or reads an older chat.
@MainActor final class CompanionCoordinator {
    let model = CompanionModel()
    private let store: CompanionStore
    private let api: CompanionAPI
    private let log: DiagnosticLog?
    private let budget: Int
    private var transition: Task<Void, Never>?
    private var draftSave: Task<Void, Never>?
    private var draftDirty = false
    private var pageSize = 24
    private var streams: [String: Task<Void, Never>] = [:]
    // A disk error must not orphan the turn in "streaming". Keep the exact
    // failed snapshot until it can be committed, without resending to OpenAI.
    private var unsaved: [String: CompanionTurn] = [:]
    private var projectionRevision = 0
    private var revealTask: Task<Void, Never>?
    private var latest: CompanionTurn?
    private var remaining: Substring = ""
    private var step = 1
    private var stopping = false
    private var maintenance: Task<Void, Never>?
    private var pendingCount = 0
    private var needsMaintenance = false
    private let autoSchedule: Bool

    init(store: CompanionStore, api: CompanionAPI, log: DiagnosticLog? = nil,
         budget: Int = 128_000, autoSchedule: Bool = true) {
        self.store = store
        self.api = api
        self.log = log
        self.budget = budget // conservative UTF-8 input budget, excluding fixed instructions and memory
        self.autoSchedule = autoSchedule
        model.perform = { [weak self] action in self?.handle(action) }
    }

    func restore() async throws {
        if try await store.state(limit: 1).sessionID == nil { try await store.open(nil) }
        try await reload()
        scheduleMaintenance()
    }

    private func reload() async throws {
        // If a chunk landed during a read, take a new snapshot. No gap between
        // the final check and observer notification on the main actor.
        while true {
            let revision = projectionRevision
            var snapshot = try await store.state(limit: pageSize)
            if let last = snapshot.turns.last, let buffered = unsaved[last.attemptID] {
                snapshot.turns[snapshot.turns.count - 1] = buffered
            }
            if projectionRevision == revision {
                // Opening a different conversation invalidates the old rendering queue.
                if let latest, snapshot.turns.last?.attemptID == latest.attemptID,
                   let visible = model.state.turns.last, visible.attemptID == latest.attemptID,
                   snapshot.turns.last?.sequence == latest.sequence {
                    snapshot.turns[snapshot.turns.count - 1] = visible
                } else {
                    clearReveal()
                }
                model.state = snapshot
                return
            }
        }
    }

    private func handle(_ action: CompanionAction) {
        guard !stopping else { return }
        switch action {
        case .stop:
            finishReveal()
            if let id = model.state.sessionID { streams[id]?.cancel() }
            return
        case .dismissError: model.state.error = nil; return
        default: break
        }
        guard !model.state.busy else { return }
        switch action {
        case .draft(let text):
            model.state.draft = text
            draftDirty = true
            draftSave?.cancel()
            draftSave = Task { [weak self] in
                do {
                    try await Task.sleep(for: .milliseconds(200))
                    try await self?.saveDraft()
                } catch is CancellationError {
                    return
                } catch { self?.display(error, stage: "draft") }
            }
            if needsMaintenance { scheduleMaintenance() }
        default:
            if case .send(let text) = action {
                guard !model.state.streaming, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                model.state.draft = text
                draftDirty = true
            }
            model.state.busy = true
            draftSave?.cancel()
            transition = Task {
                do {
                    try await self.saveDraft()
                    try await self.apply(action)
                } catch {
                    self.display(error, stage: "transition")
                }
            }
        }
    }

    private func saveDraft() async throws {
        guard draftDirty else { return }
        let value = model.state.draft, id = model.state.sessionID
        try await store.draft(sessionID: id, text: value)
        if !Task.isCancelled, model.state.draft == value, model.state.sessionID == id { draftDirty = false }
    }

    private func apply(_ action: CompanionAction) async throws {
        switch action {
        case .newSession, .open:
            let id: String?
            if case .open(let requested) = action { id = requested } else { id = nil }
            try await store.open(id)
            pageSize = 24
        case .send, .retry:
            guard let id = model.state.sessionID, streams[id] == nil else { throw CompanionStoreError.busy }
            if let attempt = model.state.turns.last?.attemptID { try await flushAnswer(attempt) }
            let prompt: String
            if case .send(let text) = action { prompt = text } else { prompt = model.state.turns.last?.prompt ?? "" }
            guard prompt.utf8.count <= budget else { throw CompanionFailure.context }
            let turn = try await store.start(sessionID: id, prompt: prompt, retry: action == .retry)
            pageSize = 24
            streams[id] = Task { await self.generate(turn) }
        case .earlier: pageSize += 24
        case .importMemory, .editMemory, .deleteMemory, .resolve:
            try await store.memory(action)
        default: break
        }
        try await reload()
    }

    private func display(_ error: Error, stage: String) {
        log?.write(.companionFailed, level: .error, fields: .init(stage: stage))
        var snapshot = model.state
        snapshot.error = Self.message(for: error)
        snapshot.busy = false
        model.state = snapshot
    }

    static func message(for error: Error) -> String {
        if let urlError = error as? URLError {
            return urlError.code == .timedOut ? "请求超时，请重试。" : "网络连接中断，请检查网络后重试。"
        }
        if let known = error as? LocalizedError, let message = known.errorDescription { return message }
        return "本次请求失败，请重试。"
    }

    private func prepare(_ turn: CompanionTurn) async throws -> CompanionContext {
        var context = try await store.context(for: turn, budget: budget)
        while let job = context.job {
            try Task.checkCancellation()
            log?.write(.companionStage, fields: .init(stage: "compaction"))
            let summary = try await api.summarize(job)
            try Task.checkCancellation()
            guard try await store.compact(job, summary: summary) else { throw CompanionStoreError.changed }
            context = try await store.context(for: turn, budget: budget)
        }
        return context
    }

    // Durability is independent of display cadence. A cancelled attempt always
    // flushes its final text before another attempt may replace it.
    private func generate(_ turn: CompanionTurn) async {
        let operation = UUID()
        let writer = CompanionWriter(turn: turn, store: store) { [weak self] in self?.publish($0) }
        log?.write(.generationStarted, operationID: operation, fields: .init(stage: "chat"))
        var status = CompanionTurn.Status.completed
        var failure: String?
        do {
            let context = try await prepare(turn)
            try Task.checkCancellation()
            try await api.chat(turn, context: context) { text in try await writer.append(text) }
            try Task.checkCancellation()
        } catch {
            if Task.isCancelled || error is CancellationError {
                status = stopping ? .interrupted : .cancelled
            } else {
                status = .failed
                failure = Self.message(for: error)
            }
        }
        do {
            try await writer.finish(status: status, error: failure)
        } catch {
            status = .failed
            log?.write(.companionFailed, level: .error, operationID: operation, fields: .init(stage: "save-answer"))
            let receipt = writer.failedSnapshot(Self.message(for: error))
            unsaved[turn.attemptID] = receipt
            publish(receipt)
            do { try await flushAnswer(turn.attemptID) }
            catch {
                log?.write(.companionFailed, level: .error, operationID: operation, fields: .init(stage: "pending-answer"))
            }
        }
        streams.removeValue(forKey: turn.sessionID)
        let event: DiagnosticEvent = status == .completed ? .generationFinished :
            (status == .failed ? .generationFailed : .generationCancelled)
        log?.write(event, operationID: operation, fields: .init(stage: "chat"))
        if status == .completed {
            pendingCount += 1
            scheduleMaintenance(soon: pendingCount >= 5 || ["记住", "以后", "今后", "remember", "always"]
                .contains { turn.prompt.localizedCaseInsensitiveContains($0) })
        } else if needsMaintenance { scheduleMaintenance() }
    }

    private func flushAnswer(_ attempt: String) async throws {
        guard let turn = unsaved[attempt] else { return }
        let accepted = try await store.update(turn)
        guard accepted || unsaved[attempt] == nil else { throw CompanionStoreError.changed }
        unsaved.removeValue(forKey: attempt)
    }

    private func publish(_ turn: CompanionTurn) {
        projectionRevision += 1
        guard model.state.sessionID == turn.sessionID, let current = model.state.turns.last,
              current.attemptID == turn.attemptID, current.sequence < turn.sequence else { return }
        guard !stopping, turn.status == .streaming || turn.status == .completed else {
            clearReveal()
            model.state.turns[model.state.turns.count - 1] = turn
            return
        }

        // Received answers are cumulative. Slice only the undisplayed UTF-8 suffix,
        // then advance by whole Characters (including emoji and combined marks).
        let suffix = turn.answer.utf8.dropFirst(current.answer.utf8.count)
        remaining = String(decoding: suffix, as: UTF8.self)[...]
        latest = turn
        // Drain a typical completion in at most ~20 frames. Long bursts catch up
        // at a higher rate without a long artificial typewriter delay.
        step = max(1, (remaining.count + 19) / 20)
        if remaining.isEmpty { finishReveal(); return }
        guard revealTask == nil else { return }
        revealNext()
        guard latest != nil else { return }
        revealTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(17)) } catch { return }
                guard let self, self.latest != nil else { return }
                self.revealNext()
            }
        }
    }

    private func revealNext() {
        guard let latest, var visible = model.state.turns.last,
              visible.attemptID == latest.attemptID else { clearReveal(); return }
        let slice = remaining.prefix(step)
        if slice.endIndex == remaining.endIndex { finishReveal(); return }
        visible.answer.append(contentsOf: slice)
        remaining = remaining[slice.endIndex...]
        model.state.turns[model.state.turns.count - 1] = visible
    }

    private func finishReveal() {
        let target = latest
        clearReveal()
        if let target, model.state.turns.last?.attemptID == target.attemptID {
            model.state.turns[model.state.turns.count - 1] = target
        }
    }

    private func clearReveal() {
        revealTask?.cancel()
        revealTask = nil
        latest = nil
        remaining = ""
    }

    private func scheduleMaintenance(soon: Bool = false) {
        guard !stopping, autoSchedule else { return }
        needsMaintenance = true
        maintenance?.cancel()
        let previous = maintenance
        maintenance = Task { [weak self] in
            await previous?.value
            do {
                try await Task.sleep(for: .seconds(soon ? 2 : 120))
                guard let self, self.streams.isEmpty, !self.stopping else { return }
                self.needsMaintenance = false
                self.pendingCount = 0
                try await self.processMemories(dream: false)
                if soon {
                    self.scheduleMaintenance()
                } else if self.streams.isEmpty {
                    try await self.processMemories(dream: true)
                }
            } catch {
                guard !Task.isCancelled else { return }
                self?.log?.write(.companionFailed, level: .warning, fields: .init(stage: "memory"))
            }
        }
    }

    func processMemories(dream: Bool, now: Date = Date()) async throws {
        try Task.checkCancellation()
        if dream, let previous = try await store.lastDreamAttempt(), now.timeIntervalSince(previous) < 86400 { return }
        guard let batch = try await store.batch(dream: dream) else { return }
        if dream { try await store.markDreamAttempt(now) }
        let op = UUID()
        let stage = dream ? "dream" : "extract"
        log?.write(.companionStage, operationID: op, fields: .init(stage: stage, rowCount: batch.turns.count))
        let proposals = batch.turns.isEmpty ? [] : try await api.extract(batch)
        try Task.checkCancellation()
        let committed = try await store.commit(batch, proposals: proposals)
        log?.write(.companionStage, operationID: op, fields: .init(stage: stage, result: committed ? "saved" : "stale"))
        guard committed else { return }
        let memories = try await store.memories()
        projectionRevision += 1
        model.state.memories = memories
    }

    func shutdown() async -> Bool {
        stopping = true
        finishReveal()
        maintenance?.cancel()
        draftSave?.cancel()
        await transition?.value
        await draftSave?.value
        do { try await saveDraft() }
        catch {
            stopping = false
            display(error, stage: "drain-draft")
            return false
        }
        let requests = Array(streams.values)
        requests.forEach { $0.cancel() }
        for request in requests { await request.value }
        await maintenance?.value
        do {
            for attempt in Array(unsaved.keys) { try await flushAnswer(attempt) }
        } catch {
            stopping = false
            display(error, stage: "drain-answer")
            return false
        }
        return true
    }
}

@MainActor private final class CompanionWriter {
    private let store: CompanionStore
    private let publish: (CompanionTurn) -> Void
    private var turn: CompanionTurn
    private var pending: Task<Void, Never>?
    private var deferredError: Error?
    init(turn: CompanionTurn, store: CompanionStore, publish: @escaping (CompanionTurn) -> Void) {
        self.turn = turn
        self.store = store
        self.publish = publish
    }

    func append(_ text: String) async throws {
        try Task.checkCancellation()
        if let deferredError { throw deferredError }
        guard !text.isEmpty else { return }
        turn.answer += text
        if turn.sequence == 0 { try await persist(); return }
        // Flush the tail even if the network falls silent after this delta.
        guard pending == nil else { return }
        pending = Task {
            defer { pending = nil }
            repeat {
                do { try await Task.sleep(for: .milliseconds(40)) } catch { return }
                let length = turn.answer.utf8.count
                do { try await persist() } catch { deferredError = error; return }
                if length == turn.answer.utf8.count { return }
            } while !Task.isCancelled
        }
    }

    func finish(status: CompanionTurn.Status, error: String?) async throws {
        pending?.cancel()
        await pending?.value
        turn.status = status
        turn.error = error
        try await persist()
    }

    func failedSnapshot(_ message: String) -> CompanionTurn {
        var snapshot = turn
        snapshot.sequence += 1
        snapshot.status = .failed
        snapshot.error = message
        return snapshot
    }

    private func persist() async throws {
        var next = turn
        next.sequence += 1
        guard try await store.update(next) else { throw CompanionStoreError.changed }
        // More text can arrive while the actor commits this snapshot.
        turn.sequence = next.sequence
        publish(next)
    }
}
