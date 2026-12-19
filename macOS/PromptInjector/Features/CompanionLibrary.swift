import AppKit

/// History and personal memory share one page inside the panel. Edits stay separate from the chat draft.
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
            onTitle?(page == .history ? "历史对话" : "个人记忆")
            refreshRows()
        case .write:
            onTitle?(item == nil ? "导入记忆" : "编辑记忆")
            saveButton.textOnly(item == nil ? "确认导入" : "保存")
        case .confirmDelete:
            onTitle?("删除这条记忆？")
            saveButton.textOnly("删除"); saveButton.ink = Theme.error
        case .conflict:
            onTitle?("记忆冲突")
            editor.string = "原有记忆\n" + (item?.text ?? "") + "\n\n新建议\n" + (item?.conflict ?? "")
            saveButton.textOnly("使用新建议"); cancelButton.textOnly("保留原有")
        }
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
            row.titleInsets = 12; row.toolTip = title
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
        let inset: CGFloat = bounds.width < 440 ? 16 : 24
        let width = max(1, bounds.width - 2 * inset)
        let rows = historyButtons + memoryButtons
        let bottom = bounds.height - 52
        list.frame = .init(x: inset, y: 0, width: width, height: max(1, importButton.isHidden ? bounds.height - 12 : bottom - 8))
        document.frame = .init(x: 0, y: 0, width: width, height: max(list.bounds.height, CGFloat(rows.count) * 48))
        for (i, row) in rows.enumerated() {
            row.frame = .init(x: 0, y: CGFloat(i) * 48, width: width, height: 44)
        }
        empty.frame = .init(x: inset, y: list.frame.midY - 12, width: width, height: 24)
        field.frame = .init(x: inset, y: 0, width: width, height: max(1, bottom - 12))
        textDocument.scroll.frame = field.bounds.insetBy(dx: 12, dy: 12)
        saveButton.frame = .init(x: bounds.width - inset - 100, y: bottom, width: 100, height: 36)
        importButton.frame = saveButton.frame
        cancelButton.frame = .init(x: saveButton.frame.minX - 98, y: bottom, width: 90, height: 36)
        deleteButton.frame = .init(x: inset, y: bottom, width: 36, height: 36)
    }
}
