import AppKit

// Explicit opt-in only, never invoked by startup, CI, previews or the offline test suite.
// Synthetic material only. Fail closed when the signing identity cannot read the existing key.
enum CompanionLive {
    private actor Answer {
        var result = ""
        var first: Int?
        let start = ProcessInfo.processInfo.systemUptime
        func append(_ delta: String) {
            if first == nil { first = Int((ProcessInfo.processInfo.systemUptime - start) * 1000) }
            result += delta
        }
    }
    static func run(remainingOnly: Bool = false) async -> Never {
        var stage = "keychain"
        do {
            let key = try OpenAIKeychain.readWithoutInteraction()
            let api = CompanionOpenAI(key: { key }, reportUsage: { print("tokens=\($0)") })
            print("companion-live model=\(OpenAIExperienceClient.model)")
            if !remainingOnly {
                var turn = CompanionTurn(sessionID: "A", id: "1", attemptID: "a", prompt: "将 blue 翻译为中文，只给译文。")
                stage = "translation"
                let first = Answer()
                try await api.chat(turn, context: .init()) { await first.append($0) }
                turn.answer = await first.result
                guard turn.answer.contains("蓝") else { throw CompanionFailure.invalid }
                turn.status = .completed
                print("translation passed firstDeltaMS=\(await first.first ?? -1)")
                stage = "follow-up"
                let follow = CompanionTurn(sessionID: "A", id: "2", attemptID: "b", prompt: "刚才的英文单词是什么？只答该词。")
                let next = Answer()
                try await api.chat(follow, context: .init(history: [turn])) { await next.append($0) }
                guard await next.result.lowercased().contains("blue") else { throw CompanionFailure.invalid }
                print("follow-up passed")
                stage = "summary"
                let summary = try await api.summarize(.init(sessionID: "A", boundary: nil, previous: "", turns: [turn]))
                guard summary.contains("蓝") || summary.lowercased().contains("blue") else { throw CompanionFailure.invalid }
                print("summary passed")
                stage = "memory"
                let preference = CompanionTurn(sessionID: "A", id: "3", attemptID: "c", prompt: "以后我阅读论文时，请一直给我中英对照。")
                let proposals = try await api.extract(.init(dream: false, revision: 0, cursor: 0, through: 1, turns: [preference], memories: []))
                guard proposals.contains(where: { $0.sources == ["3"] && $0.text.contains("论文") }) else { throw CompanionFailure.invalid }
                print("extraction passed")
                stage = "dream"
                let second = CompanionTurn(sessionID: "B", id: "4", attemptID: "d", prompt: "读学术论文时我喜欢中文和英文并排。")
                let habits = try await api.extract(.init(dream: true, revision: 0, cursor: 0, through: 2, turns: [preference, second], memories: []))
                guard habits.contains(where: { Set($0.sources) == ["3","4"] }) else { throw CompanionFailure.invalid }
                print("dream passed")
            }
            stage = "negative"
            let temporary = CompanionTurn(sessionID: "B", id: "5", attemptID: "e", prompt: "请计算 17 加 5。")
            let none = try await api.extract(.init(dream: false, revision: 0, cursor: 0, through: 1, turns: [temporary], memories: []))
            guard none.isEmpty else { throw CompanionFailure.invalid }
            print("negative passed")
            stage = "stop"
            let cancel = CompanionTurn(sessionID: "C", id: "6", attemptID: "f", prompt: "从 1 写到 20，用空格分开。")
            let partial = Answer()
            do {
                try await api.chat(cancel, context: .init()) { text in
                    await partial.append(text)
                    throw CancellationError()
                }
                throw CompanionFailure.invalid
            } catch is CancellationError {
                guard await partial.first != nil else { throw CompanionFailure.invalid }
                print("stop passed after first delta")
            }
            exit(0)
        } catch {
            let result = (error as? GenerationFailure)?.errorDescription ?? (error as? CompanionFailure)?.errorDescription ?? "请求未通过"
            fputs("companion-live failed stage=\(stage) result=\(result)\n", stderr)
            exit(1)
        }
    }

    // One fixed query. Keep the window unordered and the store temporary. Measure
    // text layout updates, not display refresh or the speed of the network itself.
    @MainActor static func verifyLayout() async -> Never {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Companion-Layout-" + UUID().uuidString)
        let result: Int32
        do {
            _ = NSApplication.shared
            let key = try OpenAIKeychain.readWithoutInteraction()
            let api = CompanionOpenAI(key: { key }, reportUsage: { print("tokens=\($0)") })
            let store = try CompanionStore(url: root.appendingPathComponent("chat.sqlite3"))
            let runtime = CompanionCoordinator(store: store, api: api, autoSchedule: false)
            try await runtime.restore()
            let model = runtime.model
            let window = NSPanel(contentRect: .init(x: 0, y: 0, width: 360, height: 500),
                                 styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: .darkAqua)
            let surface = CompanionSurface(model: model)
            window.contentView = surface
            let refresh = model.changed
            var length = 0
            var frames = [(time: Double, delta: Int)]()
            let start = ProcessInfo.processInfo.systemUptime
            model.changed = { [weak model, weak surface] in
                refresh?()
                surface?.layoutSubtreeIfNeeded()
                guard let text = model?.state.turns.last?.answer, text.count > length else { return }
                frames.append(((ProcessInfo.processInfo.systemUptime - start) * 1000, text.count - length))
                length = text.count
            }
            model.perform(.send("probe 的中文"))
            while model.state.busy || model.state.streaming {
                try await Task.sleep(for: .milliseconds(20))
            }
            guard !window.isVisible, let last = model.state.turns.last, last.status == .completed,
                  last.answer.contains("探"), frames.count > 1, let first = frames.first else {
                throw CompanionFailure.invalid
            }
            let gaps = zip(frames, frames.dropFirst()).map { $1.time - $0.time }.sorted()
            let p95 = gaps[Int(Double(gaps.count - 1) * 0.95)]
            print("live chars=\(length) frames=\(frames.count) firstMS=\(Int(first.time)) p95GapMS=\(Int(p95)) maxChars=\(frames.map(\.delta).max() ?? 0)")
            let dir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("artifacts/tests/companion-live-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let scroll = surface.transcript.scroll
            scroll.contentView.scroll(to: .zero)
            scroll.reflectScrolledClipView(scroll.contentView)
            guard let bitmap = surface.bitmapImageRepForCachingDisplay(in: surface.bounds) else { throw CompanionFailure.invalid }
            surface.cacheDisplay(in: surface.bounds, to: bitmap)
            guard let data = bitmap.representation(using: .png, properties: [:]) else { throw CompanionFailure.invalid }
            try data.write(to: dir.appendingPathComponent("live.png"))
            print(dir.path)
            result = 0
        } catch {
            fputs("Live layout probe failed: \(CompanionCoordinator.message(for: error))\n", stderr)
            result = 1
        }
        try? FileManager.default.removeItem(at: root)
        exit(result)
    }
}
