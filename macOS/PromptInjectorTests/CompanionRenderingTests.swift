import XCTest
import AppKit
@testable import PromptInjector

final class CompanionRenderingTests: XCTestCase {
    func testFramesStayInsideScreenAndRestoreCenter() {
        let external = CGRect(x: -1920, y: -180, width: 1920, height: 1024)
        let large = CompanionGeometry.clamp(CGRect(x: -2600, y: -420, width: 2010, height: 1620), to: external, compact: false)
        XCTAssertEqual(large.size, CompanionGeometry.maximum)
        XCTAssertTrue(external.contains(large))
        let tiny = CompanionGeometry.clamp(CGRect(x: 100, y: 0, width: 300, height: 200), to: external, compact: false)
        XCTAssertEqual(tiny.size, CompanionGeometry.minimum)
        XCTAssertTrue(external.contains(tiny))
        let bar = CompanionGeometry.centered(.init(width: 440, height: 96), on: external, visible: external, compact: true)
        let expanded = CompanionGeometry.centered(.init(width: 620, height: 520), on: bar, visible: external, compact: false)
        XCTAssertEqual(expanded.midX, bar.midX)
        XCTAssertEqual(expanded.midY, bar.midY)
        XCTAssertEqual(expanded.width, 620)
    }

    func testStreamingCodePreservesIndentationAndIgnoresNestedFences() {
        let input = "片段\n````swift\n  let x = 1\n```"
        let code = CompanionMarkdown.Block.code(language: "swift", body: "  let x = 1\n```")
        XCTAssertEqual(CompanionMarkdown.blocks(input), [.text("片段"), code])
        XCTAssertEqual(CompanionMarkdown.blocks(input + "\n````\n结束"), [.text("片段"), code, .text("结束")])
    }

    func testTableAndNonTableDoNotDropTokens() {
        let input = "| A | B |\n|:--|--:|\n| 中🎯 | x\\|y |\n下一行"
        XCTAssertEqual(CompanionMarkdown.blocks(input), [.table([["A", "B"], ["中🎯", "x|y"]]), .text("下一行")])
        let partial = "A | B\n-- |"
        XCTAssertEqual(CompanionMarkdown.blocks(partial), [.text(partial)])
    }

    @MainActor func testReadableBlocksPreserveSymbolsAndStyles() {
        let text = CompanionMarkdown.render(.text("# 课程笔记\n- **概念** 和 `Array<T>`\n公式 \\(a_i = \\pi x^2\\)"))
        XCTAssertEqual(text.string, "课程笔记\n• 概念 和 Array<T>\n公式 \\(a_i = \\pi x^2\\)")
        let code = (text.string as NSString).range(of: "Array")
        let font = text.attribute(.font, at: code.location, effectiveRange: nil) as? NSFont
        XCTAssertEqual(font?.isFixedPitch, true)
        let table = CompanionMarkdown.render(.table([["课程", "参考"], ["A", "📘 2"]]))
        XCTAssertEqual(table.string, "课程\t参考\nA\t📘 2")
        let source = "    print(\"中文🎉\")"
        XCTAssertEqual(CompanionMarkdown.render(.code(language: "swift", body: source)).string, source)
    }

    @MainActor func testMemoryActionsNeverWriteUntilConfirmed() {
        let library = CompanionLibraryView(frame: NSRect(x: 0, y: 0, width: 360, height: 248))
        let memory = CompanionMemory(id: "m", text: "先给译文", version: 7)
        let state = CompanionState(memories: [memory])
        var actions = [CompanionAction]()
        library.onAction = { actions.append($0) }
        library.display(.memories, state: state)
        library.importButton.onPress?()
        library.editor.string = "临时测试"
        library.cancelButton.onPress?()
        XCTAssertEqual(actions, [])
        library.memoryButtons.first?.onPress?()
        library.editor.string = "译文在前"
        library.saveButton.onPress?()
        XCTAssertEqual(actions, [.editMemory(memory, "译文在前")])
        library.apply(.init(memories: [memory], error: "保存失败"))
        XCTAssertTrue(library.editing)
        XCTAssertEqual(library.editor.string, "译文在前")
        library.cancelButton.onPress?()
        library.memoryButtons.first?.onPress?()
        library.deleteButton.onPress?()
        XCTAssertEqual(actions.count, 1)
        library.saveButton.onPress?()
        XCTAssertEqual(actions.last, .deleteMemory(memory))
    }

