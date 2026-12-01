import Foundation

struct UsageRank: Equatable {
    let id: String
    var title: String
    var copies = 0, insertions = 0
    var last: Date
    var total: Int { copies + insertions }
}

struct UsageSummary {
    let categories: [PromptCategory]
    let start: Date
    private(set) var end: Date
    private(set) var total = 0, copies = 0
    var insertions: Int { total - copies }
    var promptCount: Int { ranks.count }
    private(set) var ranks: [UsageRank] = []
    private(set) var categoryCounts: [String: Int] = [:]
    private(set) var series: [[Double]]
    private var firstInBucket: [Date?]
    private var newest: Date?
    var bucketCount: Int { firstInBucket.count }

    init(categories: [PromptCategory] = [], start: Date = Date(), end: Date = Date()) {
        self.categories = categories; self.start = start; self.end = end
        let count = Self.bucketCount(start: start, end: end)
        firstInBucket = Array(repeating: nil, count: count)
        series = Array(repeating: Array(repeating: 0, count: count), count: categories.count)
    }

    private static func bucketCount(start: Date, end: Date) -> Int {
        Int(min(30, max(2, ceil(end.timeIntervalSince(start) / 86400))))
    }

    private func bucket(for date: Date, end: Date) -> Int {
        let span = max(1, end.timeIntervalSince(start))
        let position = date.timeIntervalSince(start) / span * Double(bucketCount)
        return Int(min(Double(bucketCount - 1), max(0, position)))
    }

    // SQLite supplies (created_at, id) order. The first title at a tied latest timestamp wins.
    static func load(categories: [PromptCategory], since: Date?, end: Date,
                     read: (_ visit: (UsageRecord, Int) -> Void) throws -> Void) rethrows -> Self {
        let fallback = since ?? Calendar.current.date(byAdding: .day, value: -29, to: end)!
        var result = Self(categories: categories, start: fallback, end: end)
        var indices: [String: Int] = [:]
        try read { event, categoryIndex in
            if result.total == 0, since == nil {
                result = Self(categories: categories, start: Calendar.current.startOfDay(for: event.date), end: end)
            }
            let index = indices[event.promptID] ?? result.ranks.count
            if index == result.ranks.count { indices[event.promptID] = index }
            result.add(event, categoryIndex: categoryIndex, rankIndex: index)
        }
        result.sortRanks()
        return result
    }

    func advanced(to end: Date, since: Date?) -> Self? {
        guard total > 0, end >= self.end, Self.bucketCount(start: start, end: end) == bucketCount else { return nil }
        if since == nil, let first = firstInBucket.lazy.compactMap({ $0 }).first,
           Calendar.current.startOfDay(for: first) != start { return nil }
        // With a fixed start and a later end, only a bin's earliest event can be the first to leave it.
        for (index, date) in firstInBucket.enumerated() {
            if let date, bucket(for: date, end: end) != index { return nil }
        }
        var updated = self
        updated.end = end
        return updated
    }

    mutating func appendLatest(_ event: UsageRecord, categoryIndex: Int) -> Bool {
        guard let newest, event.date > newest else { return false }
        let index = ranks.firstIndex { $0.id == event.promptID } ?? ranks.count
        add(event, categoryIndex: categoryIndex, rankIndex: index)
        sortRanks()
        return true
    }

    private mutating func add(_ event: UsageRecord, categoryIndex: Int, rankIndex: Int) {
        let index = bucket(for: event.date, end: end)
        if firstInBucket[index] == nil { firstInBucket[index] = event.date }
        series[categoryIndex][index] += 1
        categoryCounts[event.categoryID, default: 0] += 1
        newest = event.date
        total += 1
        if rankIndex == ranks.count {
            ranks.append(UsageRank(id: event.promptID, title: event.title, last: event.date))
        } else if event.date > ranks[rankIndex].last {
            ranks[rankIndex].last = event.date
            ranks[rankIndex].title = event.title
        }
        if event.kind == .copy {
            copies += 1
            ranks[rankIndex].copies += 1
        } else {
            ranks[rankIndex].insertions += 1
        }
    }

    private mutating func sortRanks() {
        ranks.sort { $0.total == $1.total ? $0.id < $1.id : $0.total > $1.total }
    }
}
