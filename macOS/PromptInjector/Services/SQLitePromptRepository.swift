import Foundation
import CSQLite

struct SQLiteFailure: Error, LocalizedError {
    let code: Int32
    var errorDescription: String? { "无法读取或写入本地资料库，请重试。" }
}

extension SQLitePromptRepository: ExperienceRepository {
    func experienceDraft() throws -> ExperienceSession? {
        try attachActivity()
        return try rows("SELECT payload FROM activity.experience_drafts WHERE slot='experience'") {
            let value = try JSONDecoder().decode(ExperienceSession.self, from: Data(self.text($0, 0).utf8))
            try value.validate(); return value
        }.first
    }
    func storeExperienceDraft(_ session: ExperienceSession) throws {
        try session.validate(); try attachActivity()
        try execute("BEGIN IMMEDIATE")
        do {
            if let existing = try experienceDraft(), existing.id != session.id || existing.revision > session.revision || (existing.revision == session.revision && existing != session) { throw LibraryFailure.conflict }
            let saved = try rows("SELECT coalesce(max(revision),-1) FROM activity.experience_archives WHERE session_id=?", [session.id]) { Int(sqlite3_column_int64($0, 0)) }.first ?? -1
            // A delayed autosave must not resurrect a batch that has already committed.
            if saved >= session.revision { throw LibraryFailure.conflict }
            let payload = String(decoding: try JSONEncoder().encode(session), as: UTF8.self)
            try execute("INSERT INTO activity.experience_drafts VALUES('experience',?) ON CONFLICT(slot) DO UPDATE SET payload=excluded.payload", [payload])
            try execute("COMMIT")
            logger.write(.draftSaved, fields: .init(stage: "experience-draft"))
        } catch {
            try? execute("ROLLBACK")
            logger.write(.storageFailed, level: .error, fields: .init(stage: "experience-draft", systemCode: errorCode(error)))
            throw error
        }
    }
    func saveExperiences(_ session: ExperienceSession) throws -> [PromptEntry] {
        try session.validate(); try attachActivity()
        guard !session.confirmed.isEmpty else { throw LibraryFailure.invalidFields }
        try execute("BEGIN IMMEDIATE")
        do {
            guard try experienceDraft() == session else { throw LibraryFailure.conflict }
            var entries: [PromptEntry] = []
            for item in session.confirmed {
                guard let candidate = item.candidate else { throw GenerationFailure.invalidOutput }
                try candidate.validate(categories: categories(), requiringDescriptions: false)
                entries.append(try writeDraft(item.entry(source: session.origin(for: item).source)))
            }
            let payload = String(decoding: try JSONEncoder().encode(session), as: UTF8.self)
            try execute("INSERT INTO activity.experience_archives VALUES(?,?,?)", [session.id, String(session.revision), payload])
            let remaining = session.remaining
            if !remaining.hasDraft { try execute("DELETE FROM activity.experience_drafts WHERE slot='experience'") }
            else {
                let rest = String(decoding: try JSONEncoder().encode(remaining), as: UTF8.self)
                try execute("UPDATE activity.experience_drafts SET payload=? WHERE slot='experience'", [rest])
            }
            try execute("COMMIT")
            logger.write(.storageSaved, fields: .init(stage: "experience-batch", rowCount: entries.count))
            return entries
        } catch {
            try? execute("ROLLBACK")
            logger.write(.storageFailed, level: .error, fields: .init(stage: "experience-batch", systemCode: errorCode(error)))
            throw error
        }
    }
    func deleteEntry(_ original: PromptEntry) throws {
        try open(); try execute("BEGIN IMMEDIATE")
        do {
            guard try entry(id: original.id, category: original.categoryID) == original else { throw LibraryFailure.conflict }
            try execute("DELETE FROM prompts WHERE id=?", [original.id])
            try execute("COMMIT")
            logger.write(.storageSaved, fields: .init(stage: "entry-deleted", rowCount: 1))
        } catch {
            try? execute("ROLLBACK")
            logger.write(.storageFailed, level: .error, fields: .init(stage: "entry-delete", systemCode: errorCode(error)))
            throw error
        }
    }
}

