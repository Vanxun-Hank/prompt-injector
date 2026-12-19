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
        let panel = CompanionWindowController(model: model)
        let surface = panel.surface
        guard let window = panel.window else { throw CocoaError(.featureUnsupported) }
        func shot(_ name: String) throws {
            surface.layoutSubtreeIfNeeded()
            guard !window.isVisible, !window.isKeyWindow, !panel.isPresented,
                  let bitmap = surface.bitmapImageRepForCachingDisplay(in: surface.bounds)
            else { throw CocoaError(.featureUnsupported) }
            surface.cacheDisplay(in: surface.bounds, to: bitmap)
            guard let data = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to: directory.appendingPathComponent(name + ".png"))
            print(name, NSStringFromSize(surface.frame.size))
        }
        let history = [CompanionHistory(id: "one", title: "翻译这句话"),
                       CompanionHistory(id: "two", title: "本地会话的生命周期")]
        let memories = [CompanionMemory(id: "m", text: "阅读论文时优先中英对照。")]
        model.state = CompanionState(sessionID: "one", history: history, memories: memories)
        try shot("bar")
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
        window.setContentSize(.init(width: 560, height: 620))
        turn.answer += "\n\n```swift\nlet window = NSWindow()\n```\n\n| English | 中文 |\n| --- | --- |\n| open | 打开 |"
        model.state.turns = [turn]
        try shot("rich")
        surface.historyButton.onPress?()
        try shot("history")
        surface.backButton.onPress?()
        surface.memoryButton.onPress?()
        try shot("memories")
        surface.library.importButton.onPress?()
        try shot("import")
        if CommandLine.arguments.contains("--qa-stress") {
            surface.library.cancelButton.onPress?()
            surface.backButton.onPress?()
            try stress(panel, model: model)
        }
        print(directory.path)
    }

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
