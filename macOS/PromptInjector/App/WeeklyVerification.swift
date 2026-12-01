import Foundation

struct StaticWeeklySource: WeeklyCandidateSource {
    let posts: [WeeklyCandidate]
    func collect() async throws -> [WeeklyCandidate] { posts }
}

enum WeeklyFixture {
    static func issue(period: WeeklyPeriod, count: Int) -> WeeklyIssue {
        let values = [
            ("requirements", "先写验收条件，再让 Agent 动手", "用可复现的例子描述完成后的行为，减少 Agent 在实现时猜需求。", "挑一个真实输入，先写出预期输出。"),
            ("debugging", "把失败重现步骤留给下一轮", "遇到偶发失败时，把最小重现、日志和关键环境记在同一处。", "先留一条能稳定失败的命令。"),
            ("review", "工具权限从最小范围开始", "按这次任务需要开放读写范围，检查工具实际执行了哪些操作。", "从只读权限开始，按任务逐项增加。")
        ]
        let days = [2, 4, 5]
        return .init(period: period, cards: values.prefix(count).enumerated().map { index, row in
            .init(categoryID: row.0, title: row.1, summary: row.2, action: row.3,
                  url: URL(string: "https://www.v2ex.com/t/\(index + 1)")!,
                  published: period.start + Double(days[index]) * 86_400, platform: "V2EX", evidence: row.3)
        })
    }
}
