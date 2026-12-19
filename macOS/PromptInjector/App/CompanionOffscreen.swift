import AppKit

/// Non-activating layout probe. Does not run the application delegate, register
/// shortcuts, open a store, place a window onscreen or capture the desktop.
@MainActor enum CompanionOffscreen {
    static func run() throws {
        guard ReviewSession.isolated else { throw CocoaError(.featureUnsupported) }
        let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("artifacts/tests/companion-layout-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        _ = NSApplication.shared
        let model = CompanionModel()
        let voice = CompanionVoice(start: { FixtureClip() }, recognize: { _ in
            try await Task.sleep(for: .seconds(30))
            return "示例"
        })
        let panel = CompanionWindowController(model: model, voice: voice)
        func listen() throws {
            voice.begin()
            let deadline = Date(timeIntervalSinceNow: 1)
            while voice.phase == .requesting && Date() < deadline {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
            }
            guard voice.phase == .listening else { throw CocoaError(.featureUnsupported) }
            for level: Float in [0.4, 0.8, 0.5, 0.3, 0.6, 0.5, 0.2, 0.4, 0.25] {
                voice.onLevel?(level)
            }
        }
        let surface = panel.surface
        guard let window = panel.window else { throw CocoaError(.featureUnsupported) }
        func shot(_ name: String, source: NSView? = nil) throws {
            let target = source ?? surface
            target.layoutSubtreeIfNeeded()
            guard !window.isVisible, !window.isKeyWindow, !panel.isPresented,
                  target.window?.isVisible != true,
                  let bitmap = target.bitmapImageRepForCachingDisplay(in: target.bounds)
            else { throw CocoaError(.featureUnsupported) }
            target.cacheDisplay(in: target.bounds, to: bitmap)
            guard let data = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to: directory.appendingPathComponent(name + ".png"))
            print(name, NSStringFromSize(target.frame.size))
        }
        let history = [CompanionHistory(id: "one", title: "翻译这句话"),
                       CompanionHistory(id: "two", title: "本地会话的生命周期")]
        let memories = [CompanionMemory(id: "m", text: "阅读论文时优先中英对照。")]
        model.state = CompanionState(sessionID: "one", history: history, memories: memories)
        try shot("bar")
        try listen()
        try shot("bar-listening")
        voice.cancel()
        guard window.frame.height == 96 else { throw CocoaError(.featureUnsupported) }
        model.state.draft = "probe 的中文"
        try shot("bar-ready")
        surface.setPointerInside(true, animated: false)
        try shot("bar-hover")
        surface.setPointerInside(false, animated: false)
        model.state.draft = ""
        var turn = CompanionTurn(sessionID: "one", id: "1", attemptID: "1", prompt: "翻译这句话\nKeep the window open.")
        turn.answer = "请保持窗口打开。\n\n**词语用法**\n\n- window 指应用窗口，也可以指窗户。\n- keep … open 表示保持打开状态。"
        turn.status = .completed
        model.state.turns = [turn]
        try shot("chat")
        let selection = NSRange(location: NSNotFound, length: 0)
        surface.input.setMarkedText("n", selectedRange: .init(location: 1, length: 0), replacementRange: selection)
        try shot("composing")
        surface.input.setMarkedText("", selectedRange: .init(location: 0, length: 0), replacementRange: selection)
        surface.input.unmarkText()
        try shot("cleared")
        window.setContentSize(CompanionGeometry.minimum)
        try shot("minimum")
        try listen()
        try shot("listening")
        voice.confirm()
        try shot("transcribing")
        voice.cancel()
        window.setContentSize(.init(width: 560, height: 620))
        turn.answer += "\n\n```swift\nlet window = NSWindow()\n```\n\n| English | 中文 |\n| --- | --- |\n| open | 打开 |"
        model.state.turns = [turn]
        try shot("rich")
        window.setContentSize(.init(width: 360, height: 500))
        let reference = CompanionTurn(sessionID: "one", id: "2", attemptID: "2", prompt: "probe 的中文",
                                      answer: Self.wordExample, status: .completed)
        model.state.turns = [reference]
        surface.setPointerInside(false, animated: false)
        surface.layoutSubtreeIfNeeded()
        let scroll = surface.transcript.scroll
        func read(at y: CGFloat) {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        read(at: 0)
        try shot("probe")
        read(at: 170)
        try shot("reading")
        let viewport = scroll.documentVisibleRect
        surface.setPointerInside(true, animated: false)
        try shot("hover")
        guard scroll.documentVisibleRect == viewport, surface.closeButton.alphaValue == 1 else {
            throw CocoaError(.featureUnsupported)
        }
        print("fixed viewport", NSStringFromRect(viewport))
        surface.setPointerInside(false, animated: false)
        surface.transcript.goToBottom()
        try shot("bottom")
        model.state.draft = "用一个例句说明。"
        try shot("ready")
        model.state.draft = ""
        model.state.turns[0].status = .streaming
        try shot("stop")
        model.state.turns = [reference]
        model.state.draft = "第一行\n第二行\n第三行"
        window.setContentSize(CompanionGeometry.minimum)
        try shot("multiline")
        model.state.draft = ""
        window.setContentSize(.init(width: 440, height: 520))
        let board = ReviewSession.clipboard
        guard board.name != .general else { throw CocoaError(.featureUnsupported) }
        defer { board.releaseGlobally() }
        surface.transcript.rows.last?.copyButton.onPress?()
        guard board.string(forType: .string) == reference.answer else { throw CocoaError(.fileReadCorruptFile) }
        print("isolated-copy exact-markdown=true")
        let manager = ManagementWindowController(library: PromptLibrary(entries: []))
        manager.window?.setContentSize(NSSize(width: 1100, height: 720))
        manager.root.companion.bind(model)
        manager.root.chats.onPress?()
        try shot("history", source: manager.root)
        manager.root.memories.onPress?()
        try shot("memories", source: manager.root)
        manager.root.companion.content.importButton.onPress?()
        try shot("import", source: manager.root)
        if CommandLine.arguments.contains("--qa-stress") {
            try stress(panel, model: model)
        }
        print(directory.path)
    }

    // Fixed content isolates the layout from differences in generated answers.
    static let wordExample = """
    **probe**

    核心含义：**主动探测，以获取未知的信息。**

    | 词性 | 中文意思 |
    | --- | --- |
    | 名词 n. | 探针、探测器、探测、调查 |
    | 动词 v. | 探测、探索、深入调查 |

    在**计算机网络（Computer Networking）**中：

    - **probe packet**：探测数据包
    - **send a probe**：发送一个探测包
    - **network probing**：网络探测
    - **probe the network**：探测网络

    例句：

    Traceroute sends probe packets to discover intermediate routers.

    Traceroute 发送探测数据包，以发现路径上的中间路由器。

    这里的 **probe** 就是主动发送一个数据包，通过观察返回的响应，获取网络中的未知信息。
    """

    // Sample only this non-activated process. The full App, focus and hotkeys need a desktop run.
    private static func stress(_ panel: CompanionWindowController, model: CompanionModel) throws {
        var readings = [UInt64]()
        var peak: Int64 = 0
        func sample() throws {
            var info = task_vm_info_data_t()
            var size = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
            let capacity = Int(size)
            let status = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &size)
                }
            }
            guard status == KERN_SUCCESS else { throw CocoaError(.featureUnsupported) }
            readings.append(info.phys_footprint)
            peak = max(peak, info.ledger_phys_footprint_peak)
        }
        let template = String(repeating: "这是一段合成的文字，用来检查长对话换行、内存和滚动。", count: 20)
        try sample()
        weak var probe: CompanionTurnView?
        for group in 0..<60 {
            autoreleasepool {
                var state = CompanionState(sessionID: String(group))
                state.turns = (0..<24).map { i in
                    CompanionTurn(sessionID: String(group), id: "g\(group)-\(i)", attemptID: String(i),
                                  prompt: "测试 \(i)", answer: template, status: .completed)
                }
                state.turns[23].status = .streaming
                model.state = state
                panel.surface.layoutSubtreeIfNeeded()
            }
            if group == 0 { probe = panel.surface.transcript.rows.first }
            // A synchronous layout loop must also service the display transaction
            // and deferred releases normally flushed between real AppKit events.
            CATransaction.flush()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005))
            for _ in 0..<12 {
                autoreleasepool {
                    model.state.turns[23].answer += template
                    panel.surface.layoutSubtreeIfNeeded()
                }
                try sample()
            }
            if group % 12 == 11 { print("firstRowRetained=\(probe != nil) offscreen groups=\(group+1) bytes=\(readings.last!)") }
        }
        model.state = .init()
        panel.surface.layoutSubtreeIfNeeded()
        try sample()
        print("offscreen samples=\(readings.count) initialBytes=\(readings[0]) lastBytes=\(readings.last!) peakBytes=\(peak)")
        guard !panel.isPresented, peak > 0, peak <= 1_000_000_000 else { throw CocoaError(.featureUnsupported) }
    }
}


@MainActor private final class FixtureClip: VoiceCapture {
    func level() -> Float? { 0.4 }
    func finish() throws -> Data { Data([1]) }
    func discard() {}
}