/// Confined to PromptLibrary's serial queue; tests may use it serially directly.
extension SQLitePromptRepository: WeeklyDigestRepository {
    func weeklyDigestState() throws -> WeeklyDigestState {
        try attachWeeklyDigest()
        return try rows("SELECT attempted, issue FROM activity.weekly_digest WHERE slot=1") { row in
            let payload = self.text(row, 1)
            let issue = payload.isEmpty ? nil : try JSONDecoder().decode(WeeklyIssue.self, from: Data(payload.utf8))
            return WeeklyDigestState(issue: issue, attemptedPeriod: self.text(row, 0))
        }.first ?? .init(issue: nil, attemptedPeriod: nil)
    }

    func claimWeeklyDigest(_ period: WeeklyPeriod) throws -> Bool {
        try attachWeeklyDigest()
        try execute("""
            INSERT INTO activity.weekly_digest(slot, attempted) VALUES(1,?)
            ON CONFLICT(slot) DO UPDATE SET attempted=excluded.attempted WHERE attempted<excluded.attempted
            """, [period.id])
        return sqlite3_changes(db) == 1
    }

    func publishWeeklyDigest(_ issue: WeeklyIssue) throws {
        do {
            guard issue.cards.count <= 3, Set(issue.cards.map(\.url)).count == issue.cards.count,
                  issue.cards.allSatisfy({ issue.period.contains($0.published) }) else { throw WeeklyDigestFailure.invalidSelection }
            try attachWeeklyDigest()
            let payload = String(decoding: try JSONEncoder().encode(issue), as: UTF8.self)
            try execute("UPDATE activity.weekly_digest SET issue=? WHERE slot=1 AND attempted=?", [payload, issue.period.id])
            guard sqlite3_changes(db) == 1 else { throw WeeklyDigestFailure.staleIssue }
            logger.write(.storageSaved, fields: .init(stage: "weekly-digest", rowCount: issue.cards.count))
        } catch {
            logger.write(.storageFailed, level: .warning, fields: .init(stage: "weekly-digest", systemCode: errorCode(error)))
            throw error
        }
    }

    private func attachWeeklyDigest() throws {
        try attachActivity()
        try execute("""
            CREATE TABLE IF NOT EXISTS activity.weekly_digest(
                slot INTEGER PRIMARY KEY CHECK(slot=1), attempted TEXT NOT NULL, issue TEXT
            )
            """)
    }
}

