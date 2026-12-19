import CryptoKit
import Foundation

enum CompanionMemoryPolicy {
    static func fingerprint(_ text: String) -> String {
        let normalized = text.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .components(separatedBy: .whitespacesAndNewlines).joined()
            .trimmingCharacters(in: .punctuationCharacters)
        return Data(SHA256.hash(data: Data(normalized.utf8))).base64EncodedString()
    }

    private static let sensitiveMarkers = [
        #"(?<![a-z0-9_])(?:sk-|gh[pousr]_|github_pat_|xox[baprs]-|AKIA)[a-z0-9_-]{4,}"#,
        #"bearer\s+|https?://|authorization\s*:|api[ _-]?key|password|passphrase|private key|access[ _-]?token|secret|token\s*[:=]"#,
        #"\b[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}|\d(?:[ -]?\d){10,}"#,
        "密钥|密码|口令|验证码|令牌|身份证|银行卡|信用卡|病史|病历|诊断书|家庭住址|电话号码|私钥|助记词"
    ].joined(separator: "|")

    static func isSensitive(_ text: String) -> Bool {
        text.range(of: sensitiveMarkers, options: [.caseInsensitive, .regularExpression]) != nil
    }

    static func validated(_ raw: String) throws -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 4000, text.utf8.count <= 16_000 else { throw CompanionStoreError.invalidMemory }
        guard !isSensitive(text) else { throw CompanionStoreError.sensitive }
        return text
    }
}

extension CompanionStore {
    func memory(_ action: CompanionAction) throws {
        try db.transaction("companion-memory") {
            var invalidateOldSources = false
            switch action {
            case let .importMemory(raw):
                let text = try CompanionMemoryPolicy.validated(raw)
                _ = try insertMemory(text, manual: true)
            case let .editMemory(original, raw):
                try requireCurrent(original)
                try setManual(original, text: CompanionMemoryPolicy.validated(raw))
                invalidateOldSources = true
            case let .deleteMemory(original):
                try requireCurrent(original)
                try suppress(original.text)
                if let conflict = original.conflict { try suppress(conflict) }
                try db.execute("DELETE FROM memories WHERE id=?", [original.id])
                invalidateOldSources = true
            case let .resolve(original, accept):
                try requireCurrent(original)
                guard let proposed = original.conflict else { throw CompanionStoreError.changed }
                try setManual(original, text: accept ? proposed : original.text)
                invalidateOldSources = true
            default: throw CompanionStoreError.changed
            }
            try checkMemoryBudget()
            if invalidateOldSources {
                // Also covers requests started before the edit which finish after it.
                try db.execute("UPDATE progress SET barrier=(SELECT coalesce(max(position),0) FROM turns)")
            }
            try db.execute("UPDATE progress SET revision=revision+1")
        }
    }

    private func requireCurrent(_ original: CompanionMemory) throws {
        guard try memories().contains(original) else { throw CompanionStoreError.changed }
    }

    private func suppress(_ value: String) throws {
        try db.execute("INSERT OR IGNORE INTO suppressed VALUES(?)", [CompanionMemoryPolicy.fingerprint(value)])
    }

    private func setManual(_ original: CompanionMemory, text: String) throws {
        let key = CompanionMemoryPolicy.fingerprint(text)
        guard try db.scalar("SELECT count(*) FROM memories WHERE fingerprint=? AND id<>?", [key, original.id]) == 0
        else { throw CompanionStoreError.duplicate }
        if original.text != text { try suppress(original.text) }
        if let conflict = original.conflict, conflict != text { try suppress(conflict) }
        try db.execute("""
            UPDATE memories SET version=version+1,manual=1,text=?,fingerprint=?,conflict=NULL WHERE id=?
            """, [text, key, original.id])
        // Manual confirmation is the new provenance. Never infer a decision from rejected evidence.
        try db.execute("DELETE FROM sources WHERE memory=?", [original.id])
        try db.execute("DELETE FROM suppressed WHERE fingerprint=?", [key])
    }

    func insertMemory(_ text: String, manual: Bool) throws -> String {
        let id = UUID().uuidString
        let key = CompanionMemoryPolicy.fingerprint(text)
        guard try db.scalar("SELECT count(*) FROM memories WHERE fingerprint=?", [key]) == 0
        else { throw CompanionStoreError.duplicate }
        if manual { try db.execute("DELETE FROM suppressed WHERE fingerprint=?", [key]) }
        try db.execute("INSERT INTO memories(id,text,fingerprint,manual) VALUES(?,?,?,?)", [id, text, key, manual ? "1" : "0"])
        return id
    }

    func checkMemoryBudget() throws {
        let size = try db.scalar("SELECT sum(length(CAST(text AS BLOB)) + length(CAST(coalesce(conflict,'') AS BLOB))) FROM memories")
        guard size <= 48_000 else { throw CompanionStoreError.memoryFull }
    }
}
