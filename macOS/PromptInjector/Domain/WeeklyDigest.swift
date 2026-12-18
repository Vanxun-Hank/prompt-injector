import Foundation

struct WeeklyPeriod: Codable, Equatable {
    let id: String
    let start: Date
    let end: Date
    let timeZoneID: String

    static func previous(to now: Date, timeZone: TimeZone = .current) -> Self {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = timeZone
        let end = calendar.dateInterval(of: .weekOfYear, for: now)!.start
        let start = calendar.date(byAdding: .day, value: -7, to: end)!
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return .init(id: formatter.string(from: start), start: start, end: end, timeZoneID: timeZone.identifier)
    }

    func contains(_ date: Date) -> Bool { start <= date && date < end }

    var label: String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: timeZoneID)
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M 月 d 日"
        let first = formatter.string(from: start), last = end - 1
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = formatter.timeZone
        if calendar.isDate(start, equalTo: last, toGranularity: .month) { formatter.dateFormat = "d 日" }
        return first + "至 " + formatter.string(from: last)
    }
}

struct WeeklyCandidate: Equatable {
    let id: String
    let url: URL
    let published: Date
    let platform: String
    let title: String
    let body: String

    static func shortlist(_ posts: [Self], in period: WeeklyPeriod) -> [Self] {
        var seen = Set<String>()
        return Array(posts.filter { period.contains($0.published) }.sorted {
            $0.published == $1.published ? $0.id < $1.id : $0.published > $1.published
        }.filter { seen.insert($0.id).inserted }.prefix(32))
    }
}

struct WeeklyCard: Codable, Equatable {
    let categoryID: String
    let title: String
    let summary: String
    let action: String
    let url: URL
    let published: Date
    let platform: String
    let evidence: String
}

struct WeeklyIssue: Codable, Equatable {
    let period: WeeklyPeriod
    let cards: [WeeklyCard]
}

struct WeeklyDigestState {
    let issue: WeeklyIssue?
    let attemptedPeriod: String?
}

protocol WeeklyDigestRepository: AnyObject {
    func weeklyDigestState() throws -> WeeklyDigestState
    func claimWeeklyDigest(_ period: WeeklyPeriod) throws -> Bool
    func publishWeeklyDigest(_ issue: WeeklyIssue) throws
}

protocol WeeklyCandidateSource {
    func collect() async throws -> [WeeklyCandidate]
}

protocol WeeklySelecting {
    func checkAvailability() throws
    func selectWeeklyCards(from candidates: [WeeklyCandidate], categories: [PromptCategory], period: WeeklyPeriod) async throws -> [WeeklyCard]
}

struct WeeklyDigestRefresh {
    var source: WeeklyCandidateSource = V2EXWeeklySource()
    var selector: WeeklySelecting = OpenAIWeeklyClient()

    func update(period: WeeklyPeriod, library: PromptLibrary) async throws -> WeeklyIssue? {
        try selector.checkAvailability()
        let candidates = WeeklyCandidate.shortlist(try await source.collect(), in: period)
        let categories = try await library.weeklyCategories()
        try Task.checkCancellation()
        guard try await library.claimWeeklyDigest(period) else { return nil }
        let operation = UUID()
        DiagnosticLog.shared.write(.generationStarted, operationID: operation, fields: .init(stage: "weekly-select", rowCount: candidates.count))
        let cards: [WeeklyCard]
        do {
            cards = try await selector.selectWeeklyCards(from: candidates, categories: categories, period: period)
        } catch {
            DiagnosticLog.shared.write(.generationFailed, level: .warning, operationID: operation, fields: .init(stage: "weekly-select", systemCode: (error as NSError).code))
            throw error
        }
        DiagnosticLog.shared.write(.generationFinished, operationID: operation, fields: .init(stage: "weekly-select", rowCount: cards.count))
        try Task.checkCancellation()
        let issue = WeeklyIssue(period: period, cards: cards)
        try await library.publishWeeklyDigest(issue)
        return issue
    }
}

enum WeeklyDigestFailure: LocalizedError {
    case unreadableFeed, staleIssue, missingKey, invalidSelection, openAIQuota, openAIRateLimit, openAIHTTP(Int)

    var errorDescription: String? {
        switch self {
        case .unreadableFeed: return "无法读取 V2EX，稍后重试。"
        case .staleIssue: return "本期精选已变更。"
        case .missingKey: return "请从菜单配置 OpenAI API key。"
        case .invalidSelection: return "本期整理结果未通过验证。"
        case .openAIQuota: return "OpenAI API 额度不足，请检查对应项目的用量和账单。"
        case .openAIRateLimit: return "OpenAI API 暂时限流。"
        case .openAIHTTP(401): return "OpenAI API key 无效，请检查凭证。"
        case .openAIHTTP(let status): return "OpenAI 请求失败（HTTP \(status)）。"
        }
    }
}
