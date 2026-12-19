import AppKit

@MainActor
func companionIcon(_ symbol: String, _ label: String) -> ActionButton {
    let button = ActionButton(title: "", symbol: nil, target: nil, action: nil)
    button.icon(symbol, label)
    return button
}

@MainActor
private func copyMessage(_ string: String, using button: ActionButton, label: String) {
    let board = ReviewSession.clipboard
    board.clearContents()
    let ok = board.setString(string, forType: .string)
    DiagnosticLog.shared.write(ok ? .copySucceeded : .copyFailed, fields: .init(stage: "companion"))
    button.icon(ok ? "checkmark" : "exclamationmark.triangle", ok ? "已复制" : "复制失败")
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak button] in
        button?.icon("doc.on.doc", label)
    }
}

@MainActor
private final class CompanionBlockView: FlippedView {
    let text = ReviewSession.textView()
    private let horizontal = NSScrollView()
    private let dividers = CAShapeLayer()
    private let codeCopy = companionIcon("doc.on.doc", "复制代码")
    private let language = Theme.label("", size: 12, color: Theme.secondary)
    private var block: CompanionMarkdown.Block?
    private var measuredWidth: CGFloat = 0
    private var measuredHeight: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        text.isEditable = false
        text.isSelectable = true
        text.drawsBackground = false
        text.textContainerInset = .zero
        text.textContainer?.lineFragmentPadding = 0
        text.textContainer?.widthTracksTextView = true
        text.textContainer?.heightTracksTextView = true
        text.isVerticallyResizable = false
        text.isHorizontallyResizable = false
        text.maxSize = .init(width: 10_000_000, height: 10_000_000)
        text.focusRingType = .none
        text.setAccessibilityLabel("回答")
        horizontal.drawsBackground = false
        horizontal.hasHorizontalScroller = true
        horizontal.scrollerStyle = .overlay
        horizontal.autohidesScrollers = true
        wantsLayer = true
        layer?.cornerRadius = 10
        dividers.strokeColor = NSColor(white: 1, alpha: 0.16).cgColor
        dividers.lineWidth = 1
        dividers.fillColor = nil
        dividers.actions = ["path": NSNull(), "hidden": NSNull()]
        layer?.addSublayer(dividers)
        [horizontal, codeCopy, language].forEach(addSubview)
        codeCopy.onPress = { [weak self] in
            guard let self, case let .code(_, body) = self.block else { return }
            copyMessage(body, using: self.codeCopy, label: "复制代码")
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    func apply(_ next: CompanionMarkdown.Block) {
        guard next != block else { return }
        let selected = text.selectedRange()
        let value = CompanionMarkdown.render(next)
        let line: Bool
        switch next {
        case .text: line = false
        case let .code(tag, _): line = true; language.stringValue = tag
        case .table: line = true
        }
        if line != (horizontal.documentView === text) || text.superview == nil {
            if line { text.removeFromSuperview(); horizontal.documentView = text }
            else { horizontal.documentView = nil; addSubview(text) }
        }
        horizontal.isHidden = !line
        if case .code = next { codeCopy.isHidden = false } else { codeCopy.isHidden = true }
        language.isHidden = codeCopy.isHidden
        layer?.backgroundColor = codeCopy.isHidden ? nil : Theme.shell.withAlphaComponent(0.64).cgColor
        if case .table = next { dividers.isHidden = false } else { dividers.isHidden = true }
        block = next
        text.textStorage?.setAttributedString(value)
        if selected.length > 0, NSMaxRange(selected) <= value.length { text.setSelectedRange(selected) }
        measuredWidth = 0
    }

    func measure(_ width: CGFloat) -> CGFloat {
        if width == measuredWidth { return measuredHeight }
        measuredWidth = width
        let isWide = !horizontal.isHidden
        let inset: CGFloat = codeCopy.isHidden ? 0 : 12
        let top: CGFloat = codeCopy.isHidden ? inset : 36
        let usable = max(1, width - inset * 2)
        let content = text.attributedString()
        let size = content.boundingRect(with: CGSize(width: isWide ? 10_000_000 : usable, height: 10_000_000),
                                        options: [.usesLineFragmentOrigin, .usesFontLeading])
        let height = max(22, ceil(size.height) + 2)
        text.frame = NSRect(x: 0, y: 0, width: isWide ? max(usable, ceil(size.width) + 6) : usable, height: height)
        if isWide {
            codeCopy.frame = NSRect(x: width - 36, y: 3, width: 30, height: 30)
            Theme.placeLine(language, in: NSRect(x: 12, y: 0, width: max(0, width - 56), height: 36))
            horizontal.frame = NSRect(x: inset, y: top, width: usable, height: height + 6)
        }
        if case let .table(rows) = block {
            let path = CGMutablePath()
            for row in rows.indices.dropFirst() {
                let y = CGFloat(row) * CompanionMarkdown.tableRowHeight - 0.5
                path.move(to: .init(x: 0, y: y))
                path.addLine(to: .init(x: width, y: y))
            }
            dividers.path = path
        }
        measuredHeight = top + height + inset + (isWide ? 6 : 0)
        return measuredHeight
    }
}

@MainActor final class CompanionTurnView: FlippedView {
    let copyButton = companionIcon("doc.on.doc", "复制回答")
    let retryButton = companionIcon("arrow.clockwise", "重新生成")
    let question = ReviewSession.textView()
    private let bubble = SurfaceView(color: NSColor(white: 1, alpha: 0.105), radius: 16, border: nil)
    private let note = Theme.label("", size: 13, color: Theme.secondary)
    private var blocks = [CompanionBlockView]()
    var answerViews: [NSTextView] { blocks.map(\.text) }
    private(set) var turn: CompanionTurn?
    var selected: Bool { question.selectedRange().length > 0 || blocks.contains { $0.text.selectedRange().length > 0 } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        [bubble, copyButton, retryButton, note].forEach(addSubview)
        question.isEditable = false
        question.drawsBackground = false
        question.isSelectable = true
        question.isVerticallyResizable = false
        question.textContainerInset = .zero
        question.textContainer?.lineFragmentPadding = 0
        question.textContainer?.widthTracksTextView = true
        question.setAccessibilityLabel("我的消息")
        bubble.addSubview(question)
        note.maximumNumberOfLines = 0; note.lineBreakMode = .byCharWrapping
        copyButton.onPress = { [weak self] in
            guard let self, let answer = self.turn?.answer, !answer.isEmpty else { return }
            copyMessage(answer, using: self.copyButton, label: "复制回答")
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    func apply(_ value: CompanionTurn, last: Bool, busy: Bool) {
        retryButton.isHidden = !last || value.status == .streaming || value.status == .completed
        retryButton.isEnabled = !busy
        guard value != turn else { return }
        if turn?.prompt != value.prompt {
            question.textStorage?.setAttributedString(Theme.body(value.prompt, size: 14, lineHeight: 20))
        }
        turn = value
        let parsed = value.answer.isEmpty ? [] : CompanionMarkdown.blocks(value.answer, streaming: value.status == .streaming)
        while blocks.count > parsed.count { blocks.removeLast().removeFromSuperview() }
        for (i, block) in parsed.enumerated() {
            if i == blocks.count {
                let part = CompanionBlockView(frame: .zero)
                addSubview(part)
                blocks.append(part)
            }
            blocks[i].apply(block)
        }
        copyButton.isHidden = value.answer.isEmpty
        var status = ""
        switch value.status {
        case .streaming: if value.answer.isEmpty { status = "正在生成…" }
        case .cancelled: status = "已停止"
        case .failed: status = value.error ?? "生成失败"
        case .interrupted: status = "生成已中断"
        case .completed: break
        }
        note.textColor = value.status == .failed ? Theme.error : Theme.secondary
        note.stringValue = status
        note.isHidden = status.isEmpty
    }

    func measure(_ width: CGFloat) -> CGFloat {
        let maxWidth = max(32, floor(width * 0.83) - 24)
        let size = question.attributedString().boundingRect(with: CGSize(width: maxWidth, height: 10_000_000),
                                                           options: [.usesLineFragmentOrigin, .usesFontLeading])
        let w = min(maxWidth, max(12, ceil(size.width) + 2))
        let h = max(22, ceil(size.height) + 2)
        bubble.frame = .init(x: width - w - 24, y: 0, width: w + 24, height: h + 12)
        question.frame = .init(x: 12, y: 6, width: w, height: h)
        let startsWithTitle = turn.map { CompanionMarkdown.startsWithHeading($0.answer) } ?? false
        var y = bubble.frame.maxY + (startsWithTitle ? 52 : 28)
        for (index, block) in blocks.enumerated() {
            if index > 0 { y += 6 }
            let height = block.measure(width)
            block.frame = .init(x: 0, y: y, width: width, height: height)
            y += height + 6
        }
        if !note.isHidden {
            let size = note.cell?.cellSize(forBounds: .init(x: 0, y: 0, width: width, height: 10_000)) ?? .zero
            note.frame = .init(x: 0, y: y, width: width, height: max(20, ceil(size.height)))
            y = note.frame.maxY + 4
        }
        copyButton.frame = .init(x: -8, y: y, width: 30, height: 30)
        retryButton.frame = .init(x: copyButton.isHidden ? 0 : 34, y: y, width: 30, height: 30)
        return y + ((copyButton.isHidden && retryButton.isHidden) ? 0 : 30)
    }
}

@MainActor final class CompanionTranscript: FlippedView {
    let scroll = NSScrollView()
    let bottomButton = CompanionCircleButton(.bottom)
    let earlierButton = ActionButton(title: "查看更早的消息", symbol: nil, target: nil, action: nil)
    private let document = FlippedView()
    private let fade = CAGradientLayer()
    private(set) var rows = [CompanionTurnView]()
    private var active: String?
    private var follow = true
    private var jump = true
    private var anchor: (String, CGFloat)?
    private var arranging = false
    private var returnTimer: Timer?
    private var travel: (origin: CGFloat, time: TimeInterval)?
    private var advancing = false
    static let returnDuration = 0.32
    var reduceMotion = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    var now = { ProcessInfo.processInfo.systemUptime }
    var onAction: ((CompanionAction) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.verticalScroller?.controlSize = .small
        scroll.wantsLayer = true
        fade.startPoint = .init(x: 0.5, y: 0)
        fade.endPoint = .init(x: 0.5, y: 1)
        fade.colors = [NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
        fade.actions = ["bounds": NSNull(), "position": NSNull(), "locations": NSNull()]
        scroll.layer?.mask = fade
        scroll.drawsBackground = false
        scroll.documentView = document
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled),
            name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        addSubview(scroll)
        document.addSubview(earlierButton)
        earlierButton.onPress = { [weak self] in self?.onAction?(.earlier) }
        bottomButton.isHidden = true
        bottomButton.onPress = { [weak self] in self?.beginReturn() }
        addSubview(bottomButton)
        NotificationCenter.default.addObserver(self, selector: #selector(cancelReturn),
            name: NSScrollView.willStartLiveScrollNotification, object: scroll)
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func scrolled() {
        guard !arranging, !advancing else { return }
        cancelReturn()
        follow = scroll.documentVisibleRect.maxY >= document.bounds.height - 8
        bottomButton.isHidden = follow
    }

    private func beginReturn() {
        cancelReturn()
        guard !reduceMotion() else { goToBottom(); return }
        travel = (scroll.documentVisibleRect.minY, now())
        follow = false
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                self.advanceReturn()
            }
        }
        returnTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    // The destination follows appended content. An actual wheel or scrollbar event
    // cancels the trip instead of allowing a later frame to pull the reader back.
    func advanceReturn() {
        guard let travel else { return }
        let progress = min(1, max(0, (now() - travel.time) / Self.returnDuration))
        if progress >= 1 || reduceMotion() { goToBottom(); return }
        let bottom = max(0, document.bounds.height - scroll.contentSize.height)
        let remaining = CGFloat(1 - progress)
        let target = bottom - (bottom - travel.origin) * remaining * remaining * remaining
        advancing = true
        scroll.contentView.scroll(to: .init(x: 0, y: target))
        scroll.reflectScrolledClipView(scroll.contentView)
        advancing = false
    }

    @objc private func cancelReturn() {
        returnTimer?.invalidate()
        returnTimer = nil
        travel = nil
    }

    func goToBottom() {
        cancelReturn()
        let bottom = max(0, document.bounds.height - scroll.contentSize.height)
        scroll.contentView.scroll(to: .init(x: 0, y: bottom))
        scroll.reflectScrolledClipView(scroll.contentView)
        follow = true
        bottomButton.isHidden = true
    }

    func apply(_ state: CompanionState) {
        let switched = active != state.sessionID
        if switched || rows.last?.turn?.id != state.turns.last?.id {
            cancelReturn()
            jump = true
            anchor = nil
        } else if rows.first?.turn?.id != state.turns.first?.id,
                  let row = rows.first(where: { $0.frame.maxY > scroll.documentVisibleRect.minY }), let turn = row.turn {
            anchor = (turn.id, row.frame.minY - scroll.documentVisibleRect.minY)
        }
        active = state.sessionID
        earlierButton.isHidden = !state.hasEarlier
        earlierButton.isEnabled = !state.busy
        var reusable = Dictionary(uniqueKeysWithValues: rows.compactMap { row in row.turn.map { ($0.id, row) } })
        rows = state.turns.enumerated().map { index, turn in
            let row = reusable.removeValue(forKey: turn.id) ?? CompanionTurnView()
            if row.superview == nil {
                document.addSubview(row)
                row.retryButton.onPress = { [weak self] in self?.onAction?(.retry) }
            }
            row.apply(turn, last: index == state.turns.count - 1, busy: state.busy)
            return row
        }
        reusable.values.forEach { $0.removeFromSuperview() }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard bounds.width > 0, bounds.height > 0, !arranging else { return }
        arranging = true
        defer { arranging = false }
        let oldY = scroll.documentVisibleRect.minY
        let pin = jump || (follow && !rows.contains(where: \.selected))
        scroll.frame = bounds
        fade.frame = scroll.bounds
        fade.locations = [0, NSNumber(value: Double(max(0, 1 - 24 / bounds.height))), 1]
        let pad: CGFloat = 16
        let width = max(1, scroll.contentSize.width - 2 * pad)
        // The leading clearance scrolls out with the first message, never with the hover layer.
        var y: CGFloat = 54
        if !earlierButton.isHidden {
            earlierButton.frame = .init(x: (bounds.width - 140) / 2, y: y, width: 140, height: 30)
            y += 38
        }
        for row in rows {
            let height = row.measure(width)
            row.frame = .init(x: pad, y: y, width: width, height: height)
            y += height + 28
        }
        document.frame = .init(x: 0, y: 0, width: scroll.contentSize.width, height: max(y, scroll.contentSize.height))
        bottomButton.frame = .init(x: (bounds.width - 34) / 2, y: bounds.height - 49, width: 34, height: 34)
        if pin && anchor == nil { goToBottom() }
        else {
            var target = oldY
            if let (id, offset) = anchor, let item = rows.first(where: { $0.turn?.id == id }) {
                target = item.frame.minY - offset
            }
            scroll.contentView.scroll(to: .init(x: 0, y: min(max(0, target), document.bounds.height - scroll.contentSize.height)))
            scroll.reflectScrolledClipView(scroll.contentView)
            follow = travel == nil && scroll.documentVisibleRect.maxY >= document.bounds.height - 8
            bottomButton.isHidden = follow
        }
        jump = false
        anchor = nil
    }
}
