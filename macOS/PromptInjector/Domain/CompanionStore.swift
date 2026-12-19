import Foundation

enum CompanionStoreError: LocalizedError {
    case incompatible, changed, busy, empty, tooLong, invalidMemory, duplicate, memoryFull, sensitive
    var errorDescription: String? {
        switch self {
        case .incompatible: return "无法识别此对话资料库，请检查文件或使用较新的应用版本。"
        case .changed: return "内容已变化，请重新打开后再试。"
        case .busy: return "请等待当前回答结束，或先停止生成。"
        case .empty: return "请输入要发送的文字。"
        case .tooLong: return "这轮文字超出上下文容量，请缩短后重试或新建对话。"
        case .invalidMemory: return "请输入 1 到 4000 个字符的记忆。"
        case .duplicate: return "已保存相同的记忆。"
        case .memoryFull: return "记忆空间已满，请精简已保存的内容。"
        case .sensitive: return "内容可能包含敏感信息，请移除后再保存。"
        }
    }
}

/// All reads, including the snapshot used to resume a stream, are serialized with writes.
/// Only explicit open/new/send operations affect the most recently used session.
actor CompanionStore {
    let db: CompanionSQLite

    init(url: URL, log: DiagnosticLog? = nil) throws {
        do {
            let connection = try CompanionSQLite(url: url, log: log)
            try connection.transaction("companion-open") {
                try Self.prepare(connection)
                try connection.execute("UPDATE turns SET status='interrupted' WHERE status='streaming'")
            }
            db = connection
        } catch {
            log?.write(.storageFailed, level: .error, fields: .init(stage: "companion-open"))
            throw error
        }
    }

    private static func prepare(_ db: CompanionSQLite) throws {
        let version = try db.scalar("PRAGMA user_version")
        let identity = try db.scalar("PRAGMA application_id")
        if version == 1, identity == 0x50494348 { return }
        guard version == 0, identity == 0, try db.scalar("SELECT count(*) FROM sqlite_master") == 0
        else { throw CompanionStoreError.incompatible }
        try db.execute("PRAGMA application_id=0x50494348")
        try db.execute("""
            CREATE TABLE sessions(
              id TEXT PRIMARY KEY, title TEXT NOT NULL DEFAULT '', draft TEXT NOT NULL DEFAULT '',
              opened INTEGER NOT NULL UNIQUE, boundary TEXT, summary TEXT NOT NULL DEFAULT '')
            """)
        try db.execute("""
            CREATE TABLE turns(
              position INTEGER PRIMARY KEY, id TEXT UNIQUE NOT NULL,
              session TEXT NOT NULL REFERENCES sessions(id), attempt TEXT UNIQUE NOT NULL,
              prompt TEXT NOT NULL, answer TEXT NOT NULL DEFAULT '', sequence INTEGER NOT NULL DEFAULT 0,
              status TEXT NOT NULL DEFAULT 'streaming', error TEXT NOT NULL DEFAULT '')
            """)
        try db.execute("CREATE INDEX by_session ON turns(session, position)")
        try db.execute("CREATE UNIQUE INDEX one_stream ON turns(session) WHERE status='streaming'")
        try db.execute("""
            CREATE TABLE retries(
              attempt TEXT PRIMARY KEY, turn TEXT NOT NULL REFERENCES turns(id),
              answer TEXT NOT NULL, status TEXT NOT NULL, error TEXT NOT NULL)
            """)
        // Completion order is independent of the order in which requests were started.
        try db.execute("CREATE TABLE completed(position INTEGER PRIMARY KEY, turn TEXT UNIQUE NOT NULL REFERENCES turns(id))")
        try db.execute("""
            CREATE TABLE memories(
              id TEXT PRIMARY KEY, text TEXT NOT NULL, fingerprint TEXT UNIQUE NOT NULL,
              version INTEGER NOT NULL DEFAULT 1, manual INTEGER NOT NULL, conflict TEXT)
            """)
        try db.execute("""
            CREATE TABLE sources(
              memory TEXT NOT NULL REFERENCES memories(id) ON DELETE CASCADE,
              turn TEXT NOT NULL REFERENCES turns(id), pending INTEGER NOT NULL,
              PRIMARY KEY(memory, turn, pending))
            """)
        try db.execute("CREATE TABLE suppressed(fingerprint TEXT PRIMARY KEY)")
        try db.execute("""
            CREATE TABLE progress(
              singleton INTEGER PRIMARY KEY CHECK(singleton=1),
              revision INTEGER NOT NULL, extraction INTEGER NOT NULL, dream INTEGER NOT NULL, barrier INTEGER NOT NULL, lastDream REAL)
            """)
        try db.execute("INSERT INTO progress VALUES(1,0,0,0,0,NULL)")
        try db.execute("PRAGMA user_version=1")
    }

    private func active() throws -> String? {
        try db.rows("SELECT id FROM sessions ORDER BY opened DESC LIMIT 1") { $0.string(0) }.first
    }

    private func activate(_ id: String) throws {
        try db.execute("UPDATE sessions SET opened=(SELECT max(opened)+1 FROM sessions) WHERE id=?", [id])
        guard db.changes == 1 else { throw CompanionStoreError.changed }
    }

    private func create() throws -> String {
        let id = UUID().uuidString
        try db.execute("INSERT INTO sessions(id,opened) SELECT ?,coalesce(max(opened),0)+1 FROM sessions", [id])
        return id
    }

    func open(_ id: String?) throws {
        try db.transaction("companion-open-session") {
            if let id { try activate(id); return }
            let blank = try db.rows("SELECT id FROM sessions WHERE title='' AND draft='' LIMIT 1") { $0.string(0) }.first
            if let blank { try activate(blank) } else { _ = try create() }
        }
    }

    func draft(sessionID: String?, text: String) throws {
        try db.transaction("companion-draft") {
            let id: String
            if let sessionID { id = sessionID }
            else {
                guard try active() == nil else { throw CompanionStoreError.changed }
                id = try create()
            }
            try db.execute("UPDATE sessions SET draft=? WHERE id=?", [text, id])
            guard db.changes == 1 else { throw CompanionStoreError.changed }
        }
    }

    func state(limit: Int) throws -> CompanionState {
        var result = CompanionState()
        result.memories = try memories()
        result.history = try db.rows("""
            SELECT id,CASE WHEN title='' THEN substr(draft,1,56) ELSE title END
            FROM sessions WHERE title<>'' OR draft<>'' ORDER BY opened DESC
            """) { CompanionHistory(id: $0.string(0), title: $0.string(1)) }
        guard let id = try active() else { return result }
        result.sessionID = id
        result.draft = try db.rows("SELECT draft FROM sessions WHERE id=?", [id]) { $0.string(0) }.first ?? ""
        let count = max(1, min(limit, Int.max - 1))
        let turns = try db.rows("""
            SELECT \(Self.turnColumns) FROM turns t WHERE t.session=? ORDER BY t.position DESC LIMIT ?
            """, [id, String(count + 1)], Self.decode)
        result.turns = turns.prefix(count).reversed()
        result.hasEarlier = turns.count > count
        return result
    }

    func memories() throws -> [CompanionMemory] {
        try db.rows("SELECT id,text,version,conflict FROM memories ORDER BY rowid DESC") {
            let conflict = $0.string(3)
            return CompanionMemory(id: $0.string(0), text: $0.string(1), version: $0.int(2),
                                   conflict: conflict.isEmpty ? nil : conflict)
        }
    }

    static let turnColumns = "t.session,t.id,t.attempt,t.prompt,t.answer,t.sequence,t.status,t.error"

    static func decode(_ row: CompanionSQLite.Row) throws -> CompanionTurn {
        guard let status = CompanionTurn.Status(rawValue: row.string(6)) else { throw CompanionStoreError.incompatible }
        let issue = row.string(7)
        return .init(sessionID: row.string(0), id: row.string(1), attemptID: row.string(2),
                     prompt: row.string(3), answer: row.string(4), sequence: row.int(5),
                     status: status, error: issue.isEmpty ? nil : issue)
    }

    func start(sessionID: String, prompt: String, retry: Bool) throws -> CompanionTurn {
        try db.transaction("companion-start") {
            guard sessionID == (try active()) else { throw CompanionStoreError.changed }
            let last = try db.rows("SELECT \(Self.turnColumns) FROM turns t WHERE session=? ORDER BY position DESC LIMIT 1",
                                   [sessionID], Self.decode).first
            guard last?.status != .streaming else { throw CompanionStoreError.busy }
            let attempt = UUID().uuidString
            if retry {
                guard let last, last.status != .completed else { throw CompanionStoreError.changed }
                try db.execute("INSERT INTO retries SELECT attempt,id,answer,status,error FROM turns WHERE id=?", [last.id])
                try db.execute("UPDATE turns SET attempt=?,answer='',sequence=0,status='streaming',error='' WHERE id=?",
                               [attempt, last.id])
                return CompanionTurn(sessionID: sessionID, id: last.id, attemptID: attempt, prompt: last.prompt)
            }
            guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw CompanionStoreError.empty }
            let id = UUID().uuidString
            try db.execute("INSERT INTO turns(id,session,attempt,prompt) VALUES(?,?,?,?)", [id, sessionID, attempt, prompt])
            let title = String(prompt.trimmingCharacters(in: .whitespacesAndNewlines).prefix(56))
                .replacingOccurrences(of: "\n", with: " ")
            try db.execute("UPDATE sessions SET draft='',title=CASE WHEN title='' THEN ? ELSE title END WHERE id=?",
                           [title, sessionID])
            return CompanionTurn(sessionID: sessionID, id: id, attemptID: attempt, prompt: prompt)
        }
    }

    func update(_ turn: CompanionTurn) throws -> Bool {
        try db.transaction("companion-update") {
            guard turn.sequence > 0, turn.status != .interrupted else { return false }
            try db.execute("""
                UPDATE turns SET answer=?1,sequence=?2,status=?3,error=?4
                WHERE id=?5 AND session=?6 AND attempt=?7 AND prompt=?8 AND status='streaming'
                  AND sequence=CAST(?2 AS INTEGER)-1 AND instr(CAST(?1 AS BLOB),CAST(answer AS BLOB))=1
                """, [turn.answer, String(turn.sequence), turn.status.rawValue, turn.error ?? "",
                      turn.id, turn.sessionID, turn.attemptID, turn.prompt])
            guard db.changes == 1 else { return false }
            if turn.status == .completed {
                try db.execute("INSERT INTO completed(turn) VALUES(?)", [turn.id])
            }
            return true
        }
    }
}
