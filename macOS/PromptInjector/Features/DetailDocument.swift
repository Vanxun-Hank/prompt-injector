import AppKit

/// A read-only section owns its TextKit stack, independent of the view displaying it.
/// Detaching a stack keeps the laid-out glyphs but exposes no text while hidden.
@MainActor private final class ReadingSection {
    private final class Layout {
        let storage = NSTextStorage()
        let container = NSTextContainer(containerSize: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        init() {
            let manager = NSLayoutManager()
            manager.backgroundLayoutEnabled = false
            storage.addLayoutManager(manager)
            container.lineFragmentPadding = 0
            manager.addTextContainer(container)
        }
    }

    private let empty = Layout()
    private var content: Layout?
    let view: NSTextView
    let label: NSTextField
    init(_ title: String) {
        label = Theme.label(title, size: 12, weight: .medium, color: Theme.secondary)
        view = ReviewSession.isolated ? ReviewTextView(frame: .zero, textContainer: empty.container)
                                      : NSTextView(frame: .zero, textContainer: empty.container)
        view.setAccessibilityLabel(title)
    }

    func hide() {
        guard let content, content.container.textView != nil else { return }
        view.setSelectedRange(NSRange(location: 0, length: 0))
        content.container.textView = nil
        empty.container.textView = view
    }

    func reset() {
        hide()
        content = nil
    }

