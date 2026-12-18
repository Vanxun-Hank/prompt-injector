import AppKit

final class UsageChart: FlippedView {
    var summary = UsageSummary() { didSet { needsDisplay = true } }
    var categories: [PromptCategory] { summary.categories }
    var legendRows: Int { max(1, (categories.count + 3) / 4) }
    override func draw(_ dirtyRect: NSRect) {
        let left: CGFloat = 36, right = bounds.width - 6, top: CGFloat = 20, baseline: CGFloat = 148
        let start = summary.start, span = max(1, summary.end.timeIntervalSince(start))
        let series = summary.series, buckets = summary.bucketCount
        let peak = max(4, (0..<buckets).map { i in series.reduce(0) { $0 + $1[i] } }.max() ?? 4)
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: Theme.tertiary]
        for i in 0...3 {
            let y = baseline - CGFloat(i) / 3 * (baseline - top)
            Theme.border.setStroke(); let line = NSBezierPath(); line.move(to: NSPoint(x: left, y: y)); line.line(to: NSPoint(x: right, y: y)); line.lineWidth = 1; line.stroke()
            Theme.drawLine(String(Int(peak * Double(i) / 3)), font: .systemFont(ofSize: 10), color: Theme.tertiary, in: NSRect(x: 0, y: y - 10, width: 28, height: 20))
        }
        func points(_ values: [Double]) -> [NSPoint] { values.enumerated().map { NSPoint(x: left + CGFloat($0.offset) / CGFloat(max(1, buckets - 1)) * (right - left), y: baseline - CGFloat($0.element / peak) * (baseline - top)) } }
        func append(_ values: [NSPoint], to path: NSBezierPath, move: Bool) {
            guard let first = values.first else { return }; if move { path.move(to: first) } else { path.line(to: first) }
            for i in 1..<values.count {
                let a = values[i-1], b = values[i], middle = (a.x + b.x) / 2
                path.curve(to: b, controlPoint1: NSPoint(x: middle, y: a.y), controlPoint2: NSPoint(x: middle, y: b.y))
            }
        }
        var accumulated = Array(repeating: 0.0, count: buckets)
        for (i, category) in categories.enumerated() {
            let lower = points(accumulated)
            for j in 0..<buckets { accumulated[j] += series[i][j] }
            let upper = points(accumulated), area = NSBezierPath()
            append(upper, to: area, move: true); append(Array(lower.reversed()), to: area, move: false); area.close()
            Theme.categoryColor(category.id, in: categories).withAlphaComponent(0.58).setFill(); area.fill()
            let line = NSBezierPath(); append(upper, to: line, move: true)
            Theme.categoryColor(category.id, in: categories).withAlphaComponent(0.85).setStroke(); line.lineWidth = 1.2; line.stroke()
        }
        let formatter = DateFormatter(); formatter.dateFormat = span <= 86400 ? "HH:mm" : "MM.dd"
        for i in 0...5 {
            let date = start.addingTimeInterval(span * Double(i) / 5)
            let value = formatter.string(from: date) as NSString
            let x = left + CGFloat(i) / 5 * (right - left)
            value.draw(at: NSPoint(x: min(right - 28, x), y: 160), withAttributes: attrs)
        }
        let counts = summary.categoryCounts
        for (i, category) in categories.enumerated() {
            let x = left + CGFloat(i % 4) * (right - left) / 4
            let y = CGFloat(i / 4) * 26
            DesignAssets.categoryDot(category.id, in: categories).draw(in: NSRect(x: x - 10, y: 184 + y, width: 27, height: 27), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            Theme.drawLine("\(category.name) · \(counts[category.id] ?? 0)", font: .systemFont(ofSize: 10), color: Theme.tertiary, in: NSRect(x: x + 12, y: 187.5 + y, width: (right - left) / 4 - 16, height: 20))
        }
        if summary.total == 0 {
            let empty = "暂无使用记录" as NSString
            empty.draw(at: NSPoint(x: max(left, (bounds.width - empty.size(withAttributes: attrs).width) / 2), y: 82), withAttributes: attrs)
        }
    }
}

final class CategoryDistribution: FlippedView {
    var categories: [PromptCategory] { summary.categories }
    var summary = UsageSummary() { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        for (i, category) in categories.enumerated() {
            let y = CGFloat(i) * 48
            DesignAssets.categoryDot(category.id, in: categories).draw(in: NSRect(x: -10, y: y - 3, width: 27, height: 27), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            let count = summary.categoryCounts[category.id] ?? 0
            Theme.drawLine(category.name, font: .systemFont(ofSize: 12), color: Theme.text, in: NSRect(x: 15, y: y, width: 90, height: 21))
            let value = String(format: "%d 次 · %.1f%%", count, Double(count) / Double(max(1, summary.total)) * 100)
            Theme.drawLine(value, font: .systemFont(ofSize: 11), color: Theme.secondary, in: NSRect(x: 100, y: y, width: bounds.width - 100, height: 21), alignment: .right)
            Theme.border.setFill(); NSBezierPath(roundedRect: NSRect(x: 0, y: y + 29, width: bounds.width, height: 4), xRadius: 2, yRadius: 2).fill()
            Theme.categoryColor(category.id, in: categories).setFill(); NSBezierPath(roundedRect: NSRect(x: 0, y: y + 29, width: bounds.width * CGFloat(count) / CGFloat(max(1, summary.total)), height: 4), xRadius: 2, yRadius: 2).fill()
        }
    }
}

final class UsageTableCell: NSTableCellView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        let field = Theme.label(size: 12); textField = field; addSubview(field)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layout() {
        super.layout()
        if let textField { Theme.placeLine(textField, in: bounds) }
    }
}

