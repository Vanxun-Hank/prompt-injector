import AppKit

/// Reusable list/edit content for the two management pages. Never placed in the chat panel.
@MainActor final class CompanionLibraryView: FlippedView, NSTextViewDelegate {
    enum Page { case history, memories }
    private enum Mode { case list, write, confirmDelete, conflict }
    private var mode = Mode.list
    private var current: CompanionMemory?
    private var history = [CompanionHistory]()
    private var memories = [CompanionMemory]()
    private var activeID: String?
    private let memoryUndo = UndoManager()
    func undoManager(for view: NSTextView) -> UndoManager? { memoryUndo }
    private var submitting = false
    private var busy = false
    private let list = NSScrollView()
    private let document = FlippedView()
    private let field = InputSurface(color: Theme.panel, radius: 12, border: Theme.hex(0x626262))
    private let textDocument = TextDocument()
    var editor: NSTextView { textDocument.text }
    private let empty = Theme.label("", size: 14, color: Theme.secondary)
    let importButton = ActionButton(title: "导入记忆", symbol: "plus", target: nil, action: nil)
    let saveButton = ActionButton(title: "保存", symbol: nil, primary: true, target: nil, action: nil)
    let cancelButton = ActionButton(title: "取消", symbol: nil, target: nil, action: nil)
    let deleteButton = companionIcon("trash", "删除记忆")
    private(set) var historyButtons = [ActionButton]()
    private(set) var memoryButtons = [ActionButton]()
    private(set) var page = Page.history
    var onAction: ((CompanionAction) -> Void)?
    private(set) var pageTitle = ""
    var onTitle: ((String) -> Void)?
    var editing: Bool { mode != .list }
    var defaultFocus: NSResponder { editing ? editor : list }

    override init(frame: NSRect) {
        super.init(frame: frame)
        list.documentView = document
        list.drawsBackground = false; list.hasVerticalScroller = true; list.scrollerStyle = .overlay
        empty.alignment = .center
        [list, empty, field, importButton, saveButton, cancelButton, deleteButton].forEach(addSubview)
        field.addSubview(textDocument.scroll)
        editor.isRichText = false
        editor.importsGraphics = false
        editor.font = .systemFont(ofSize: 15)
        editor.textColor = Theme.text; editor.insertionPointColor = Theme.text
        editor.setAccessibilityLabel("记忆内容")
        editor.delegate = self
        importButton.onPress = { [weak self] in self?.show(.write, item: nil) }
        cancelButton.onPress = { [weak self] in self?.cancel() }
        deleteButton.onPress = { [weak self] in
            guard let self, let item = self.current else { return }
            self.show(.confirmDelete, item: item)
        }
        saveButton.onPress = { [weak self] in self?.commit() }
        importButton.outlined = true
    }
    required init?(coder: NSCoder) { fatalError() }

    func display(_ page: Page, state: CompanionState) {
        self.page = page
        apply(state)
        show(.list, item: nil)
        list.contentView.scroll(to: .zero)
    }

    func apply(_ state: CompanionState) {
        let changed = history != state.history || memories != state.memories || activeID != state.sessionID
        history = state.history
        memories = state.memories
        activeID = state.sessionID
        busy = state.busy
        if submitting && !busy {
            submitting = false
            if state.error == nil { show(.list, item: nil); return }
        }
        if changed && !editing { refreshRows() }
        enableActions()
    }