final class SQLitePromptRepository: ManagedPromptRepository {
    static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Prompt Injector/library.sqlite3")
    }
    private let url: URL
    private let seed: () throws -> [PromptEntry]
    private let logger: DiagnosticLog
    private var db: OpaquePointer?
    private var activityAttached = false
    private struct CachedUsage {
        let since: Date?, category: String?, version: Int64
        var changes: Int64, summary: UsageSummary
        var pendingRowID: Int64?
    }
    private var lastUsage: CachedUsage?

    private struct ReadVersion: Equatable {
        let external: Int64
        let local: Int64
    }
    private var readVersion: ReadVersion?
    private var managementSnapshot: SummarySnapshot?
    private var lastList: (category: String, values: [PromptSummary])?
    private let listBudget = 4 * 1024 * 1024

    // Check both other connections' commits and writes on this connection.
    // Sample before reading: a racing commit then forces another miss, never a stale hit.
    private func validateSnapshots() throws {
        guard let version = try rows("PRAGMA main.data_version", decode: { sqlite3_column_int64($0, 0) }).first else {
            throw SQLiteFailure(code: SQLITE_ERROR)
        }
        let current = ReadVersion(external: version, local: sqlite3_total_changes64(db))
        if current != readVersion {
            managementSnapshot = nil
            lastList = nil
            readVersion = current
        }
    }
    // Test seam for SQLite's column authorizer, installed after migration and before any page query.
    var didOpen: ((OpaquePointer) -> Void)?
    init(url: URL, logger: DiagnosticLog = .shared, seed: @escaping () throws -> [PromptEntry] = PromptSeed.entries) {
        self.url = url; self.logger = logger; self.seed = seed
    }
    deinit { if let db { sqlite3_close(db) } }

    private func open() throws {
        guard db == nil else { return }
        let start = ProcessInfo.processInfo.systemUptime
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            var handle: OpaquePointer?
            let code = sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
            guard code == SQLITE_OK, let handle else {
                if let handle { sqlite3_close(handle) }
                throw SQLiteFailure(code: code)
            }
            db = handle
            sqlite3_busy_timeout(handle, 1500)
            try execute("PRAGMA foreign_keys = ON")
            try execute("BEGIN IMMEDIATE")
            do {
                let version = try rows("PRAGMA user_version") { sqlite3_column_int($0, 0) }.first ?? 0
                guard version <= 1 else { throw LibraryFailure.incompatibleVersion }
                if version == 0 {
                    // Never seed on top of an unrelated or partially initialized database.
                    let existing = try rows("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'") { self.text($0, 0) }
                    guard existing.isEmpty else { throw LibraryFailure.incompatibleVersion }
                    try migrate()
                    logger.write(.storageMigrating, fields: .init(stage: "seed-v1"))
                }
                try execute("COMMIT")
            } catch { try? execute("ROLLBACK"); throw error }
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            logger.write(.storageOpened, fields: .init(elapsedMilliseconds: elapsed(start)))
            didOpen?(handle)
        } catch {
            if let db { sqlite3_close(db) }; db = nil
            logger.write(.storageFailed, level: .error, fields: .init(stage: "open", systemCode: errorCode(error), elapsedMilliseconds: elapsed(start)))
            throw error
        }
    }
    private func migrate() throws {
        let entries = try seed()
        guard Set(entries.map(\.id)).count == entries.count,
              entries.allSatisfy({ entry in !entry.id.isEmpty && !entry.title.isEmpty && !entry.prompt.isEmpty && PromptCategory.initial.contains(where: { $0.id == entry.categoryID }) }) else {
            throw LibraryFailure.invalidSeed
        }
        try execute("CREATE TABLE categories (id TEXT PRIMARY KEY NOT NULL, name TEXT NOT NULL, symbol TEXT NOT NULL, sort_order INTEGER NOT NULL UNIQUE)")
        try execute("CREATE TABLE prompts (id TEXT PRIMARY KEY NOT NULL, category_id TEXT NOT NULL REFERENCES categories(id), title TEXT NOT NULL, summary TEXT NOT NULL, original_experience TEXT NOT NULL, source TEXT NOT NULL, explanation TEXT NOT NULL, prompt TEXT NOT NULL, sort_order INTEGER NOT NULL UNIQUE)")
        try execute("CREATE INDEX prompts_category_order ON prompts(category_id, sort_order)")
        for (index, category) in PromptCategory.initial.enumerated() {
            try execute("INSERT INTO categories VALUES (?, ?, ?, ?)", [category.id, category.name, category.symbol, String(index)])
        }
        for (index, entry) in entries.enumerated() {
            try execute("INSERT INTO prompts VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)", [entry.id, entry.categoryID, entry.title, entry.summary, entry.originalExperience, entry.source, entry.explanation, entry.prompt, String(index)])
        }
        try execute("PRAGMA user_version = 1")
        // Transaction commit is logged by the caller only after COMMIT succeeds.
    }
    func categories() throws -> [PromptCategory] {
        try query("categories") {
            try rows("SELECT c.id, c.name, c.symbol, (SELECT count(*) FROM prompts p WHERE p.category_id=c.id) FROM categories c ORDER BY c.sort_order, c.id") { .init(id: self.text($0, 0), name: self.text($0, 1), symbol: self.text($0, 2), entryCount: Int(sqlite3_column_int($0, 3))) }
        }
    }
    func categoryCatalog() throws -> [PromptCategory] {
        try query("category-catalog") {
            try rows("SELECT id,name,symbol FROM categories ORDER BY sort_order,id") {
                PromptCategory(id: self.text($0, 0), name: self.text($0, 1), symbol: self.text($0, 2))
            }
        }
    }
    func summaries(in category: String) throws -> [PromptSummary] {
        try query("list") {
            try validateSnapshots()
            if let lastList, lastList.category.utf8.elementsEqual(category.utf8) { return lastList.values }
            let values: [PromptSummary] = try rows("SELECT id, category_id, title, summary FROM prompts WHERE category_id = ? ORDER BY sort_order, id", [category]) {
                .init(id: self.text($0, 0), categoryID: self.text($0, 1), title: self.text($0, 2), summary: self.text($0, 3))
            }
            // Keep only the last launcher list, without source or body fields.
            var cost = values.count * MemoryLayout<PromptSummary>.stride
            for item in values {
                cost += item.id.utf8.count + item.categoryID.utf8.count + item.title.utf8.count + item.summary.utf8.count
                if cost > listBudget { break }
            }
            lastList = cost <= listBudget ? (category, values) : nil
            return values
        }
    }
    func entry(id: String, category: String) throws -> PromptEntry? {
        let entries: [PromptEntry] = try query("detail") {
            try rows("SELECT id, category_id, title, summary, original_experience, source, explanation, prompt FROM prompts WHERE id = ? AND category_id = ?", [id, category]) {
                .init(id: self.text($0, 0), categoryID: self.text($0, 1), title: self.text($0, 2), summary: self.text($0, 3), originalExperience: self.text($0, 4), source: self.text($0, 5), explanation: self.text($0, 6), prompt: self.text($0, 7))
            }
        }
        return entries.first
    }
    func managedSummaries(category: String?, query search: String) throws -> [ManagedSummary] {
        try query("management-list") {
            let scope = category.flatMap { $0.isEmpty ? nil : $0 }
            let fullList = scope == nil && search.isEmpty
            if managementSnapshot != nil || fullList {
                try validateSnapshots()
                if let managementSnapshot { return managementSnapshot.matching(category: scope, query: search) }
            }
            // instr treats percent, underscore and quotes literally; body fields are never searched.
            var filters: [String] = [], bindings: [String] = []
            if let category = scope {
                filters.append("category_id = ?")
                bindings.append(category)
            }
            if !search.isEmpty {
                filters.append("(instr(lower(title), lower(?)) > 0 OR instr(lower(summary), lower(?)) > 0)")
                bindings += [search, search]
            }
            let predicate = filters.isEmpty ? "" : " WHERE " + filters.joined(separator: " AND ")
            let result = try rows("SELECT id, category_id, title, summary, source FROM prompts" + predicate + " ORDER BY sort_order", bindings) {
                ManagedSummary(summary: .init(id: self.text($0, 0), categoryID: self.text($0, 1), title: self.text($0, 2), summary: self.text($0, 3)), source: self.text($0, 4))
            }
            if fullList { managementSnapshot = SummarySnapshot(result) }
            return result
        }
    }
    func save(_ entry: PromptEntry, replacing original: PromptEntry?) throws {
        _ = try saveDraft(EditorDraft(entry: entry, original: original))
    }
    func saveDraft(_ draft: EditorDraft) throws -> PromptEntry {
        var entry = draft.entry
        let original = draft.original
        let start = ProcessInfo.processInfo.systemUptime
        do {
            guard !entry.id.isEmpty, !entry.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !entry.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw LibraryFailure.invalidFields }
            try open()
            try attachActivity()
            try execute("BEGIN IMMEDIATE")
            do {
                entry = try writeDraft(draft)
                if try editorDraft()?.entry.id == entry.id {
                    try execute("DELETE FROM activity.editor_drafts WHERE slot='editor'")
                }
                try execute("COMMIT")
                logger.write(.storageSaved, fields: .init(stage: original == nil ? "create" : "edit", elapsedMilliseconds: elapsed(start), rowCount: 1))
                return entry
            } catch { try? execute("ROLLBACK"); throw error }
        } catch {
            logger.write(.storageFailed, level: .error, fields: .init(stage: "save", systemCode: errorCode(error), elapsedMilliseconds: elapsed(start)))
            throw error
        }
    }
    // Shares the enclosing transaction with both single and batch saves.
    private func writeDraft(_ draft: EditorDraft) throws -> PromptEntry {
        var entry = draft.entry
        let original = draft.original
        guard !entry.id.isEmpty, !entry.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !entry.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw LibraryFailure.invalidFields }
        if let name = draft.newCategoryName { entry = entry.inCategory(try resolveCategory(name).id) }
        guard try categories().contains(where: { $0.id == entry.categoryID }) else { throw LibraryFailure.invalidCategory }
        let current = try rows("SELECT category_id FROM prompts WHERE id=?", [entry.id]) { self.text($0, 0) }.first
        let existing = try current.flatMap { try self.entry(id: entry.id, category: $0) }
        if let original {
            guard original.id == entry.id, existing == original || existing == entry else { throw LibraryFailure.conflict }
        } else if let existing, existing != entry { throw LibraryFailure.conflict }
        let fields = [entry.categoryID, entry.title, entry.summary, entry.originalExperience, entry.source, entry.explanation, entry.prompt, entry.id]
        if existing != nil {
            try execute("UPDATE prompts SET category_id=?,title=?,summary=?,original_experience=?,source=?,explanation=?,prompt=? WHERE id=?", fields)
        } else {
            try execute("INSERT INTO prompts(category_id,title,summary,original_experience,source,explanation,prompt,id,sort_order) VALUES(?,?,?,?,?,?,?,?,(SELECT coalesce(max(sort_order),-1)+1 FROM prompts))", fields)
        }
        return entry
    }
    // Called only inside the save transaction: deduplication and entry creation commit together.
    private func resolveCategory(_ proposed: String) throws -> PromptCategory {
        let name = try PromptCategory.normalizedName(proposed)
        if let existing = try categories().first(where: { PromptCategory.nameKey($0.name) == PromptCategory.nameKey(name) }) { return existing }
        let category = PromptCategory(id: UUID().uuidString, name: name, symbol: "folder")
        try execute("INSERT INTO categories VALUES(?,?,?,(SELECT coalesce(max(sort_order),-1)+1 FROM categories))", [category.id, category.name, category.symbol])
        logger.write(.categoryCreated, fields: .init(stage: "pending-transaction"))
        return category
    }
    // Optional UI state and usage live in a companion SQLite file; the v1 content schema stays readable by v0.1.
    private func attachActivity() throws {
        try open()
        guard !activityAttached else { return }
        let file = url.deletingPathExtension().lastPathComponent + "-activity.sqlite3"
        try execute("ATTACH DATABASE ? AS activity", [url.deletingLastPathComponent().appendingPathComponent(file).path])
        do {
            try execute("BEGIN IMMEDIATE")
            try execute("CREATE TABLE IF NOT EXISTS activity.editor_drafts(slot TEXT PRIMARY KEY NOT NULL, payload TEXT NOT NULL)")
            try execute("CREATE TABLE IF NOT EXISTS activity.usage_events(id TEXT PRIMARY KEY NOT NULL, prompt_id TEXT NOT NULL, category_id TEXT NOT NULL, title TEXT NOT NULL, kind TEXT NOT NULL CHECK(kind IN ('copy','insert')), created_at REAL NOT NULL)")
            try execute("CREATE INDEX IF NOT EXISTS activity.usage_date ON usage_events(created_at)")
            try execute("CREATE TABLE IF NOT EXISTS activity.experience_drafts(slot TEXT PRIMARY KEY NOT NULL, payload TEXT NOT NULL)")
            try execute("CREATE TABLE IF NOT EXISTS activity.experience_archives(session_id TEXT NOT NULL, revision INTEGER NOT NULL, payload TEXT NOT NULL, PRIMARY KEY(session_id, revision))")
            try execute("COMMIT")
            activityAttached = true
        } catch { try? execute("ROLLBACK"); try? execute("DETACH DATABASE activity"); throw error }
    }
    func storeDraft(_ entry: PromptEntry, original: PromptEntry?) throws {
        try storeDraft(EditorDraft(entry: entry, original: original))
    }
    func storeDraft(_ draft: EditorDraft) throws {
        do {
            try attachActivity()
            let payload = String(decoding: try JSONEncoder().encode(draft), as: UTF8.self)
            try execute("INSERT INTO activity.editor_drafts VALUES('editor',?) ON CONFLICT(slot) DO UPDATE SET payload=excluded.payload", [payload])
            logger.write(.draftSaved, fields: .init(stage: "local-draft"))
        } catch { logger.write(.storageFailed, level: .error, fields: .init(stage: "draft", systemCode: errorCode(error))); throw error }
    }
    func editorDraft() throws -> EditorDraft? {
        try query("draft-read") {
            try attachActivity()
            return try rows("SELECT payload FROM activity.editor_drafts WHERE slot='editor'") { try JSONDecoder().decode(EditorDraft.self, from: Data(self.text($0, 0).utf8)) }
        }.first
    }
    func discardDraft() throws { try attachActivity(); try execute("DELETE FROM activity.editor_drafts WHERE slot='editor'") }
    func recordUsage(_ entry: PromptEntry, kind: UsageKind, date: Date) throws {
        do {
            try attachActivity()
            try execute("INSERT INTO activity.usage_events VALUES(?,?,?,?,?,?)", [UUID().uuidString, entry.id, entry.categoryID, entry.title, kind.rawValue, String(date.timeIntervalSince1970)])
            let changes = sqlite3_total_changes64(db)
            // Reconcile one confirmed insert on the next read. Any additional writes require a fresh scan.
            if let cached = lastUsage, cached.pendingRowID == nil, changes - cached.changes == 1, sqlite3_changes(db) == 1 {
                lastUsage?.changes = changes
                lastUsage?.pendingRowID = sqlite3_last_insert_rowid(db)
            } else {
                lastUsage = nil
            }
            logger.write(.usageRecorded, fields: .init(stage: kind.rawValue, rowCount: 1))
        } catch { logger.write(.storageFailed, level: .error, fields: .init(stage: "usage", systemCode: errorCode(error))); throw error }
    }
    func usage(since: Date?, category: String? = nil, end: Date = Date()) throws -> UsageSummary {
        try query("usage", rowCount: \.total) {
            try attachActivity()
            try execute("BEGIN")
            do {
                let result = try readUsage(since: since, category: category, end: end)
                try execute("COMMIT")
                return result
            } catch {
                try? execute("ROLLBACK")
                lastUsage = nil
                throw error
            }
        }
    }

    private func readUsage(since: Date?, category: String?, end: Date) throws -> UsageSummary {
        let categories = try categoryCatalog()
        let indices = Dictionary(uniqueKeysWithValues: categories.enumerated().map { ($0.element.id, $0.offset) })
        let changes = sqlite3_total_changes64(db)
        guard let version = try rows("PRAGMA activity.data_version", decode: { sqlite3_column_int64($0, 0) }).first else {
            throw SQLiteFailure(code: SQLITE_ERROR)
        }
        let filter = category == nil ? "" : " AND category_id=?"
        let select = "SELECT prompt_id,category_id,title,kind,created_at FROM activity.usage_events WHERE created_at>=?" + filter
        let bindings = [String(since?.timeIntervalSince1970 ?? 0)] + (category.map { [$0] } ?? [])
        func decode(_ row: OpaquePointer) throws -> (event: UsageRecord, index: Int) {
            let date = sqlite3_column_double(row, 4), categoryID = text(row, 1)
            guard date.isFinite, let kind = UsageKind(rawValue: text(row, 3)), let index = indices[categoryID] else {
                throw SQLiteFailure(code: SQLITE_CORRUPT)
            }
            return (UsageRecord(promptID: text(row, 0), categoryID: categoryID, title: text(row, 2),
                                kind: kind, date: Date(timeIntervalSince1970: date)), index)
        }
        if let cached = lastUsage, cached.since == since, cached.category == category, cached.summary.categories == categories,
           cached.version == version, cached.changes == changes, var result = cached.summary.advanced(to: end, since: since) {
            guard let rowID = cached.pendingRowID else { return result }
            let row = try rows(select + " AND rowid=?", bindings + [String(rowID)], decode: decode).first
            if row.map({ result.appendLatest($0.event, categoryIndex: $0.index) }) ?? true {
                lastUsage?.summary = result
                lastUsage?.pendingRowID = nil
                return result
            }
        }
        let result = try UsageSummary.load(categories: categories, since: since, end: end) { visit in
            try forEachRow(select + " ORDER BY created_at,id", bindings) { row in
                let value = try decode(row)
                visit(value.event, value.index)
            }
        }
        lastUsage = CachedUsage(since: since, category: category, version: version, changes: changes, summary: result)
        return result
    }

    func create(_ entry: PromptEntry, operationID: UUID) throws {
        let start = ProcessInfo.processInfo.systemUptime
        logger.write(.storageSaveStarted, operationID: operationID, fields: .init(stage: "create"))
        do {
            try entry.validateCreation(categories: categories())
            try open()
            try execute("BEGIN IMMEDIATE")
            do {
                try execute("INSERT INTO prompts (id, category_id, title, summary, original_experience, source, explanation, prompt, sort_order) SELECT ?, ?, ?, ?, ?, ?, ?, ?, COALESCE(MAX(sort_order), -1) + 1 FROM prompts",
                            [entry.id, entry.categoryID, entry.title, entry.summary, entry.originalExperience, entry.source, entry.explanation, entry.prompt])
                try execute("COMMIT")
            } catch { try? execute("ROLLBACK"); throw error }
            logger.write(.storageSaved, operationID: operationID, fields: .init(stage: "create", elapsedMilliseconds: elapsed(start), rowCount: 1))
        } catch {
            logger.write(.storageFailed, level: .error, operationID: operationID, fields: .init(stage: "create", systemCode: errorCode(error), elapsedMilliseconds: elapsed(start)))
            throw error
        }
    }
    private func query<T>(_ layer: String, _ body: () throws -> [T]) throws -> [T] {
        try query(layer, rowCount: \.count, body)
    }
    private func query<T>(_ layer: String, rowCount: (T) -> Int, _ body: () throws -> T) throws -> T {
        let start = ProcessInfo.processInfo.systemUptime
        do {
            try open()
            let result = try body()
            logger.write(.storageQuery, fields: .init(stage: layer, elapsedMilliseconds: elapsed(start), rowCount: rowCount(result)))
            return result
        } catch {
            logger.write(.storageFailed, level: .error, fields: .init(stage: layer, systemCode: errorCode(error), elapsedMilliseconds: elapsed(start)))
            throw error
        }
    }
    private func elapsed(_ start: TimeInterval) -> Int { Int((ProcessInfo.processInfo.systemUptime - start) * 1000) }
    private func errorCode(_ error: Error) -> Int { Int((error as? SQLiteFailure)?.code ?? Int32((error as NSError).code)) }
    private func statement(_ sql: String, _ values: [String]) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        let code = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard code == SQLITE_OK, let stmt else { throw SQLiteFailure(code: code) }
        do {
            for (index, value) in values.enumerated() {
                // Explicit byte count preserves embedded NUL and all Unicode; SQLITE_TRANSIENT owns the bytes.
                let bound = value.withCString { sqlite3_bind_text(stmt, Int32(index + 1), $0, Int32(value.utf8.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
                guard bound == SQLITE_OK else { throw SQLiteFailure(code: bound) }
            }
            return stmt
        } catch { sqlite3_finalize(stmt); throw error }
    }
    private func execute(_ sql: String, _ values: [String] = []) throws {
        let stmt = try statement(sql, values); defer { sqlite3_finalize(stmt) }
        let code = sqlite3_step(stmt)
        guard code == SQLITE_DONE else { throw SQLiteFailure(code: code) }
    }
    private func rows<T>(_ sql: String, _ values: [String] = [], decode: (OpaquePointer) throws -> T) throws -> [T] {
        var result: [T] = []
        try forEachRow(sql, values) { result.append(try decode($0)) }
        return result
    }
    private func forEachRow(_ sql: String, _ values: [String], visit: (OpaquePointer) throws -> Void) throws {
        let stmt = try statement(sql, values); defer { sqlite3_finalize(stmt) }
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { return }
            guard code == SQLITE_ROW else { throw SQLiteFailure(code: code) }
            try visit(stmt)
        }
    }
    private func text(_ stmt: OpaquePointer, _ column: Int32) -> String {
        guard let bytes = sqlite3_column_text(stmt, column) else { return "" }
        return String(decoding: UnsafeBufferPointer(start: bytes, count: Int(sqlite3_column_bytes(stmt, column))), as: UTF8.self)
    }
}