    @MainActor func testConflictBackDoesNotChooseEitherVersion() throws {
        let library = CompanionLibraryView(frame: NSRect(x: 0, y: 0, width: 360, height: 248))
        let existing = CompanionMemory(id: "p", text: "保持中文", version: 4, conflict: "使用英文")
        var actions = [CompanionAction]()
        library.onAction = { actions.append($0) }
        library.display(.memories, state: .init(memories: [existing]))
        try XCTUnwrap(library.memoryButtons.first).onPress?()
        XCTAssertTrue(library.editor.string.contains("保持中文"))
        XCTAssertTrue(library.editor.string.contains("使用英文"))
        library.back()
        XCTAssertTrue(actions.isEmpty)
        try XCTUnwrap(library.memoryButtons.first).onPress?()
        library.saveButton.onPress?()
        XCTAssertEqual(actions, [.resolve(existing, accept: true)])
    }

    @MainActor func testStreamRetainsSelectedTextAndSwitchesSessions() throws {
        let view = CompanionTranscript(frame: NSRect(x: 0, y: 0, width: 360, height: 220))
        var turn = CompanionTurn(sessionID: "A", id: "t1", attemptID: "1", prompt: "问题", answer: "前缀：中文📖")
        view.apply(.init(sessionID: "A", turns: [turn]))
        view.layoutSubtreeIfNeeded()
        let answer = try XCTUnwrap(view.rows.first?.answerViews.first)
        let range = (answer.string as NSString).range(of: "中文📖")
        answer.setSelectedRange(range)
        turn.answer += String(repeating: "\n一段追加的内容", count: 32)
        view.apply(.init(sessionID: "A", turns: [turn]))
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.rows.count, 1)
        XCTAssertTrue(view.rows.first?.answerViews.first === answer)
        XCTAssertEqual(answer.selectedRange(), range)
        XCTAssertGreaterThan(answer.bounds.height, view.bounds.height)
        XCTAssertGreaterThan(answer.textContainer?.containerSize.width ?? 0, 200)
        XCTAssertEqual(view.scroll.documentVisibleRect.minY, 0, accuracy: 1)
        XCTAssertFalse(view.bottomButton.isHidden)
        view.reduceMotion = { true }
        view.bottomButton.onPress?()
        XCTAssertTrue(view.bottomButton.isHidden)
        view.apply(.init(sessionID: "B"))
        XCTAssertTrue(view.rows.isEmpty)
    }

    @MainActor func testRetryOnlyForNonSuccessfulFinalAttempt() throws {
        let row = CompanionTurnView()
        var turn = CompanionTurn(sessionID: "A", id: "t1", attemptID: "1", prompt: "question")
        for state: CompanionTurn.Status in [.streaming, .cancelled, .interrupted, .failed, .completed] {
            turn.status = state
            row.apply(turn, last: true, busy: false)
            XCTAssertEqual(row.retryButton.isHidden, state == .streaming || state == .completed)
            row.apply(turn, last: false, busy: false)
            XCTAssertTrue(row.retryButton.isHidden)
        }
    }

    @MainActor func testMarkdownSpacingOnlyBetweenParagraphs() throws {
        let body = "答复\n\n**词语用法**\n\n- 示例"
        let text = CompanionMarkdown.render(.text(body))
        XCTAssertEqual(text.string, "答复\n词语用法\n• 示例")
        let title = (text.string as NSString).range(of: "词语用法")
        let style = try XCTUnwrap(text.attribute(.paragraphStyle, at: title.location, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertGreaterThan(style.paragraphSpacingBefore, 0)
        XCTAssertLessThan(style.paragraphSpacingBefore, 16)
        let source = body + "\n\n```swift\nlet x = 1\n\nlet y = 2\n```\n\n| C | D |\n|--|--|\n\n"
        XCTAssertEqual(CompanionMarkdown.blocks(source), [
            .text(body), .code(language: "swift", body: "let x = 1\n\nlet y = 2"), .table([["C","D"]])
        ])
    }

    @MainActor func testNarrowAnswerAndWideTableFitOrScroll() throws {
        let row = CompanionTurnView()
        let url = "https://example.org/" + String(repeating: "abc", count: 90)
        let source = "多行说明\n\n" + url + "\n\n|短|第二列|\n|--|--|\n|文|" + url + "|"
        row.apply(.init(sessionID: "s", id: "r", attemptID: "a", prompt: url, answer: source, status: .failed,
                        error: String(repeating: "网络响应异常。", count: 10)), last: true, busy: false)
        let height = row.measure(328)
        XCTAssertEqual(row.answerViews.count, 2)
        XCTAssertLessThanOrEqual(row.question.bounds.width, 328)
        XCTAssertGreaterThan(row.question.bounds.height, 90)
        let answer = try XCTUnwrap(row.answerViews.first)
        XCTAssertGreaterThan(answer.bounds.height, 100)
        let table = try XCTUnwrap(row.answerViews.last)
        let viewport = try XCTUnwrap(table.enclosingScrollView)
        XCTAssertGreaterThan(table.bounds.width, viewport.bounds.width)
        XCTAssertTrue(viewport.hasHorizontalScroller)
        XCTAssertLessThanOrEqual(row.retryButton.frame.maxY, height)
        XCTAssertLessThanOrEqual(row.copyButton.frame.maxY, height)
        XCTAssertTrue(row.retryButton.isEnabled)
    }

    @MainActor func testComposerPlaceholderDuringMarkedText() throws {
        for expanded in [false, true] {
            let model = CompanionModel()
            let surface = CompanionSurface(model: model)
            if expanded {
                model.state.turns = [.init(sessionID: "s", id: "t", attemptID: "a", prompt: "Hello", status: .completed)]
            }
            surface.refresh()
            let placeholder = try XCTUnwrap(surface.subviews.compactMap { $0 as? NSTextField }
                .first { $0.stringValue == "输入消息" })
            let input = surface.input
            var actions = [CompanionAction]()
            model.perform = { actions.append($0) }
            let current = NSRange(location: NSNotFound, length: 0)
            XCTAssertFalse(placeholder.isHidden)
            for pinyin in ["n", "ni"] {
                input.setMarkedText(pinyin, selectedRange: NSRange(location: pinyin.utf16.count, length: 0),
                                    replacementRange: current)
                XCTAssertTrue(input.hasMarkedText())
                XCTAssertTrue(placeholder.isHidden, "Placeholder overlaps marked text in expanded=\(expanded)")
                XCTAssertFalse(surface.sendButton.isEnabled)
            }
            XCTAssertTrue(actions.isEmpty)
            input.setMarkedText("", selectedRange: .init(location: 0, length: 0), replacementRange: current)
            input.unmarkText()
            XCTAssertTrue(input.string.isEmpty)
            XCTAssertFalse(placeholder.isHidden)
            input.setMarkedText("ni", selectedRange: .init(location: 2, length: 0), replacementRange: current)
            input.insertText("你", replacementRange: current)
            XCTAssertEqual(input.string, "你")
            XCTAssertTrue(placeholder.isHidden)
            XCTAssertTrue(surface.sendButton.isEnabled)
            XCTAssertTrue(actions.contains(.draft("你")))
            XCTAssertFalse(actions.contains(.draft("ni")))
            input.selectAll(nil)
            input.deleteBackward(nil)
            XCTAssertFalse(placeholder.isHidden)
            XCTAssertFalse(surface.sendButton.isEnabled)
        }
    }

    @MainActor func testClassicOverlayNeverMovesTranscriptOrComposer() throws {
        let model = CompanionModel()
        let view = CompanionSurface(model: model)
        view.frame = .init(x: 0, y: 0, width: 360, height: 500)
        let text = String(repeating: "可滚动内容\n", count: 52)
        let turn = CompanionTurn(sessionID: "s", id: "t", attemptID: "a", prompt: "probe的中文", answer: text, status: .completed)
        model.state = .init(sessionID: "s", turns: [turn])
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.composer.frame, .init(x: 16, y: 394, width: 328, height: 90))
        XCTAssertEqual(view.transcript.frame.minY, 0)
        let scroll = view.transcript.scroll
        scroll.contentView.scroll(to: .init(x: 0, y: 128))
        scroll.reflectScrolledClipView(scroll.contentView)
        let offset = scroll.documentVisibleRect.origin
        let transcript = view.transcript.frame
        let composer = view.composer.frame
        for entered in [true, false, true] {
            view.setPointerInside(entered, animated: false)
            view.layoutSubtreeIfNeeded()
            XCTAssertEqual(view.closeButton.alphaValue, entered || NSWorkspace.shared.isVoiceOverEnabled ? 1 : 0)
            XCTAssertEqual(view.closeButton.frame.midY, 20)
            XCTAssertEqual(view.newButton.alphaValue, view.closeButton.alphaValue)
            XCTAssertGreaterThan(view.newButton.frame.minX, view.closeButton.frame.maxX)
            XCTAssertEqual(scroll.documentVisibleRect.origin, offset)
            XCTAssertEqual(view.transcript.frame, transcript)
            XCTAssertEqual(view.composer.frame, composer)
            XCTAssertFalse(view.subviews.contains { $0 is LogoView || $0 is CompanionLibraryView })
            XCTAssertFalse(view.subviews.compactMap(\.toolTip).contains { ["历史对话", "个人记忆"].contains($0) })
        }
        let send = view.sendButton
        XCTAssertEqual(send.frame.size, .init(width: 32, height: 32))
        XCTAssertEqual(composer.maxX - send.frame.midX, 25)
        XCTAssertEqual(composer.maxY - send.frame.midY, 28)
        XCTAssertFalse(send.isEnabled)
        model.state.draft = "问题"
        XCTAssertEqual(send.glyph, .send)
        XCTAssertTrue(send.isEnabled)
        model.state.turns[0].status = .streaming
        XCTAssertEqual(send.glyph, .stop)
        XCTAssertTrue(send.isEnabled)
        model.state.turns[0].status = .completed
        XCTAssertEqual(send.glyph, .send)
        XCTAssertFalse(view.transcript.bottomButton.isHidden)
        XCTAssertEqual(composer.minY - view.transcript.bottomButton.frame.midY, 36)
        view.transcript.reduceMotion = { true }
        view.transcript.bottomButton.onPress?()
        XCTAssertTrue(view.transcript.bottomButton.isHidden)
    }

    @MainActor func testCompactBubbleHangingListAndTableRows() throws {
        let view = CompanionTranscript(frame: .init(x: 0, y: 0, width: 360, height: 500))
        let body = "## probe\n\n这个单词有不同词性。\n\n| 词性 | 中文意思 |\n|---|---|\n|名词 n.| 探针、探测器 |\n|动词 v.| 调查、探查 |\n\n- **probe packet**：探测包\n- **probe the network**：探测网络。"
        view.apply(.init(sessionID: "s", turns: [
            .init(sessionID: "s", id: "t", attemptID: "a", prompt: "probe的中文", answer: body, status: .completed)
        ]))
        view.layoutSubtreeIfNeeded()
        let row = try XCTUnwrap(view.rows.first)
        XCTAssertEqual(row.frame.minX, 16)
        let bubble = try XCTUnwrap(row.question.superview)
        XCTAssertEqual(row.bounds.maxX, bubble.frame.maxX)
        XCTAssertEqual(bubble.frame.height, 34, accuracy: 1)
        let table = try XCTUnwrap(row.answerViews.dropFirst().first)
        let tableStyle = try XCTUnwrap(table.textStorage?.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(tableStyle.minimumLineHeight, 42)
        XCTAssertEqual(tableStyle.tabStops.first?.location ?? 0, 106, accuracy: 3)
        let list = try XCTUnwrap(row.answerViews.last?.textStorage)
        let style = try XCTUnwrap(list.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(style.headIndent, 27)
        XCTAssertEqual(style.minimumLineHeight, 23)
        XCTAssertGreaterThan(style.paragraphSpacing, 0)
        let font = try XCTUnwrap(list.attribute(.font, at: 2, effectiveRange: nil) as? NSFont)
        XCTAssertEqual(font.pointSize, 14)
        XCTAssertGreaterThan(NSFontManager.shared.weight(of: font), NSFontManager.shared.weight(of: .systemFont(ofSize: 14)))
    }

    @MainActor func testStreamKeepsPartialRowsInTheTableAndPartialFencesOutOfCode() throws {
        let row = CompanionTurnView()
        var turn = CompanionTurn(sessionID: "s", id: "r", attemptID: "a", prompt: "问题")
        turn.answer = "| 词性 | 中文意思 |\n|---|---|\n| 名"
        row.apply(turn, last: true, busy: false)
        let table = try XCTUnwrap(row.answerViews.first)
        XCTAssertEqual(row.answerViews.count, 1)
        XCTAssertEqual(table.string, "词性\t中文意思\n名\t")
        turn.answer += "词 | 探针 |"
        row.apply(turn, last: true, busy: false)
        XCTAssertTrue(row.answerViews.first === table)
        XCTAssertEqual(table.string, "词性\t中文意思\n名词\t探针")
        turn.answer += "\n\n```swift\nprint(0)\n``"
        row.apply(turn, last: true, busy: false)
        XCTAssertEqual(row.answerViews.last?.string, "print(0)")
        turn.status = .cancelled
        row.apply(turn, last: true, busy: false)
        XCTAssertEqual(row.answerViews.last?.string, "print(0)\n``")
    }

    @MainActor func testStrongPunctuationTouchingCJKAndOpenMarker() throws {
        let value = CompanionMarkdown.render(.text("在**计算机网络（Computer Networking）**中："))
        XCTAssertEqual(value.string, "在计算机网络（Computer Networking）中：")
        let bold = try XCTUnwrap(value.attribute(.font, at: 3, effectiveRange: nil) as? NSFont)
        let plain = try XCTUnwrap(value.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        XCTAssertGreaterThan(NSFontManager.shared.weight(of: bold), NSFontManager.shared.weight(of: plain))
        let row = CompanionTurnView()
        var turn = CompanionTurn(sessionID: "s", id: "r", attemptID: "a", prompt: "问题", answer: "在**计算机网络")
        row.apply(turn, last: true, busy: false)
        XCTAssertEqual(row.answerViews.first?.string, "在计算机网络")
        turn.status = .cancelled
        row.apply(turn, last: true, busy: false)
        XCTAssertEqual(row.answerViews.first?.string, "在**计算机网络")
        XCTAssertEqual(CompanionMarkdown.render(.text("代码 `**`")).string, "代码 **")
    }

    @MainActor func testMinimumWindowFitsThreeDraftLinesAboveControls() throws {
        let model = CompanionModel()
        let surface = CompanionSurface(model: model)
        surface.frame = .init(origin: .zero, size: CompanionGeometry.minimum)
        model.state = .init(sessionID: "s", draft: "第一行\n第二行\n第三行", turns: [
            .init(sessionID: "s", id: "t", attemptID: "a", prompt: "问题", status: .completed)
        ])
        surface.layoutSubtreeIfNeeded()
        let scroll = try XCTUnwrap(surface.input.enclosingScrollView)
        XCTAssertGreaterThanOrEqual(scroll.contentSize.height, 54)
        XCTAssertLessThanOrEqual(scroll.frame.maxY, surface.sendButton.frame.minY)
        XCTAssertFalse(surface.composer.frame.intersects(surface.transcript.frame))
    }

    @MainActor func testCompactHoverDoesNotCoverOrReflowDraft() throws {
        let model = CompanionModel()
        let surface = CompanionSurface(model: model)
        surface.frame = .init(origin: .zero, size: CompanionGeometry.compactMinimum)
        model.state = .init(sessionID: "s", draft: "输入消息不应移动")
        surface.layoutSubtreeIfNeeded()
        let input = try XCTUnwrap(surface.input.enclosingScrollView)
        let original = input.frame
        XCTAssertFalse(surface.subviews.contains { $0 is LogoView || $0 is CompanionLibraryView })
        for entered in [true, false] {
            surface.setPointerInside(entered, animated: false)
            surface.layoutSubtreeIfNeeded()
            XCTAssertEqual(surface.closeButton.alphaValue, entered || NSWorkspace.shared.isVoiceOverEnabled ? 1 : 0)
            XCTAssertEqual(surface.newButton.alphaValue, surface.closeButton.alphaValue)
            XCTAssertFalse(input.frame.intersects(surface.newButton.frame))
            XCTAssertFalse(input.frame.intersects(surface.closeButton.frame))
            XCTAssertEqual(input.frame, original)
            XCTAssertEqual(surface.input.string, "输入消息不应移动")
        }
    }

    @MainActor func testReturnToBottomEasesOutRetargetsAndYieldsToScrolling() {
        let view = CompanionTranscript(frame: NSRect(x: 0, y: 0, width: 360, height: 320))
        var turn = CompanionTurn(sessionID: "chat", id: "t", attemptID: "a", prompt: "问题",
                                 answer: String(repeating: "段落\n", count: 60))
        let scroll = view.scroll
        let clip = scroll.contentView
        func display() {
            view.apply(.init(sessionID: turn.sessionID, turns: [turn]))
            view.layoutSubtreeIfNeeded()
        }
        func manual(_ y: CGFloat) {
            clip.scroll(to: .init(x: 0, y: y))
            scroll.reflectScrolledClipView(clip)
        }
        var elapsed: TimeInterval = 0
        view.reduceMotion = { false }
        view.now = { elapsed }
        display()
        manual(0)
        view.bottomButton.onPress?()
        var positions = [clip.bounds.minY]
        for fraction in [0.25, 0.5, 0.75, 1.0] {
            elapsed = fraction * CompanionTranscript.returnDuration
            view.advanceReturn()
            positions.append(clip.bounds.minY)
        }
        let deltas = zip(positions.dropFirst(), positions).map(-)
        XCTAssertTrue(deltas.allSatisfy { $0 > 0 })
        XCTAssertTrue(zip(deltas, deltas.dropFirst()).allSatisfy { $0 > $1 })
        XCTAssertTrue(view.bottomButton.isHidden)
        XCTAssertEqual(clip.bounds.maxY, clip.documentRect.maxY, accuracy: 1)

        manual(0)
        view.bottomButton.onPress?()
        elapsed += 0.12
        view.advanceReturn()
        turn.answer += String(repeating: "追加\n", count: 15)
        display()
        XCTAssertFalse(view.bottomButton.isHidden)
        elapsed += 0.25
        view.advanceReturn()
        XCTAssertEqual(clip.bounds.maxY, clip.documentRect.maxY, accuracy: 1)

        manual(0)
        view.bottomButton.onPress?()
        elapsed += 0.08
        view.advanceReturn()
        manual(154)
        elapsed += 0.32
        view.advanceReturn()
        XCTAssertEqual(clip.bounds.minY, 154, accuracy: 1)
        XCTAssertFalse(view.bottomButton.isHidden)

        view.bottomButton.onPress?()
        view.apply(.init(sessionID: "other"))
        view.layoutSubtreeIfNeeded()
        elapsed += 0.1
        view.advanceReturn()
        XCTAssertTrue(view.rows.isEmpty)
        XCTAssertEqual(clip.bounds.minY, 0, accuracy: 1)
    }

    @MainActor func testComposerHitTestingKeepsDragSurfaceBehindTheEditorAndButtons() throws {
        let model = CompanionModel()
        let host = FlippedView(frame: .init(origin: .zero, size: CompanionGeometry.compactMinimum))
        let view = CompanionSurface(model: model)
        host.addSubview(view)
        func hit(_ frame: NSRect) -> NSView? {
            view.hitTest(.init(x: frame.midX, y: frame.midY))
        }
        for expanded in [false, true] {
            host.frame.size = expanded ? CompanionGeometry.minimum : CompanionGeometry.compactMinimum
            view.frame = host.bounds
            let turn = CompanionTurn(sessionID: "a", id: "1", attemptID: "1", prompt: "问题", status: .completed)
            model.state = .init(sessionID: "a", turns: expanded ? [turn] : [])
            for draft in ["", "测试文字"] {
                model.state.draft = draft
                for inside in [false, true, false, true] {
                    view.setPointerInside(inside, animated: false)
                    host.layoutSubtreeIfNeeded()
                    let field = try XCTUnwrap(view.input.enclosingScrollView)
                    let text = hit(field.frame)
                    XCTAssertTrue(text === view.input, "\(String(describing: text))")
                    if !draft.isEmpty { XCTAssertTrue(hit(view.sendButton.frame) === view.sendButton) }
                    if inside {
                        XCTAssertTrue(hit(view.closeButton.frame) === view.closeButton)
                        XCTAssertTrue(hit(view.newButton.frame) === view.newButton)
                    }
                }
            }
        }
    }
}
