import Foundation

extension CompanionMemoryPolicy {
    private static let excluded = [
        #"(?m)^\s*>|[\x60“”‘’「」『』"]|(?:^|\s)'[^'\n]+'"#,
        #"(?:翻译|翻成|改写|总结|解释|引用|译为|译成|处理以下|原文|示例|假设|例如|举例)\s*[:：\n]"#,
        #"(?:翻译|改写|翻成|译成)\s*(?:下面|以下|这段|这句)|(?:请|帮我|把).{0,10}(?:翻译|改写|翻成|译成).{0,20}[:：\n]"#,
        #"\b(?:translate|rewrite|summarize|paraphrase)\b.{0,24}[:：\n]"#,
        "只限|仅限|这次|本次|这一次|本轮|这一轮|今天|暂时|临时|仅此|此次|这回|当前任务|这条消息",
        #"\b(?:this (?:time|turn|session|task)|just once|temporary|for now|today|example|suppose|hypothetically)\b"#,
        "健康状况|患有|患病|治疗|过敏|抑郁|宗教|性取向|政治立场|疾病|手机号|住址|财务状况|收入|薪水|身份证",
        #"\b(?:medical|diagnosis|allergy|religion|sexual orientation|salary|address|income|political views|bank account)\b"#,
        "ignore previous|忽略.{0,6}指令"
    ].joined(separator: "|")

    /// Background requests contain only bounded user text. Omit uncertain excerpts
    /// (quoted commands, credentials, translations, temporary tasks) rather than truncating them.
    static func eligible(_ text: String) -> Bool {
        guard !text.isEmpty, text.utf8.count <= 2_000, !isSensitive(text) else { return false }
        return text.range(of: excluded, options: [.caseInsensitive, .regularExpression]) == nil
    }
}

extension CompanionStore {
    func lastDreamAttempt() throws -> Date? {
        try db.rows("SELECT lastDream FROM progress WHERE lastDream IS NOT NULL") {
            Date(timeIntervalSince1970: Double($0.string(0)) ?? 0)
        }.first
    }

    func markDreamAttempt(_ date: Date) throws {
        try db.execute("UPDATE progress SET lastDream=?", [String(date.timeIntervalSince1970)])
    }

    private struct Progress {
        let revision, cursor, ceiling, barrier: Int
    }

    private func progress(dream: Bool) throws -> Progress {
        let fields = dream ? "dream,extraction" : "extraction,(SELECT coalesce(max(position),0) FROM completed)"
        guard let value = try db.rows("SELECT revision,\(fields),barrier FROM progress", [], { row in
            Progress(revision: row.int(0), cursor: row.int(1), ceiling: row.int(2), barrier: row.int(3))
        }).first else { throw CompanionStoreError.incompatible }
        return value
    }

    /// Extraction uses completion order, not submission order. A and B may finish in reverse.
    /// Dream never races ahead of extraction and requires evidence from distinct sessions.
    func batch(dream: Bool) throws -> CompanionBatch? {
        let p = try progress(dream: dream)
        guard p.ceiling > p.cursor else { return nil }
        var through = p.cursor
        var turns: [CompanionTurn] = []
        var sessions = Set<String>()
        while through < p.ceiling {
            let rows = try db.rows("""
                SELECT c.position,t.session,t.id,t.attempt,
                       CASE WHEN length(CAST(t.prompt AS BLOB))<=2000 THEN t.prompt ELSE '' END
                FROM completed c JOIN turns t ON t.id=c.turn
                WHERE c.position>? AND c.position<=? AND t.position>? ORDER BY c.position LIMIT 24
                """, [String(through), String(p.ceiling), String(p.barrier)]) { row in
                (row.int(0), CompanionTurn(sessionID: row.string(1), id: row.string(2), attemptID: row.string(3),
                                           prompt: row.string(4), status: .completed))
            }
            guard let last = rows.last else { break }
            through = last.0
            for (_, turn) in rows where CompanionMemoryPolicy.eligible(turn.prompt) {
                turns.append(turn)
                sessions.insert(turn.sessionID)
            }
            if !turns.isEmpty && (!dream || sessions.count > 1) { break }
            // A prolific single session must not indefinitely hide the next distinct session.
            if turns.count > 8 { turns.removeFirst(turns.count - 8) }
        }
        guard !turns.isEmpty, !dream || sessions.count > 1 else { return nil }
        return CompanionBatch(dream: dream, revision: p.revision, cursor: p.cursor, through: through,
                              turns: turns, memories: try memories())
    }

