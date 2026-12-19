import Foundation

extension CompanionStore {
    /// Compaction changes only the request projection. The timeline always reads raw turns.
    func context(for turn: CompanionTurn, budget: Int) throws -> CompanionContext {
        guard turn.prompt.utf8.count <= budget else { throw CompanionStoreError.tooLong }
        let info = try db.rows("""
            SELECT coalesce(s.boundary,''),s.summary,coalesce(b.position,0)
            FROM sessions s LEFT JOIN turns b ON s.boundary=b.id AND b.session=s.id
            JOIN turns t ON t.session=s.id
            WHERE s.id=? AND t.id=? AND t.attempt=? AND t.prompt=? AND t.status='streaming'
            """, [turn.sessionID, turn.id, turn.attemptID, turn.prompt]) { ($0.string(0), $0.string(1), $0.int(2)) }.first
        guard let (boundary, summary, start) = info, boundary.isEmpty || start != 0 else { throw CompanionStoreError.changed }
        let args = [turn.sessionID, String(start)]
        let total = try db.scalar("""
            SELECT coalesce(sum(length(CAST(prompt AS BLOB))+length(CAST(answer AS BLOB))),0)
            FROM turns WHERE session=? AND position>? AND status='completed'
            """, args)
        let available = budget - turn.prompt.utf8.count
        let needsSummary = total + summary.utf8.count > available
        let capacity = budget - summary.utf8.count
        guard capacity >= 0 else { throw CompanionStoreError.tooLong }
        // A very long backlog can require more than one bounded summarization call.
        // Keep roughly half the incoming budget for recent verbatim turns where possible.
        var turns = [CompanionTurn]()
        var size = 0
        let target = needsSummary ? max(1, total - available / 2) : total
        if total > 0 {
            let range = try db.rows("""
                SELECT position,length(CAST(prompt AS BLOB))+length(CAST(answer AS BLOB))
                FROM turns WHERE session=? AND position>? AND status='completed' ORDER BY position
                """, args) { ($0.int(0), $0.int(1)) }
            var end = start
            for (position, bytes) in range {
                guard size + bytes <= capacity else { break }
                size += bytes
                end = position
                if size >= target { break }
            }
            guard end > start else { throw CompanionStoreError.tooLong }
            turns = try completedTurns(session: turn.sessionID, after: start, through: end)
        }
        if needsSummary {
            guard !turns.isEmpty else { throw CompanionStoreError.tooLong }
            let job = CompanionCompaction(sessionID: turn.sessionID, boundary: boundary.isEmpty ? nil : boundary,
                                          previous: summary, turns: turns, attemptID: turn.attemptID)
            return .init(job: job)
        }
        let followsUp = ["继续", "再来", "上一个", "上文", "刚才", "continue", "same as before"]
            .contains(where: turn.prompt.lowercased().hasPrefix)
        let query = followsUp ? turn.prompt + "\n" + (turns.last?.prompt ?? "") : turn.prompt
        return .init(summary: summary, history: turns, memories: try preferences(for: query))
    }

    // Keep broad defaults. Narrow common conditional preferences to their subject matter.
    static func subjects(_ text: String) -> Set<Int> {
        let scopes = [
            ["论文", "文献", "学术", "paper", "academic", "journal", "abstract"],
            ["代码", "编程", "写程序", "code", "programming", "swift", "python"],
            ["邮件", "电邮", "email", "e-mail"],
            ["菜单", "menu"]
        ]
        let content = text.lowercased()
        return Set(scopes.indices.filter { scopes[$0].contains(where: content.contains) })
    }

    private func preferences(for query: String) throws -> [CompanionMemory] {
        let translation = ["翻译", "译文", "翻成", "translate", "translation"]
        let current = Self.subjects(query)
        let translating = translation.contains(where: query.lowercased().contains)
        var available = 12_000
        return try memories().compactMap { memory in
            let content = memory.text.lowercased()
            let topics = Self.subjects(content)
            guard topics.isEmpty || !topics.isDisjoint(with: current),
                  translating || !translation.contains(where: content.contains),
                  memory.text.utf8.count <= available else { return nil }
            available -= memory.text.utf8.count
            return CompanionMemory(id: memory.id, text: memory.text, version: memory.version)
        }
    }

    private func completedTurns(session: String, after: Int, through: Int) throws -> [CompanionTurn] {
        try db.rows("""
            SELECT \(Self.turnColumns) FROM turns t
            WHERE session=? AND position>? AND position<=? AND status='completed' ORDER BY position
            """, [session, String(after), String(through)], Self.decode)
    }

    func compact(_ job: CompanionCompaction, summary: String) throws -> Bool {
        let text = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let last = job.turns.last, !job.attemptID.isEmpty,
              !Task.isCancelled else { return false }
        return try db.transaction("companion-summary") {
            let start = try db.scalar("SELECT position FROM turns WHERE id=? AND session=?", [job.boundary ?? "", job.sessionID])
            let end = try db.scalar("SELECT position FROM turns WHERE id=? AND session=?", [last.id, job.sessionID])
            guard end > start, try completedTurns(session: job.sessionID, after: start, through: end) == job.turns,
                  !Task.isCancelled else { return false }
            try db.execute("""
                UPDATE sessions SET summary=?,boundary=?
                WHERE id=? AND coalesce(boundary,'')=? AND summary=?
                  AND EXISTS(SELECT 1 FROM turns WHERE attempt=? AND session=sessions.id AND status='streaming')
                """, [text, last.id, job.sessionID, job.boundary ?? "", job.previous, job.attemptID])
            return db.changes == 1
        }
    }
}
