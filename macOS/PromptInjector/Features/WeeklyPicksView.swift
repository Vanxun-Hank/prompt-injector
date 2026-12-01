import AppKit

@MainActor final class WeeklyPicksView: FlippedView {
    private let title = Theme.label("每周精选", size: 24, weight: .medium)
    private let date = Theme.label(size: 13, color: Theme.secondary)
    let section = Theme.label("本周重点", size: 14, weight: .medium)
    let status = Theme.label(size: 13, color: Theme.secondary)
    let previous = ActionButton(title: "", symbol: nil, target: nil, action: nil)
    let next = ActionButton(title: "", symbol: nil, target: nil, action: nil)
    let scroll = NSScrollView()
    private let document = FlippedView()
    private(set) var cardViews: [WeeklyPickCardView] = []
    private(set) var issue: WeeklyIssue?
    private var categories: [PromptCategory] = []
    var openSource: (URL) -> Void = { NSWorkspace.shared.open($0) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        [title, date, section, status, scroll, previous, next].forEach(addSubview)
        scroll.drawsBackground = false; scroll.borderType = .noBorder
        scroll.hasHorizontalScroller = false; scroll.hasVerticalScroller = false
        scroll.verticalScrollElasticity = .none; scroll.documentView = document
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(updateArrows), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        for (button, asset, name) in [(previous, "WeeklyPrevious", "上一张"), (next, "WeeklyNext", "下一张")] {
            button.image = DesignAssets.image(asset); button.imagePosition = .imageOnly
            button.outlined = true; button.toolTip = name; button.setAccessibilityLabel(name)
        }
        previous.onPress = { [weak self] in self?.move(toEnd: false) }
        next.onPress = { [weak self] in self?.move(toEnd: true) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { NotificationCenter.default.removeObserver(self) }

    func display(_ issue: WeeklyIssue?, categories: [PromptCategory]) {
        guard self.issue != issue || self.categories != categories else { return }
        self.issue = issue; self.categories = categories
        date.stringValue = issue?.period.label ?? ""
        cardViews.forEach { $0.removeFromSuperview() }
        cardViews = []
        if let issue {
            cardViews = issue.cards.map { card in
                WeeklyPickCardView(card, categories: categories, timeZoneID: issue.period.timeZoneID) { [weak self] in self?.openSource($0) }
            }
        }
        cardViews.forEach(document.addSubview)
        scroll.contentView.scroll(to: .zero)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let width = bounds.width, count = cardViews.count, gap: CGFloat = 16
        let progress = scrollOffset / max(1, endOffset)
        let layoutY: CGFloat = width >= 1_000 ? 178 : 158
        let cardWidth = count == 1 ? min(width, 640 + 56 * min(1, max(0, (width - 820) / 340))) : max(0, (width - gap) / 2)
        let leading = count == 1 ? (width - cardWidth) / 2 : 0
        let height = cardViews.map { $0.height(for: cardWidth) }.max() ?? 366
        Theme.placeLine(title, in: NSRect(x: 0, y: 35, width: width, height: 38))
        Theme.placeLine(date, in: NSRect(x: 0, y: 78, width: width, height: 22))
        Theme.placeLine(section, in: NSRect(x: leading, y: layoutY - 39, width: max(0, width - leading), height: 22))
        section.isHidden = count == 0
        let statusY = count == 0 ? layoutY : layoutY + height + 16
        Theme.placeLine(status, in: NSRect(x: leading, y: statusY, width: max(0, width - leading), height: 24))
        previous.frame = NSRect(x: width - 88, y: layoutY - 52, width: 40, height: 40)
        next.frame = NSRect(x: width - 40, y: layoutY - 52, width: 40, height: 40)
        let viewportChanged = scroll.frame.width != width
        scroll.frame = NSRect(x: 0, y: layoutY, width: width, height: height)
        let contentWidth = max(width, CGFloat(count) * cardWidth + CGFloat(max(0, count - 1)) * gap)
        document.frame = NSRect(x: 0, y: 0, width: contentWidth, height: height)
        for (index, card) in cardViews.enumerated() {
            card.frame = NSRect(x: leading + CGFloat(index) * (cardWidth + gap), y: 0, width: cardWidth, height: height)
        }
        let hasOverflow = count == 3
        scroll.isHidden = count == 0
        scroll.horizontalScrollElasticity = hasOverflow ? .automatic : .none
        previous.isHidden = !hasOverflow; next.isHidden = !hasOverflow
        if viewportChanged {
            scroll.contentView.scroll(to: NSPoint(x: progress * endOffset, y: 0))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        updateArrows()
    }

    var scrollOffset: CGFloat { scroll.contentView.bounds.minX }
    var endOffset: CGFloat { max(0, document.frame.width - scroll.contentSize.width) }

    func move(toEnd: Bool, animated: Bool = true) {
        guard cardViews.count == 3 else { return }
        let clip = scroll.contentView
        let point = NSPoint(x: toEnd ? endOffset : 0, y: 0)
        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { animation in
                animation.duration = 0.28
                animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.8, 0.32, 1)
                clip.animator().setBoundsOrigin(point)
            }
        } else {
            clip.scroll(to: point)
            scroll.reflectScrolledClipView(clip)
        }
        updateArrows()
    }

    @objc private func updateArrows() {
        previous.isEnabled = scrollOffset > 0.5
        next.isEnabled = scrollOffset < endOffset - 0.5
    }
}

@MainActor final class WeeklyPickCardView: SurfaceView {
    let card: WeeklyCard
    private let dot: CategoryDot
    private let category: NSTextField
    private let title: NSTextField
    private let summary: NSTextField
    private let step = SurfaceView(color: Theme.band, radius: 10, border: nil)
    private let stepLabel = Theme.label("可以试试", size: 12, weight: .medium, color: Theme.secondary)
    private let action: NSTextField
    let source: ActionButton