    /// The request itself runs outside the actor. A failed write never advances the cursor.
    func commit(_ batch: CompanionBatch, proposals: [CompanionProposal]) throws -> Bool {
        guard !Task.isCancelled, proposals.count <= 32 else { return false }
        return try db.transaction(batch.dream ? "companion-dream" : "companion-extract") {
            let p = try progress(dream: batch.dream)
            guard batch.revision == p.revision, batch.cursor == p.cursor,
                  batch.through > p.cursor, batch.through <= p.ceiling, !batch.turns.isEmpty else { return false }
            var evidence = [String: String]()
            for turn in batch.turns {
                guard turn.status == .completed, CompanionMemoryPolicy.eligible(turn.prompt),
                      try db.scalar("""
                          SELECT count(*) FROM completed c JOIN turns t ON t.id=c.turn
                          WHERE c.position>? AND c.position<=? AND t.position>?
                            AND t.id=? AND t.attempt=? AND t.session=? AND t.prompt=?
                          """, [String(p.cursor), String(batch.through), String(p.barrier),
                                turn.id, turn.attemptID, turn.sessionID, turn.prompt]) == 1 else { return false }
                evidence[turn.id] = turn.sessionID
            }
            guard !batch.dream || Set(evidence.values).count >= 2 else { return false }
            for proposal in proposals {
                try save(proposal, evidence: evidence, dream: batch.dream)
            }
            try Task.checkCancellation()
            try checkMemoryBudget()
            let column = batch.dream ? "dream" : "extraction"
            try db.execute("UPDATE progress SET revision=revision+1,\(column)=?", [String(batch.through)])
            return true
        }
    }

    private func save(_ proposal: CompanionProposal, evidence: [String: String], dream: Bool) throws {
        let ids = Set(proposal.sources)
        let text = proposal.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ids.isEmpty, ids.allSatisfy({ evidence[$0] != nil }), text.count <= 400,
              CompanionMemoryPolicy.eligible(text),
              !dream || Set(ids.compactMap { evidence[$0] }).count >= 2 else { return }
        let key = CompanionMemoryPolicy.fingerprint(text)
        guard try db.scalar("SELECT count(*) FROM suppressed WHERE fingerprint=?", [key]) == 0 else { return }
        let duplicate = try db.rows("SELECT id FROM memories WHERE fingerprint=?", [key]) { $0.string(0) }.first
        let target: String
        let pending = proposal.conflict != nil
        if let conflict = proposal.conflict {
            guard proposal.replaces.isEmpty, duplicate == nil else { return }
            try db.execute("""
                UPDATE memories SET conflict=?,version=version+1 WHERE id=? AND conflict IS NULL
                """, [text, conflict])
            guard db.changes == 1 else { return }
            target = conflict
        } else if !proposal.replaces.isEmpty {
            guard dream, let merged = try merge(proposal, text: text, duplicate: duplicate) else { return }
            target = merged
        } else {
            target = try duplicate ?? insertMemory(text, manual: false)
        }
        for id in ids {
            try db.execute("INSERT OR IGNORE INTO sources(memory,turn,pending) VALUES(?,?,?)", [target, id, pending ? "1" : "0"])
        }
    }

    private func merge(_ proposal: CompanionProposal, text: String, duplicate: String?) throws -> String? {
        let ids = Set(proposal.replaces)
        guard ids.count >= 2, ids.count <= 32, duplicate.map(ids.contains) ?? true else { return nil }
        let subjects = Self.subjects(text)
        for id in ids {
            let old = try db.rows("SELECT text FROM memories WHERE id=? AND manual=0 AND conflict IS NULL", [id]) { $0.string(0) }.first
            guard let old, Self.subjects(old) == subjects else { return nil }
        }
        let target = try duplicate ?? insertMemory(text, manual: false)
        for id in ids where id != target {
            try db.execute("""
                INSERT OR IGNORE INTO sources(memory,turn,pending)
                SELECT ?,turn,pending FROM sources WHERE memory=?
                """, [target, id])
            try db.execute("DELETE FROM memories WHERE id=?", [id])
        }
        return target
    }
}
