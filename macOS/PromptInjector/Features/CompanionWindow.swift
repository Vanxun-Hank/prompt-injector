import AppKit

/// MaterialSurface drags its edges by calling setFrame directly, bypassing native live-resize limits.
private final class CompanionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    var route: ((NSEvent) -> Bool)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, route?(event) == true { return }
        super.sendEvent(event)
    }

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        var rect = frameRect
        rect.size.width = min(maxSize.width, max(minSize.width, rect.width))
        rect.size.height = min(maxSize.height, max(minSize.height, rect.height))
        if frameRect.maxX == frame.maxX { rect.origin.x = frame.maxX - rect.width }
        if frameRect.maxY == frame.maxY { rect.origin.y = frame.maxY - rect.height }
        super.setFrame(rect, display: flag)
    }
}

@MainActor final class CompanionWindowController: NSWindowController, NSWindowDelegate {
    let surface: CompanionSurface
    let presentation = PanelPresentation()
    var isPresented: Bool { presentation.isPresented }
    private var compact = true
    private var updating = false
    private var sizes = [true: NSSize(width: 440, height: 96), false: NSSize(width: 440, height: 520)]
    private let key = "companion.window.v1"

    init(model: CompanionModel, voice: CompanionVoice? = nil) {
        surface = CompanionSurface(model: model, voice: voice)
        let panel = CompanionPanel(contentRect: .init(origin: .zero, size: sizes[true]!),
            styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        panel.title = "Companion"
        panel.identifier = .init("PromptInjector.Companion")
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        panel.level = .floating; panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.contentView = surface
        super.init(window: panel)
        panel.route = { [weak self] in self?.surface.routeKey($0) ?? false }
        surface.onClose = { [weak self] in self?.hide() }
        surface.onGeometry = { [weak self] in self?.resize(compact: $0, minimumHeight: $1) }
        surface.refresh()
        compact = surface.compact
        if !ReviewSession.isolated {
            for mode in [true, false] {
                if let raw = UserDefaults.standard.string(forKey: key + (mode ? ".bar" : ".chat")) {
                    let saved = NSSizeFromString(raw)
                    if WindowGeometry.isValidSavedFrame(.init(origin: .zero, size: saved)) { sizes[mode] = saved }
                }
            }
        }
        if let main = NSScreen.main {
            var anchor = main.visibleFrame
            if !ReviewSession.isolated, let saved = UserDefaults.standard.string(forKey: key) {
                let rect = NSRectFromString(saved)
                if WindowGeometry.isValidSavedFrame(rect), NSScreen.screens.contains(where: { $0.visibleFrame.intersects(rect) }) {
                    anchor = rect
                }
            }
            updateFrame(anchor: anchor)
        }
        panel.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(ensureVisible),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    func toggle() {
        guard let window else { return }
        if isPresented, window.isKeyWindow, NSApp.isActive { hide(); return }
        ensureVisible()
        presentation.show(window)
        NSApp.activate(ignoringOtherApps: true)
        let point = surface.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        surface.setPointerInside(surface.bounds.contains(point), animated: false)
        surface.focus()
        DiagnosticLog.shared.write(.pageChanged, fields: .init(stage: "companion-show"))
    }

    func hide() {
        guard let window else { return }
        surface.voice.cancel()
        remember()
        presentation.hide(window)
        surface.setPointerInside(false, animated: false)
        DiagnosticLog.shared.write(.pageChanged, fields: .init(stage: "companion-hide"))
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { hide(); return false }
    func windowDidMove(_ notification: Notification) { remember() }
    func windowDidResize(_ notification: Notification) {
        guard !updating, let window else { return }
        if compact && surface.voice.active { sizes[true]?.width = window.frame.width }
        else { sizes[compact] = window.frame.size }
        remember()
    }
    func windowDidChangeScreen(_ notification: Notification) { ensureVisible() }

    private func remember() {
        guard !updating, !ReviewSession.isolated, let window else { return }
        let prefs = UserDefaults.standard
        prefs.set(NSStringFromRect(window.frame), forKey: key)
        prefs.set(NSStringFromSize(sizes[compact]!), forKey: key + (compact ? ".bar" : ".chat"))
    }

    @objc private func ensureVisible() {
        guard !updating, let window else { return }
        updateFrame(anchor: window.frame)
    }

    private func resize(compact next: Bool, minimumHeight: CGFloat) {
        guard !updating, let window else { return }
        let target = surface.voice.active ? minimumHeight : max(sizes[true]!.height, minimumHeight)
        if compact == next, !next || window.frame.height == target { return }
        compact = next
        updateFrame(anchor: window.frame)
        remember()
    }

    private func updateFrame(anchor: NSRect) {
        guard !updating, let window,
              let screen = NSScreen.screens.first(where: { $0.visibleFrame.contains(NSPoint(x: anchor.midX, y: anchor.midY)) })
                ?? window.screen ?? NSScreen.main else { return }
        updating = true
        defer { updating = false }
        let visible = screen.visibleFrame
        let voiceBar = compact && surface.voice.active
        var minSize = compact ? CompanionGeometry.compactMinimum : CompanionGeometry.minimum
        if voiceBar { minSize.height = surface.composerHeight }
        let maxSize = compact ? CompanionGeometry.compactMaximum : CompanionGeometry.maximum
        window.minSize = NSSize(width: min(minSize.width, visible.width), height: min(minSize.height, visible.height))
        window.maxSize = NSSize(width: min(maxSize.width, visible.width), height: min(voiceBar ? minSize.height : maxSize.height, visible.height))
        var size = sizes[compact]!
        if compact { size.height = max(size.height, surface.composerHeight) }
        var frame = CompanionGeometry.centered(size, on: anchor, visible: visible, compact: compact)
        if voiceBar {
            frame.size.height = window.minSize.height
            frame.origin.y = min(visible.maxY - frame.height, max(visible.minY, anchor.midY - frame.height / 2))
        }
        if window.frame != frame { window.setFrame(frame, display: true) }
    }
}

@MainActor final class CompanionSurface: MaterialSurface, NSTextViewDelegate {
    override var isFlipped: Bool { true }
    private let model: CompanionModel
    let transcript = CompanionTranscript()
    let sendButton = CompanionCircleButton(.send)
    let voice: CompanionVoice
    let microphone = companionIcon("mic", "语音输入")
    let cancelVoice = companionIcon("xmark", "取消语音输入")
    let indicator = VoiceIndicator(frame: .zero)
    private var voiceError: String?
    private var warning: String? { voice.active ? nil : voiceError ?? model.state.error }
    let newButton = companionIcon("square.and.pencil", "新对话")
    let closeButton = companionIcon("xmark.circle.fill", "收起")
    private let header = DragHeader()
    private let overlay = NSVisualEffectView()
    private var tracking: NSTrackingArea?
    private var pointerInside = false
    private var showsTools: Bool { pointerInside || NSWorkspace.shared.isVoiceOverEnabled }
    let composer = SurfaceView(color: NSColor(white: 1, alpha: 0.075), radius: 16, border: nil)
    private let document = TextDocument()
    var input: NSTextView { document.text }
    private let placeholder = Theme.label("输入消息", size: 15, color: Theme.secondary)
    private let error = Theme.label("", size: 12, color: Theme.error)
    private let dismiss = companionIcon("xmark", "关闭错误提示")
    var onClose: (() -> Void)?
    var onGeometry: ((Bool, CGFloat) -> Void)?
    private(set) var compact = true
    private var last = CompanionState()
    private var editingDraft = false
    private let draftUndo = UndoManager()
    func undoManager(for view: NSTextView) -> UndoManager? { draftUndo }

    init(model: CompanionModel, voice: CompanionVoice? = nil) {
        self.model = model
        let voice = voice ?? CompanionVoice()
        self.voice = voice
        super.init(frame: .zero)
        overlay.material = .headerView
        overlay.blendingMode = .withinWindow
        overlay.state = .active
        overlay.wantsLayer = true
        overlay.layer?.backgroundColor = Theme.shell.withAlphaComponent(0.24).cgColor
        [transcript, composer, overlay, header, placeholder, document.scroll,
         newButton, closeButton, microphone, cancelVoice, indicator, sendButton, error, dismiss].forEach(addSubview)
        closeButton.ink = Theme.secondary
        newButton.ink = Theme.secondary
        finishOutline()
        input.isEditable = true; input.isRichText = false; input.importsGraphics = false
        input.font = .systemFont(ofSize: 15)
        input.textColor = Theme.text; input.insertionPointColor = Theme.text
        input.allowsUndo = true
        input.delegate = self
        // IMEs change marked text before NSTextView sends its committed-edit notification.
        // Only the placeholder follows storage edits. Drafts still use textDidChange.
        NotificationCenter.default.addObserver(self, selector: #selector(composerStorageChanged(_:)),
            name: NSTextStorage.didProcessEditingNotification, object: input.textStorage)
        input.setAccessibilityLabel("输入消息")
        error.lineBreakMode = .byTruncatingTail
        microphone.symbolConfiguration = .init(pointSize: 16, weight: .medium)
        microphone.onPress = { [weak self] in self?.beginVoice() }
        cancelVoice.onPress = { [weak self] in self?.voice.cancel() }
        cancelVoice.isHidden = true
        indicator.isHidden = true
        voice.onLevel = { [weak self] in self?.indicator.push($0) }
        voice.onChange = { [weak self] in
            guard let self else { return }
            self.indicator.display(self.voice.phase)
            self.refresh()
            if !self.voice.active, self.window?.isKeyWindow == true { self.focus() }
        }
        voice.onFailure = { [weak self] failure in self?.voiceError = failure.message }
        voice.onText = { [weak self] text in
            guard let self, !self.model.state.busy, !self.input.hasMarkedText() else { return }
            let end = NSRange(location: self.input.string.utf16.count, length: 0)
            self.input.insertText(text, replacementRange: end)
            self.input.scrollRangeToVisible(self.input.selectedRange())
        }
        sendButton.onPress = { [weak self] in self?.submit() }
        newButton.onPress = { [weak self] in self?.startNew() }
        closeButton.onPress = { [weak self] in self?.onClose?() }
        dismiss.onPress = { [weak self] in
            guard let self else { return }
            if self.voiceError != nil { self.voiceError = nil; self.refresh() }
            else { self.model.perform(.dismissError) }
        }
        transcript.onAction = { [weak self] in self?.model.perform($0) }
        model.changed = { [weak self] in self?.refresh() }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { setPointerInside(true) }
    override func mouseExited(with event: NSEvent) { setPointerInside(false) }

    func setPointerInside(_ value: Bool, animated: Bool = true) {
        guard pointerInside != value else { return }
        pointerInside = value
        showHeader(animated: animated)
    }

    // The hover controls float over the same viewport. A moving pointer must
    // never resize the text, invalidate a selection or alter the scroll anchor.
    private func showHeader(animated: Bool) {
        overlay.isHidden = compact
        let views: [NSView] = [overlay, header, closeButton, newButton]
        let opacity: CGFloat = showsTools && !(voice.active && compact) ? 1 : 0
        for view in views where view.alphaValue != opacity {
            if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.12
                    view.animator().alphaValue = opacity
                }
            } else { view.alphaValue = opacity }
        }
    }

    private func beginVoice() {
        guard !voice.active, !model.state.busy, !model.state.streaming, !input.hasMarkedText() else { return }
        voiceError = nil
        voice.begin()
    }

    var composerHeight: CGFloat {
        if voice.active { return 56 }
        let width = max(1, bounds.width - (compact ? 106 : 64))
        let height = input.attributedString().boundingRect(with: .init(width: width, height: 2048),
                                                           options: [.usesLineFragmentOrigin, .usesFontLeading]).height
        return (compact ? 96 : 90) + min(72, max(0, ceil(height) - 22)) + (warning == nil ? 0 : 26)
    }

    func refresh() {
        let state = model.state
        let switched = last.sessionID != state.sessionID
        let sent = state.turns.last?.id != last.turns.last?.id
        if switched || sent { voiceError = nil }
        if voice.active && (switched || sent || state.busy || state.streaming || state.draft != last.draft) {
            voice.cancel()
            return
        }
        if !editingDraft, (switched || sent || last.draft != state.draft), input.string != state.draft {
            if !input.hasMarkedText() {
                input.string = state.draft
                input.setSelectedRange(.init(location: input.string.utf16.count, length: 0))
            }
        }
        if switched || sent { draftUndo.removeAllActions() }
        let editable = !state.busy && !voice.active
        if !input.hasMarkedText(), input.isEditable != editable { input.isEditable = editable }
        document.scroll.isHidden = voice.active
        cancelVoice.isHidden = !voice.active
        if switched || state.turns != last.turns || state.busy != last.busy || state.hasEarlier != last.hasEarlier {
            transcript.apply(state)
        }
        last = state
        compact = state.turns.isEmpty
        transcript.isHidden = compact
        composer.isHidden = compact
        updatePlaceholder()
        newButton.isEnabled = !state.busy
        showHeader(animated: false)
        error.stringValue = warning ?? ""
        error.toolTip = warning
        error.isHidden = warning == nil; dismiss.isHidden = warning == nil
        updateSend()
        needsLayout = true
        onGeometry?(compact, composerHeight)
        if (switched || sent) && window?.isKeyWindow == true { focus() }
    }

    private func updateSend() {
        let streaming = model.state.streaming
        microphone.isHidden = voice.active || streaming
        microphone.isEnabled = !model.state.busy && !input.hasMarkedText()
        sendButton.display(streaming ? .stop : .send)
        let label = voice.active ? "结束录音并转写" : streaming ? "停止生成" : "发送"
        sendButton.setAccessibilityLabel(label)
        sendButton.toolTip = label
        if voice.active { sendButton.isEnabled = voice.phase == .listening; return }
        sendButton.isEnabled = !model.state.busy && (streaming || (!input.hasMarkedText() &&
            !input.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
    }

    private func submit() {
        if voice.active { voice.confirm(); return }
        guard !model.state.busy, !input.hasMarkedText() else { return }
        if model.state.streaming { model.perform(.stop); return }
        let text = input.string
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        model.perform(.send(text))
    }

    @objc private func composerStorageChanged(_ notification: Notification) {
        updatePlaceholder()
    }

    private func updatePlaceholder() {
        placeholder.isHidden = voice.active || (input.textStorage?.length ?? 0) > 0
    }

    func textDidChange(_ notification: Notification) {
        updateSend()
        guard !input.hasMarkedText() else { return }
        editingDraft = true
        model.perform(.draft(input.string))
        editingDraft = false
        needsLayout = true
        onGeometry?(compact, composerHeight)
    }

    private func startNew() {
        guard !model.state.busy, !input.hasMarkedText() else { return }
        voice.cancel()
        model.perform(.newSession)
        refresh()
        focus()
    }

    func focus() {
        window?.makeFirstResponder(voice.active ? nil : input)
    }

    func routeKey(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown,
              (window?.firstResponder as? NSTextInputClient)?.hasMarkedText() != true else { return false }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if voice.active {
            if (flags.isEmpty && event.keyCode == 53) || (flags == .command && event.charactersIgnoringModifiers == ".") {
                voice.cancel()
                return true
            }
            if [36, 76].contains(event.keyCode) {
                if flags.isEmpty && !event.isARepeat { voice.confirm() }
                return true
            }
        }
        if flags == .command {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case ".": if model.state.streaming { model.perform(.stop) }; return true
            case "n": if !event.isARepeat { startNew() }; return true
            case "w": onClose?(); return true
            default: return false
            }
        }
        if event.keyCode == 53 && flags.isEmpty {
            onClose?()
            return true
        }
        guard window?.firstResponder === input, [36, 76].contains(event.keyCode) else { return false }
        if flags == .shift { input.insertNewlineIgnoringFieldEditor(nil); return true }
        if flags.isEmpty {
            if !event.isARepeat, !model.state.streaming { submit() }
            return true
        }
        return false
    }

    override func layout() {
        super.layout()
        let width = bounds.width, height = bounds.height
        guard width >= 260, height >= (voice.active ? 56 : 80) else { return }
        let warning: CGFloat = error.isHidden ? 0 : 26
        let composerHeight = min(self.composerHeight, max(142 + warning, height - 152))
        composer.frame = .init(x: 16, y: height - composerHeight - 16, width: width - 32, height: composerHeight)
        let edge: CGFloat = compact ? 0 : 16
        let toolsY = height - edge - 46
        let inset: CGFloat = compact ? 18 : 32
        overlay.frame = .init(x: 0, y: 0, width: width, height: 40)
        // In compact mode keep a drag strip behind the controls and a fixed
        // text inset on the right so hovering never reflows the first line.
        header.frame = compact ? bounds : overlay.frame
        newButton.frame = .init(x: width - (compact ? 42 : 38), y: 2, width: 36, height: 36)
        closeButton.frame = .init(x: compact ? width - 78 : 4, y: 2, width: 36, height: 36)
        let inputTop = (compact ? 0 : composer.frame.minY) + 14
        sendButton.frame = .init(x: width - edge - (compact ? 48 : 41), y: toolsY + 2, width: 32, height: 32)
        microphone.frame = sendButton.frame.offsetBy(dx: -42, dy: 0)
        if voice.active {
            let bar = compact ? bounds : composer.frame
            sendButton.frame.origin.y = bar.midY - 16
            cancelVoice.frame = .init(x: bar.minX + (compact ? 16 : 9), y: bar.midY - 16, width: 32, height: 32)
            indicator.frame = bar.insetBy(dx: 54, dy: 0)
        }
        let inputBottom = toolsY - warning
        let usable = width - (compact ? 106 : 64)
        document.scroll.frame = .init(x: inset, y: inputTop, width: usable, height: max(22, inputBottom - inputTop))
        Theme.placeLine(placeholder, in: .init(x: inset, y: inputTop, width: usable, height: 20))
        error.frame = .init(x: inset, y: inputBottom, width: width - 2 * inset - 30, height: 22)
        dismiss.frame = .init(x: error.frame.maxX, y: error.frame.minY, width: 24, height: 22)
        transcript.frame = .init(x: 0, y: 0, width: width, height: max(0, composer.frame.minY - 4))
    }
}
