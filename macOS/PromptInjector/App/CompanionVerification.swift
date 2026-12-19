import AppKit

// Only driven by --verify-ui. No persistent store, shared controller, API credentials or network.
extension AppDelegate {
    @MainActor func verifyCompanion(output: String, captures: Bool) async -> [[String: Any]] {
        guard CommandLine.arguments.contains("--verify-ui"), ReviewSession.isolated,
              verificationDatabaseDirectory?.path == ReviewSession.directory.path,
              ReviewSession.clipboard.name != .general else {
            return [["name": "companion/isolated", "passed": false]]
        }
        var checks: [[String: Any]] = [["name": "companion/isolated", "passed": true]]
        func check(_ name: String, _ pass: Bool) {
            checks.append(["name": "companion/" + name, "passed": pass])
        }

        let model = CompanionModel()
        let panel = CompanionWindowController(model: model)
        guard let window = panel.window else {
            check("window", false)
            return checks
        }
        let view = panel.surface
        let input = view.input
        let transcript = view.transcript
        defer {
            model.perform = { _ in }
            panel.hide()
            window.orderOut(nil)
        }

        func settle() async {
            try? await Task.sleep(nanoseconds: 250_000_000)
            view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
        func capture(_ name: String, target: NSWindow? = nil) async {
            let window = target ?? window
            guard captures else { return }
            let label = "companion-" + name
            var captured = false
            var attempts = 0
            // Only retry acquisition of this specific WindowServer surface, never a failed behavior.
            while !captured && attempts < 3 && window.isVisible && window.isOnActiveSpace && window.windowNumber > 0 {
                if attempts > 0 { try? await Task.sleep(nanoseconds: 180_000_000) }
                attempts += 1
                let task = Process()
                task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                task.arguments = ["-x", "-o", "-l", String(window.windowNumber), output + "/" + label + ".png"]
                do {
                    try task.run()
                    task.waitUntilExit()
                    captured = task.terminationStatus == 0
                } catch { captured = false }
            }
            checks.append(["name": "capture/" + label, "passed": captured,
                           "frame": NSStringFromRect(window.frame), "attempts": attempts])
        }
        func key(_ code: UInt16, _ modifiers: NSEvent.ModifierFlags = []) {
            let text = code == 36 ? "\r" : "\u{1b}"
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                             timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil,
                                             characters: text, charactersIgnoringModifiers: text,
                                             isARepeat: false, keyCode: code) else {
                check("key-event-\(code)", false)
                return
            }
            window.sendEvent(event)
        }
        func replace(_ text: String, in editor: NSTextView) {
            editor.window?.makeFirstResponder(editor)
            editor.string = text
            editor.setSelectedRange(NSRange(location: text.utf16.count, length: 0))
            editor.didChangeText()
        }

        let history = CompanionHistory(id: "qa-chat", title: "流式输出示例")
        let question = "请翻译这句话\nKeep the window open."
        var turn = CompanionTurn(sessionID: history.id, id: "qa-turn", attemptID: "qa-first", prompt: question)
        let opening = "请保持窗口打开。\n\n- 术语：window 🪟\n- 公式：x² + y²\n\n```swift\nlet window ="
        let ending = " \"Companion\"\n```\n\n|中文|English|\n|---|---|\n|窗口|window|\n\n"
        let wide = "https://example.invalid/" + String(repeating: "abc", count: 40)
        let answer = opening + ending + wide + "\n" + String(repeating: "示例段落用于检查滚动和选择。\n", count: 45)
        var events: [CompanionAction] = []
        model.perform = { [weak model] action in
            guard let model else { return }
            if case .draft(let text) = action {
                model.state.draft = text
                return
            }
            events.append(action)
            // Reflect the first send before the next key event, without launching any async task.
            if action == .send(question) {
                model.state = CompanionState(sessionID: history.id, turns: [turn], history: [history])
            }
        }

        panel.toggle()
        await settle()
        let compactHeight = window.frame.height
        check("compact-focus", panel.isPresented && window.isVisible && view.compact &&
              window.firstResponder === input && window.level == .floating)
        await capture("compact")
        key(36)
        check("blank", events.isEmpty)
        input.setMarkedText("拼音", selectedRange: NSRange(location: 0, length: 2),
                            replacementRange: NSRange(location: NSNotFound, length: 0))
        let marked = input.hasMarkedText()
        let placeholderHidden = view.subviews.compactMap { $0 as? NSTextField }
            .first { $0.stringValue == "输入消息" }?.isHidden == true
        key(36)
        check("composition", marked && placeholderHidden && events.isEmpty)
        input.unmarkText()
        replace("请翻译这句话", in: input)
        key(36, [.shift])
        check("newline", input.string == "请翻译这句话\n" && events.isEmpty)
        replace(question, in: input)
        key(53)
        await settle()
        let hidden = !panel.isPresented && !window.isVisible
        panel.toggle()
        await settle()
        check("draft-restored", hidden && window.isVisible && input.string == question && events.isEmpty)

        key(36)
        key(36)
        await settle()
        check("send-once", events == [.send(question)])
        check("expanded", !view.compact && window.frame.height > compactHeight && transcript.rows.count == 1)
        turn.answer = opening
        turn.sequence = 1
        model.state.turns = [turn]
        await settle()
        await capture("stream")

        let normalSize = window.frame.size
        check("size-bounds", window.minSize == CompanionGeometry.minimum &&
              window.maxSize.width <= CompanionGeometry.maximum.width &&
              window.maxSize.height <= CompanionGeometry.maximum.height &&
              window.maxSize.width > window.minSize.width && window.maxSize.height > window.minSize.height)
        check("partial-fence", transcript.rows.last?.answerViews.contains { $0.string.contains("let window =") } == true)
        window.setContentSize(CompanionGeometry.minimum)
        await settle()
        let send = view.sendButton.convert(view.sendButton.bounds, to: view)
        check("minimum", window.frame.size == CompanionGeometry.minimum && view.bounds.contains(send) &&
              !view.sendButton.isHiddenOrHasHiddenAncestor && send.width > 0 && transcript.scroll.contentSize.height > 0)
        await capture("minimum")

        turn.answer = answer
        turn.sequence += 1
        model.state.turns = [turn]
        await settle()
        let scroll = transcript.scroll
        let clip = scroll.contentView
        let top = scroll.documentView?.isFlipped == false ? max(0, clip.documentRect.height - clip.bounds.height) : 0
        clip.scroll(to: NSPoint(x: 0, y: top))
        scroll.reflectScrolledClipView(clip)
        let readingOffset = clip.bounds.minY
        let selection = NSRange(location: 0, length: 2)
        let body = transcript.rows.last?.answerViews.first
        body?.setSelectedRange(selection)
        turn.answer += "补充说明"
        turn.sequence += 1
        model.state.turns = [turn]
        await settle()
        check("stream-reading", clip.documentRect.height > clip.bounds.height &&
              abs(clip.bounds.minY - readingOffset) < 2 &&
              transcript.rows.last?.answerViews.first?.selectedRange() == selection)
        let offeredReturn = !transcript.bottomButton.isHidden
        transcript.bottomButton.performClick(nil)
        try? await Task.sleep(for: .milliseconds(420))
        check("return-to-bottom", offeredReturn && clip.bounds.maxY >= clip.documentRect.maxY - 2)
        view.sendButton.performClick(nil)
        check("stop", events.last == .stop)
        turn.status = .cancelled
        model.state.turns = [turn]
        window.setContentSize(normalSize)
        await settle()
        transcript.rows.last?.retryButton.performClick(nil)
        check("retry", events.last == .retry)
        turn = CompanionTurn(sessionID: history.id, id: turn.id, attemptID: "qa-next",
                             prompt: question, answer: answer, sequence: 1, status: .completed)
        model.state.turns = [turn]
        await settle()
        let board = ReviewSession.clipboard
        board.clearContents()
        transcript.rows.last?.copyButton.performClick(nil)
        check("copy", board.string(forType: .string) == answer)

        view.newButton.performClick(nil)
        check("new-session", events.last == .newSession)
        model.state = CompanionState(history: [history])
        await settle()
        let manager = ManagementWindowController(library: PromptLibrary(entries: []))
        guard let managerWindow = manager.window else { return checks }
        defer { managerWindow.orderOut(nil) }
        manager.root.companion.bind(model)
        var restored = false
        manager.root.companion.resume = { restored = true }
        panel.hide()
        manager.show()
        manager.root.chats.performClick(nil)
        await settle()
        await capture("history", target: managerWindow)
        manager.root.companion.content.historyButtons.first?.performClick(nil)
        model.state = CompanionState(sessionID: history.id, turns: [turn], history: [history])
        await settle()
        check("history-switch", events.last == .open(history.id) && restored && manager.root.chats.selected &&
              transcript.rows.first?.turn == turn)
        manager.root.memories.performClick(nil)
        await settle()
        let library = manager.root.companion.content
        let preference = "阅读论文时优先使用中英对照。"
        events.removeAll()
        library.importButton.performClick(nil)
        replace(preference, in: library.editor)
        library.cancelButton.performClick(nil)
        check("memory-cancel", events.isEmpty && library.editor.isHiddenOrHasHiddenAncestor)
        library.importButton.performClick(nil)
        replace(preference, in: library.editor)
        await settle()
        await capture("memory", target: managerWindow)
        library.saveButton.performClick(nil)
        check("memory-import", events == [.importMemory(preference)])
        let memory = CompanionMemory(id: "qa-preference", text: preference)
        model.state.memories = [memory]
        library.memoryButtons.first?.performClick(nil)
        let revised = "阅读论文时先显示摘要。"
        replace(revised, in: library.editor)
        library.saveButton.performClick(nil)
        check("memory-edit", events.last == .editMemory(memory, revised))
        let saved = CompanionMemory(id: memory.id, text: revised, version: 2)
        model.state.memories = [saved]
        library.memoryButtons.first?.performClick(nil)
        library.deleteButton.performClick(nil)
        let confirming = !library.editor.isEditable && events.last == .editMemory(memory, revised)
        library.cancelButton.performClick(nil)
        check("memory-delete-cancel", confirming && !library.editing && events.last == .editMemory(memory, revised))
        let conflict = CompanionMemory(id: saved.id, text: saved.text, version: 3, conflict: preference)
        model.state.memories = [conflict]
        library.memoryButtons.first?.performClick(nil)
        let bothShown = library.editor.string.contains(preference) && library.editor.string.contains(revised)
        library.cancelButton.performClick(nil)
        check("memory-conflict", bothShown && events.last == .resolve(conflict, accept: false))
        return checks
    }
}