    private func enableActions() {
        saveButton.isEnabled = !busy && (mode != .write || !editor.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        cancelButton.isEnabled = !submitting
        importButton.isEnabled = !busy
        deleteButton.isEnabled = !busy
        if mode == .write { editor.isEditable = !submitting }
        for row in historyButtons + memoryButtons where row.isEnabled == busy { row.isEnabled = !busy }
    }

    private func show(_ next: Mode, item: CompanionMemory?) {
        mode = next; current = item
        list.isHidden = editing
        field.isHidden = !editing
        saveButton.isHidden = !editing; cancelButton.isHidden = !editing
        deleteButton.isHidden = mode != .write || item == nil
        importButton.isHidden = editing || page == .history
        editor.isEditable = mode == .write
        editor.allowsUndo = editor.isEditable
        memoryUndo.removeAllActions()
        editor.string = item?.text ?? ""
        cancelButton.textOnly("取消")
        saveButton.ink = nil
        switch mode {
        case .list:
            pageTitle = page == .history ? "历史对话" : "个人记忆"
            refreshRows()
        case .write:
            pageTitle = item == nil ? "导入记忆" : "编辑记忆"
            saveButton.textOnly(item == nil ? "确认导入" : "保存")
        case .confirmDelete:
            pageTitle = "删除这条记忆？"
            saveButton.textOnly("删除"); saveButton.ink = Theme.error
        case .conflict:
            pageTitle = "记忆冲突"
            editor.string = "原有记忆\n" + (item?.text ?? "") + "\n\n新建议\n" + (item?.conflict ?? "")
            saveButton.textOnly("使用新建议"); cancelButton.textOnly("保留原有")
        }
        onTitle?(pageTitle)
        editor.setSelectedRange(.init(location: 0, length: 0))
        textDocument.scroll.contentView.scroll(to: .zero)
        empty.isHidden = editing || !historyButtons.isEmpty || !memoryButtons.isEmpty
        enableActions()
        needsLayout = true
        if editing { window?.makeFirstResponder(editor) }
    }

    func back() {
        guard !submitting else { return }
        show(.list, item: nil)
    }

    private func cancel() {
        guard !submitting else { return }
        if mode == .conflict, let current {
            submitting = true
            onAction?(.resolve(current, accept: false))
        } else { back() }
    }

    private func commit() {
        guard !busy, !submitting, !editor.hasMarkedText() else { return }
        let action: CompanionAction
        switch mode {
        case .list: return
        case .write:
            let value = editor.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { return }
            action = current.map { .editMemory($0, value) } ?? .importMemory(value)
        case .confirmDelete:
            guard let current else { return }
            action = .deleteMemory(current)
        case .conflict:
            guard let current else { return }
            action = .resolve(current, accept: true)
        }
        submitting = true
        onAction?(action)
    }

    func textDidChange(_ notification: Notification) { enableActions() }

    private func refreshRows() {
        (historyButtons + memoryButtons).forEach { $0.removeFromSuperview() }
        historyButtons.removeAll(); memoryButtons.removeAll()
        func button(_ title: String) -> ActionButton {
            let row = ActionButton(title: title, symbol: nil, target: nil, action: nil)
            row.titleInsets = 16; row.toolTip = title
            row.setAccessibilityLabel(title)
            document.addSubview(row)
            return row
        }
        switch page {
        case .history:
            empty.stringValue = "暂无对话"
            for entry in history {
                let row = button(entry.title)
                row.selectedStyle = entry.id == activeID
                row.onPress = { [weak self] in self?.onAction?(.open(entry.id)) }
                historyButtons.append(row)
            }
        case .memories:
            empty.stringValue = "暂无记忆"
            for item in memories.sorted(by: { $0.conflict != nil && $1.conflict == nil }) {
                let row = button((item.conflict == nil ? "" : "待确认 · ") + item.text)
                row.onPress = { [weak self] in
                    self?.show(item.conflict == nil ? .write : .conflict, item: item)
                }
                memoryButtons.append(row)
            }
        }
        empty.isHidden = !historyButtons.isEmpty || !memoryButtons.isEmpty
        needsLayout = true
    }

    override func layout() {
        super.layout()
        // Hidden management destinations are installed before the first layout pass.
        // Insetting an empty rectangle gives CGRect.null, not a usable scroll frame.
        guard bounds.width > 24, bounds.height > 76 else { return }
        let width = bounds.width
        let rows = historyButtons + memoryButtons
        let bottom = bounds.height - 40
        list.frame = .init(x: 0, y: 0, width: width, height: max(1, importButton.isHidden ? bounds.height - 12 : bottom - 8))
        document.frame = .init(x: 0, y: 0, width: width, height: max(list.bounds.height, CGFloat(rows.count) * 48))
        for (i, row) in rows.enumerated() {
            row.frame = .init(x: 0, y: CGFloat(i) * 48, width: width, height: 44)
        }
        empty.frame = .init(x: 0, y: list.frame.midY - 12, width: width, height: 24)
        field.frame = .init(x: 0, y: 0, width: width, height: max(1, bottom - 12))
        textDocument.scroll.frame = field.bounds.insetBy(dx: 12, dy: 12)
        saveButton.frame = .init(x: width - 100, y: bottom, width: 100, height: 36)
        importButton.frame = saveButton.frame
        cancelButton.frame = .init(x: saveButton.frame.minX - 98, y: bottom, width: 90, height: 36)
        deleteButton.frame = .init(x: 0, y: bottom, width: 36, height: 36)
    }
}

/// One state source, two independent destinations. Switching tabs must not
/// destroy an unsaved memory edit or make a chat stream rebuild the sidebar.
@MainActor final class CompanionManagementView: FlippedView {
    private let heading = Theme.label("", size: 26, weight: .medium)
    private let error = Theme.label("", size: 13, color: Theme.error)
    private let history = CompanionLibraryView(frame: .zero)
    private let memories = CompanionLibraryView(frame: .zero)
    private weak var model: CompanionModel?
    private var pendingOpen: String?
    private(set) var page: CompanionLibraryView.Page = .history
    var content: CompanionLibraryView { page == .history ? history : memories }
    var resume: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        [heading, error, history, memories].forEach(addSubview)
        error.lineBreakMode = .byTruncatingTail
        history.display(.history, state: .init())
        memories.display(.memories, state: .init())
        for section in [history, memories] {
            section.onTitle = { [weak self, weak section] title in
                guard let self, section === self.content else { return }
                self.heading.stringValue = title
                self.loadFailed("")
            }
            section.onAction = { [weak self] action in
                guard let self, let model = self.model, !model.state.busy else { return }
                if case let .open(id) = action { self.pendingOpen = id }
                model.perform(action)
            }
        }
        select(.history)
        memories.importButton.isEnabled = false
    }
    required init?(coder: NSCoder) { fatalError() }

