import Darwin

/// An immutable projection of the unfiltered management query. It lives only on
/// PromptLibrary's serial queue. Never read full entries to populate it.
struct SummarySnapshot {
    private let rows: [ManagedSummary]
    private let bytes: [UInt8]
    private let ends: [Int]

    // Match SQLite's built-in lower(), not locale-dependent Unicode folding.
    private static func folded(_ byte: UInt8) -> UInt8 {
        (65...90).contains(byte) ? byte + 32 : byte
    }

    init?(_ rows: [ManagedSummary], budget: Int = 8 * 1024 * 1024) {
        var cost = rows.count * (MemoryLayout<ManagedSummary>.stride + MemoryLayout<Int>.stride)
        guard cost <= budget else { return nil }
        var capacity = 0
        for row in rows {
            let item = row.summary
            let length = item.title.utf8.count + item.summary.utf8.count + 1
            capacity += length
            cost += 2 * length + item.id.utf8.count + item.categoryID.utf8.count + row.source.utf8.count
            guard cost <= budget else { return nil }
        }
        var bytes = [UInt8](), ends = [Int]()
        bytes.reserveCapacity(capacity)
        ends.reserveCapacity(rows.count)
        for row in rows {
            for b in row.summary.title.utf8 { bytes.append(Self.folded(b)) }
            bytes.append(0xff) // Never appears in valid UTF-8. NUL is valid data.
            for b in row.summary.summary.utf8 { bytes.append(Self.folded(b)) }
            ends.append(bytes.count)
        }
        self.bytes = bytes
        self.ends = ends
        self.rows = rows
    }

    func matching(category: String?, query: String) -> [ManagedSummary] {
        if category == nil && query.isEmpty { return rows }
        let term = query.utf8.map(Self.folded)
        return bytes.withUnsafeBytes { haystack in
            term.withUnsafeBytes { needle in
                var result = [ManagedSummary]()
                for i in rows.indices {
                    if let category, !rows[i].summary.categoryID.utf8.elementsEqual(category.utf8) { continue }
                    let start = i == 0 ? 0 : ends[i - 1]
                    let length = ends[i] - start
                    if needle.isEmpty || (length >= needle.count &&
                        memmem(haystack.baseAddress! + start, length, needle.baseAddress!, needle.count) != nil) {
                        result.append(rows[i])
                    }
                }
                return result
            }
        }
    }
}