    func show(_ body: @autoclosure () -> NSAttributedString) {
        if content == nil {
            let layout = Layout()
            layout.storage.setAttributedString(body())
            content = layout
        }
        empty.container.textView = nil
        content?.container.textView = view
    }
}

/// One quiet container, separated by rules rather than a stack of individual cards.
final class DetailDocument: NSView {
    override var isFlipped: Bool { true }
    let heading = ReviewSession.textView()
    let box = NSView()
    private let sections = ["原始经验", "来源", "解释", "Prompt"].map { ReadingSection($0) }
    var promptTextView: NSTextView { sections[3].view }
    let segments = ChoiceSegments(["Prompt", "经验与来源"])
    let bodyScroll = NSScrollView()
    private let sectionHost = FlippedView()
    private var entry: PromptEntry?
    var activeTextView: NSTextView { sections.first { !$0.view.isHidden }?.view ?? promptTextView }
    private var rules: [PassiveView] = []
    private var arranging = false
    private var positions = ReadingPositions()
    // Keep only the current entry's rendered runs and most recent measured width.
    // Hidden text views remain empty and aren't exposed to assistive technology.
    private var measures = [ObjectIdentifier: (width: CGFloat, height: CGFloat)]()
    var shortError = false
    var compact = false {
        didSet { if oldValue != compact, let entry { setEntry(entry) } }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        configure(heading)
        heading.textContainer?.maximumNumberOfLines = 2
        heading.textContainer?.lineBreakMode = .byTruncatingTail
        heading.wantsLayer = true; heading.layer?.masksToBounds = true
        addSubview(heading)
        box.wantsLayer = true
        box.layer?.cornerRadius = 12
        box.layer?.backgroundColor = Theme.panel.cgColor
        box.layer?.borderWidth = 1
        box.layer?.borderColor = Theme.border.cgColor
        addSubview(box)
        bodyScroll.drawsBackground = false; bodyScroll.hasVerticalScroller = true; bodyScroll.scrollerStyle = .overlay
        bodyScroll.automaticallyAdjustsContentInsets = false; bodyScroll.documentView = sectionHost
        box.addSubview(bodyScroll); addSubview(segments)
        segments.onSelect = { [weak self] _ in
            guard let self, self.entry != nil else { return }
            let y = self.positions.switchTo(self.segments.selectedIndex, leaving: self.bodyScroll.contentView.bounds.minY)
            PageTransition.fade(self.bodyScroll, duration: 0.12)
            self.displaySegment(offset: y)
            self.window?.makeFirstResponder(self.activeTextView)
        }
        for section in sections {
            configure(section.view)
            sectionHost.addSubview(section.label)
            sectionHost.addSubview(section.view)
        }
        for _ in 0..<3 {
            let rule = PassiveView(); rule.wantsLayer = true
            rule.layer?.backgroundColor = NSColor(white: 1, alpha: 0.09).cgColor
            sectionHost.addSubview(rule); rules.append(rule)
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private func configure(_ text: NSTextView) {
        text.isEditable = false; text.isSelectable = true; text.drawsBackground = false
        text.textContainerInset = .zero
        text.textContainer?.lineFragmentPadding = 0
        text.textContainer?.widthTracksTextView = true
        text.isHorizontallyResizable = false
        text.isVerticallyResizable = false
        text.focusRingType = .none
    }
    func setEntry(_ entry: PromptEntry) {
        let changed = self.entry?.id != entry.id
        let y = changed ? 0 : bodyScroll.contentView.bounds.minY
        positions.select(entry.id)
        if changed { segments.selectedIndex = 0 }
        self.entry = entry
        sections.forEach { $0.reset() }
        measures.removeAll()
        heading.textStorage?.setAttributedString(Theme.body(entry.title, size: 18, lineHeight: 26, weight: .medium))
        heading.toolTip = entry.title
        displaySegment(offset: y)
    }
    private func displaySegment(offset: CGFloat) {
        guard let entry else { return }
        for (index, text) in [entry.originalExperience, entry.source, entry.explanation, entry.prompt].enumerated() {
            let hidden = text.isEmpty || (segments.selectedIndex == 0 ? index != 3 : index == 3)
            if hidden {
                sections[index].hide()
            } else {
                sections[index].show(body(text, size: compact ? 13 : 14, fencedCode: index == 3))
            }
            sections[index].label.isHidden = hidden || index == 3
            sections[index].view.isHidden = hidden
        }
        arrange(width: frame.width)
        bodyScroll.restoreReadingPosition(offset)
    }
    private func body(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = Theme.text, fencedCode: Bool = false) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = compact ? 22 : 24; paragraph.maximumLineHeight = paragraph.minimumLineHeight; paragraph.lineBreakMode = .byCharWrapping
        let plain: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: paragraph]
        guard fencedCode, text.contains("```") else { return NSAttributedString(string: text, attributes: plain) }
        var codeStyle = plain
        codeStyle[.font] = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        codeStyle[.backgroundColor] = NSColor(white: 1, alpha: 0.06)
        let output = NSMutableAttributedString(string: "")
        var code = false
        for line in text.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { code.toggle(); continue }
            let attributes = code ? codeStyle : plain
            output.append(NSAttributedString(string: line + "\n", attributes: attributes))
        }
        if output.length > 0 { output.deleteCharacters(in: NSRange(location: output.length - 1, length: 1)) }
        return output
    }
    @discardableResult private func position(_ text: NSTextView, x: CGFloat, y: CGFloat, width: CGFloat) -> CGFloat {
        let id = ObjectIdentifier(text)
        if let previous = measures[id], previous.width == width {
            text.frame = NSRect(x: x, y: y, width: width, height: previous.height)
            return previous.height
        }
        text.frame = NSRect(x: x, y: y, width: width, height: 20)
        text.textContainer?.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        guard let container = text.textContainer, let layout = text.layoutManager else { return 20 }
        layout.ensureLayout(for: container)
        let height = ceil(layout.usedRect(for: container).height) + 2
        measures[id] = (width, height)
        text.frame.size.height = height
        return height
    }
    func arrange(width: CGFloat, height: CGFloat? = nil) {
        guard !arranging, width > 0 else { return }
        arranging = true
        defer { arranging = false }
        let height = height ?? max(173, frame.height)
        let oldY = bodyScroll.contentView.bounds.minY
        let gap: CGFloat = compact ? 8 : 12
        let titleHeight = min(52, max(26, position(heading, x: 0, y: 0, width: width)))
        heading.frame.size.height = titleHeight
        let tabsY = titleHeight + gap
        segments.frame = NSRect(x: 0, y: tabsY, width: min(280, width), height: 34)
        let boxY = segments.frame.maxY + gap
        box.frame = NSRect(x: 0, y: boxY, width: width, height: max(40, height - boxY))
        let inset: CGFloat = shortError ? 8 : compact && titleHeight > 32 ? 12 : 16
        bodyScroll.frame = NSRect(x: 16, y: inset, width: max(40, width - 32), height: max(20, box.bounds.height - 2 * inset))
        var y: CGFloat = 0
        var ruleIndex = 0
        let visible = sections.filter { !$0.view.isHidden }
        for (index, section) in visible.enumerated() {
            let textWidth = bodyScroll.contentSize.width
            if !section.label.isHidden { section.label.frame = NSRect(x: 0, y: y, width: textWidth, height: 16); y += 24 }
            y += position(section.view, x: 0, y: y, width: textWidth)
            y += 12
            if index < visible.count - 1 {
                rules[ruleIndex].isHidden = false
                rules[ruleIndex].frame = NSRect(x: 0, y: y, width: textWidth, height: 1)
                ruleIndex += 1; y += 13
            }
        }
        rules.dropFirst(ruleIndex).forEach { $0.isHidden = true }
        sectionHost.setFrameSize(NSSize(width: bodyScroll.contentSize.width, height: y))
        setFrameSize(NSSize(width: width, height: height))
        if oldY > 0 { bodyScroll.restoreReadingPosition(oldY) }
    }
}