    func select(_ destination: CompanionLibraryView.Page) {
        page = destination
        history.isHidden = page != .history
        memories.isHidden = page != .memories
        heading.stringValue = content.pageTitle
        loadFailed("")
        if let model { content.apply(model.state) }
        if !isHiddenOrHasHiddenAncestor { window?.makeFirstResponder(content.defaultFocus) }
    }

    func bind(_ model: CompanionModel) {
        if self.model !== model {
            self.model?.libraryChanged = nil
            self.model = model
            model.libraryChanged = { [weak self] state in self?.apply(state) }
        }
        apply(model.state)
    }

    func loadFailed(_ message: String) {
        error.stringValue = message
        error.toolTip = message
        error.isHidden = message.isEmpty
    }

    private func apply(_ state: CompanionState) {
        history.apply(state)
        memories.apply(state)
        if !state.busy { loadFailed(state.error ?? "") }
        guard !state.busy, let requested = pendingOpen else { return }
        pendingOpen = nil
        guard page == .history, state.sessionID == requested, state.error == nil else { return }
        resume?()
    }

    override func layout() {
        super.layout()
        heading.frame = NSRect(x: 0, y: 36, width: bounds.width, height: 38)
        error.frame = NSRect(x: 0, y: 78, width: bounds.width, height: 20)
        content.frame = NSRect(x: 0, y: 108, width: bounds.width, height: max(1, bounds.height - 140))
    }
}