    init(_ card: WeeklyCard, categories: [PromptCategory], timeZoneID: String, openSource: @escaping (URL) -> Void) {
        self.card = card
        let color = Theme.categoryColor(card.categoryID, in: categories)
        dot = CategoryDot(category: card.categoryID, categories: categories)
        category = Theme.label(Theme.categoryName(card.categoryID, in: categories), size: 14, weight: .medium, color: color)
        title = Self.wrapping(card.title, size: 22, weight: .medium, color: Theme.text)
        summary = Self.wrapping(card.summary, size: 15, color: Theme.secondary)
        action = Self.wrapping(card.action, size: 15, color: Theme.text)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = TimeZone(identifier: timeZoneID)
        formatter.dateFormat = "M 月 d 日"
        let sourceTitle = card.platform + " · " + formatter.string(from: card.published)
        source = ActionButton(title: sourceTitle, symbol: nil, target: nil, action: nil)
        super.init(color: Theme.shell, radius: 14)
        [dot, category, title, summary, step, source].forEach(addSubview)
        [stepLabel, action].forEach(step.addSubview)
        source.image = DesignAssets.image("WeeklyExternal"); source.imagePosition = .imageLeading
        source.font = .systemFont(ofSize: 13)
        source.ink = Theme.secondary; source.toolTip = card.url.absoluteString
        source.setAccessibilityLabel("打开原帖 · " + sourceTitle)
        source.onPress = { openSource(card.url) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func wrapping(_ value: String, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor) -> NSTextField {
        let field = Theme.label(value, size: size, weight: weight, color: color)
        field.cell?.wraps = true
        field.lineBreakMode = .byCharWrapping
        field.maximumNumberOfLines = 0
        return field
    }

    private func textHeight(_ field: NSTextField, width: CGFloat) -> CGFloat {
        ceil(field.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: max(1, width), height: 1_000)).height ?? 0)
    }

    private func metrics(_ width: CGFloat) -> (title: CGFloat, summaryY: CGFloat, summary: CGFloat, stepY: CGFloat, step: CGFloat, action: CGFloat) {
        let titleHeight = textHeight(title, width: width - 56)
        let summaryY = max(113, 68 + titleHeight + 12)
        let summaryHeight = textHeight(summary, width: min(346, width - 56))
        let stepY = max(203, summaryY + summaryHeight + 20)
        let actionHeight = textHeight(action, width: width - 88)
        return (titleHeight, summaryY, summaryHeight, stepY, max(96, 54 + actionHeight), actionHeight)
    }

    func height(for width: CGFloat) -> CGFloat {
        let m = metrics(width)
        return max(366, m.stepY + m.step + 67)
    }

    override func layout() {
        super.layout()
        let width = bounds.width, inner = max(0, width - 56), m = metrics(width)
        dot.frame = NSRect(x: 28, y: 36, width: 7, height: 7)
        Theme.placeLine(category, in: NSRect(x: 43, y: 29, width: max(0, width - 71), height: 21))
        title.frame = NSRect(x: 28, y: 68, width: inner, height: m.title)
        summary.frame = NSRect(x: 28, y: m.summaryY, width: min(346, inner), height: m.summary)
        step.frame = NSRect(x: 28, y: m.stepY, width: inner, height: m.step)
        Theme.placeLine(stepLabel, in: NSRect(x: 16, y: 16, width: max(0, inner - 32), height: 20))
        action.frame = NSRect(x: 16, y: 42, width: max(0, inner - 32), height: m.action)
        source.frame = NSRect(x: 20, y: bounds.height - 55, width: source.fittingSize.width + 12, height: 34)
    }
}