@MainActor final class UsageDashboard: FlippedView, NSTableViewDataSource, NSTableViewDelegate {
    private let library: PromptLibrary
    private let scroll = NSScrollView(), doc = FlippedView()
    private let heading = Theme.label("使用统计", size: 26, weight: .medium), dateLabel = Theme.label(size: 12, color: Theme.secondary)
    let range = ChoiceSegments(["7 天", "30 天", "90 天", "全部"])
    private var cards: [(SurfaceView, NSTextField, NSTextField, NSTextField)] = []
    private let trend = SurfaceView(), ranksPanel = SurfaceView(), distributionPanel = SurfaceView()
    private let trendLabel = Theme.label("使用趋势", size: 16, weight: .medium), chart = UsageChart()
    private let trendUnit = Theme.label("按分类 · 次", size: 11, color: Theme.secondary)
    private let ranksLabel = Theme.label("Prompt 使用排行", size: 16, weight: .medium)
    private let rankCount = Theme.label(size: 11, color: Theme.tertiary)
    private let distributionLabel = Theme.label("分类分布", size: 16, weight: .medium)
    private let distribution = CategoryDistribution()
    let table = NSTableView(), tableScroll = NSScrollView()
    private let footer = Theme.label(size: 11, color: Theme.tertiary)
    private var ranks: [UsageRank] { currentSummary.ranks }
    private var generation = 0
    private let lastUsedDate: DateFormatter = {
        let format = DateFormatter()
        format.locale = .autoupdatingCurrent
        format.timeZone = .autoupdatingCurrent
        format.dateFormat = "M月d日"
        return format
    }()
    private(set) var currentSummary = UsageSummary()
    var category: String? { didSet { reload() } }
    init(library: PromptLibrary) {
        self.library = library; super.init(frame: .zero)
        addSubview(scroll); scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.scrollerStyle = .overlay; scroll.documentView = doc
        scroll.automaticallyAdjustsContentInsets = false
        [heading, dateLabel, range, trend, ranksPanel, distributionPanel, footer].forEach(doc.addSubview)
        range.selectedIndex = 1; range.onSelect = { [weak self] _ in self?.reload() }
        for label in ["使用次数", "成功插入", "成功复制", "已使用 Prompt"] {
            let card = SurfaceView(), name = Theme.label(label, size: 12, color: Theme.secondary), value = Theme.label("0", size: 34, weight: .semibold), hint = Theme.label(size: 11, color: Theme.tertiary)
            doc.addSubview(card); [name, value, hint].forEach(card.addSubview); cards.append((card, name, value, hint))
        }
        [trendLabel, trendUnit, chart].forEach(trend.addSubview)
        [ranksLabel, rankCount, tableScroll].forEach(ranksPanel.addSubview)
        [distributionLabel, distribution].forEach(distributionPanel.addSubview)
        for (id, label, width) in [("title", "Prompt", CGFloat(390)), ("total", "使用", 65), ("insert", "插入", 65), ("copy", "复制", 65), ("last", "最近使用", 100)] {
            let col = NSTableColumn(identifier: .init(id)); col.title = label; col.width = width; table.addTableColumn(col)
        }
        table.rowHeight = 38; table.backgroundColor = .clear; table.style = .plain; table.dataSource = self; table.delegate = self; table.focusRingType = .none
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.intercellSpacing = .zero
        tableScroll.drawsBackground = false; tableScroll.hasVerticalScroller = true; tableScroll.scrollerStyle = .overlay; tableScroll.documentView = table
        reload()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func reload() {
        generation += 1; let token = generation, now = Date(), selectedCategory = category
        let days = [7, 30, 90, 0][range.selectedIndex]
        let start = days == 0 ? nil : Calendar.current.date(byAdding: .day, value: 1 - days, to: Calendar.current.startOfDay(for: now))
        library.usage(since: start, category: selectedCategory, end: now) { [weak self] result in
            guard let self, self.generation == token else { return }
            switch result {
            case .failure(let error): self.footer.stringValue = error.localizedDescription; self.needsLayout = true
            case .success(let summary):
                let categoriesChanged = self.currentSummary.categories.count != summary.categories.count
                let wasFooterEmpty = self.footer.stringValue.isEmpty
                let previousRanks = self.ranks
                self.currentSummary = summary
                if previousRanks.count != self.ranks.count {
                    self.table.reloadData()
                } else if previousRanks != self.ranks {
                    let changed = IndexSet(self.ranks.indices.filter { previousRanks[$0] != self.ranks[$0] })
                    self.table.reloadData(forRowIndexes: changed, columnIndexes: IndexSet(self.table.tableColumns.indices))
                }
                self.distribution.summary = summary
                let from = summary.start
                self.chart.summary = summary
                let f = DateFormatter(); f.dateFormat = "yyyy.MM.dd"
                self.dateLabel.stringValue = f.string(from: from) + " — " + f.string(from: now)
                self.heading.stringValue = selectedCategory.map { "使用统计 · " + Theme.categoryName($0, in: self.chart.categories) } ?? "使用统计"
                for (i, count) in [summary.total, summary.insertions, summary.copies, summary.promptCount].enumerated() { self.cards[i].2.stringValue = String(count) }
                let dayCount = max(1, Calendar.current.dateComponents([.day], from: from, to: now).day! + 1)
                self.cards[0].3.stringValue = String(format: "日均 %.1f 次", Double(summary.total) / Double(dayCount))
                self.cards[1].3.stringValue = String(format: "%.1f%%", Double(summary.insertions) / Double(max(1, summary.total)) * 100)
                self.cards[2].3.stringValue = String(format: "%.1f%%", Double(summary.copies) / Double(max(1, summary.total)) * 100)
                self.cards[3].3.stringValue = ""
                self.rankCount.stringValue = "共 \(self.ranks.count) 条"
                self.footer.stringValue = self.library.lastUsageRecordingFailed
                    ? "复制／插入已完成，但使用记录未保存。"
                    : ""
                if categoriesChanged || wasFooterEmpty != self.footer.stringValue.isEmpty { self.needsLayout = true }
            }
        }
    }
    func numberOfRows(in tableView: NSTableView) -> Int { ranks.count }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { PromptRow() }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard ranks.indices.contains(row) else { return nil }
        let id = NSUserInterfaceItemIdentifier("usage-value")
        let cell = tableView.makeView(withIdentifier: id, owner: self) as? UsageTableCell ?? UsageTableCell()
        cell.identifier = id
        let rank = ranks[row], field = cell.textField!
        switch tableColumn?.identifier.rawValue {
        case "total": field.stringValue = String(rank.total)
        case "insert": field.stringValue = String(rank.insertions)
        case "copy": field.stringValue = String(rank.copies)
        case "last": field.stringValue = lastUsedDate.string(from: rank.last)
        default: field.stringValue = "\(row + 1)  " + rank.title
        }
        cell.toolTip = rank.title; return cell
    }
    override func layout() {
        super.layout(); scroll.frame = bounds; let width = scroll.contentSize.width, main = width - 64
        let extraLegend = CGFloat(max(0, chart.legendRows - 1)) * 26
        let distributionHeight = max(240, CGFloat(distribution.categories.count) * 48)
        let panelHeight = max(368, distributionHeight + 104)
        doc.frame = NSRect(x: 0, y: 0, width: width, height: max(580 + extraLegend + panelHeight + 72, bounds.height))
        heading.frame = NSRect(x: 32, y: 32, width: main - 312, height: 36); dateLabel.frame = NSRect(x: 32, y: 70, width: main, height: 18)
        range.frame = NSRect(x: width - 328, y: 32, width: 296, height: 40)
        let cardWidth = (main - 48) / 4
        for (i, card) in cards.enumerated() {
            card.0.frame = NSRect(x: 32 + CGFloat(i) * (cardWidth + 16), y: 112, width: cardWidth, height: 128)
            card.1.frame = NSRect(x: 20, y: 20, width: cardWidth - 40, height: 20)
            card.2.frame = NSRect(x: 20, y: 48, width: cardWidth - 40, height: 42); card.3.frame = NSRect(x: 20, y: 94, width: cardWidth - 40, height: 18)
        }
        trend.frame = NSRect(x: 32, y: 260, width: main, height: 300 + extraLegend)
        trendLabel.frame = NSRect(x: 24, y: 24, width: 250, height: 24); trendUnit.frame = NSRect(x: main - 124, y: 28, width: 100, height: 18)
        chart.frame = NSRect(x: 24, y: 64, width: main - 48, height: 216 + extraLegend)
        let dw = min(360, max(260, main * 0.31)), rw = main - dw - 20
        ranksPanel.frame = NSRect(x: 32, y: 580 + extraLegend, width: rw, height: panelHeight); distributionPanel.frame = NSRect(x: 52 + rw, y: 580 + extraLegend, width: dw, height: panelHeight)
        ranksLabel.frame = NSRect(x: 16, y: 20, width: rw - 90, height: 24); rankCount.frame = NSRect(x: rw - 70, y: 24, width: 54, height: 18)
        tableScroll.frame = NSRect(x: 16, y: 60, width: rw - 32, height: 292)
        for (column, columnWidth) in zip(table.tableColumns, [max(120, rw - 328), 65, 65, 65, 100]) { column.width = columnWidth }
        distributionLabel.frame = NSRect(x: 24, y: 24, width: dw - 48, height: 24)
        distribution.frame = NSRect(x: 24, y: 76, width: dw - 48, height: distributionHeight); footer.frame = NSRect(x: 32, y: 600 + extraLegend + panelHeight, width: main, height: 20)
    }
}
