import AppKit

/// One quiet container, separated by rules rather than a stack of individual cards.
final class DetailDocument: NSView {
    override var isFlipped: Bool { true }
    let heading = ReviewSession.textView()
    let box = NSView()
    let promptTextView = ReviewSession.textView()
    let segments = ChoiceSegments(["Prompt", "经验与来源"])
    let bodyScroll = NSScrollView()
    private let sectionHost = FlippedView()
    private var entry: PromptEntry?
    var activeTextView: NSTextView { sections.first { !$0.1.isHidden }?.1 ?? promptTextView }
    private var sections: [(NSTextField, NSTextView)] = []
    private var rules: [PassiveView] = []
    private var arranging = false
    private var positions = ReadingPositions()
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
            guard let self, let entry = self.entry else { return }
            let y = self.positions.switchTo(self.segments.selectedIndex, leaving: self.bodyScroll.contentView.bounds.minY)
            PageTransition.fade(self.bodyScroll, duration: 0.12)
            self.setEntry(entry)
            self.bodyScroll.restoreReadingPosition(y)
            self.window?.makeFirstResponder(self.activeTextView)
        }
        for name in ["原始经验", "来源", "解释", "Prompt"] {
            let label = Theme.label(name, size: 12, weight: .medium, color: Theme.secondary)
            let text = name == "Prompt" ? promptTextView : ReviewSession.textView()
            configure(text)
            text.setAccessibilityLabel(name)
            sectionHost.addSubview(label); sectionHost.addSubview(text)
            sections.append((label, text))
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
        heading.textStorage?.setAttributedString(Theme.body(entry.title, size: 18, lineHeight: 26, weight: .medium))
        heading.toolTip = entry.title
        for (index, text) in [entry.originalExperience, entry.source, entry.explanation, entry.prompt].enumerated() {
            let hidden = text.isEmpty || (segments.selectedIndex == 0 ? index != 3 : index == 3)
            let view = sections[index].1
            if hidden {
                if !view.string.isEmpty { view.string = "" }
            } else {
                view.textStorage?.setAttributedString(body(text, size: compact ? 13 : 14, fencedCode: index == 3))
            }
            sections[index].0.isHidden = hidden || index == 3
            sections[index].1.isHidden = hidden
        }
        arrange(width: frame.width)
        bodyScroll.restoreReadingPosition(y)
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
        text.frame = NSRect(x: x, y: y, width: width, height: 20)
        text.textContainer?.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        if let container = text.textContainer { text.layoutManager?.ensureLayout(for: container) }
        let height = ceil(text.layoutManager?.usedRect(for: text.textContainer!).height ?? 20) + 2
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
        let visible = sections.filter { !$0.1.isHidden }
        for (index, section) in visible.enumerated() {
            let textWidth = bodyScroll.contentSize.width
            if !section.0.isHidden { section.0.frame = NSRect(x: 0, y: y, width: textWidth, height: 16); y += 24 }
            y += position(section.1, x: 0, y: y, width: textWidth)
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
