import AppKit
import CSQLite
import XCTest
@testable import PromptInjector

#if !DEBUG
// Run in Release with PI_BENCHMARK=1. All fixtures are local, including the published weekly issue.
final class WeeklyBuildPerformanceTests: XCTestCase {
    private var directory: URL!
    private var logger: DiagnosticLog!
    private var repository: SQLitePromptRepository!
    private var db: OpaquePointer?
    private let clock = ProcessInfo.processInfo

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["PI_BENCHMARK"] == "1")
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        logger = DiagnosticLog(directory: directory.appendingPathComponent("logs"))
        repository = SQLitePromptRepository(url: directory.appendingPathComponent("library.sqlite3"), logger: logger)
        repository.didOpen = { [weak self] in self?.db = $0 }
    }

    override func tearDownWithError() throws {
        repository = nil
        logger?.flush()
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    private func seedLargeLibrary() throws -> PromptEntry {
        let entry = try XCTUnwrap(PromptSeed.entries().first)
        try repository.recordUsage(entry, kind: .copy, date: Date())
        let sql = """
            INSERT INTO categories VALUES('custom','自订分类','folder',5);
            WITH RECURSIVE n(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM n WHERE i<20000)
            INSERT INTO prompts SELECT 'p'||i, CASE WHEN i%50=0 THEN 'custom' ELSE 'coding' END,
            'title '||i,'summary',printf('%02048d',i),'source','','prompt',i+100 FROM n;
            WITH RECURSIVE n(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM n WHERE i<100000)
            INSERT INTO activity.usage_events SELECT 'e'||i,'p'||(i%100),
            CASE WHEN i%50=0 THEN 'custom' ELSE 'coding' END,'title '||(i%100),'copy',strftime('%s','now')-i FROM n;
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        return entry
    }

    private func elapsed(_ label: String, from start: TimeInterval) {
        print("BENCH \(label) ms=\((clock.systemUptime - start) * 1000)")
    }

    @MainActor private func drain(_ library: PromptLibrary) async {
        // A category callback can enqueue the dependent statistics or detail read.
        for _ in 0..<2 { await withCheckedContinuation { c in library.flush { c.resume() } } }
    }

    @MainActor func testLibraryAndCachedWeekly() async throws {
        _ = try seedLargeLibrary()
        let period = WeeklyPeriod.previous(to: Date()), issue = WeeklyFixture.issue(period: period, count: 3)
        XCTAssertTrue(try repository.claimWeeklyDigest(period))
        try repository.publishWeeklyDigest(issue)
        let library = PromptLibrary(repository: repository)
        let manager = ManagementWindowController(library: library)
        await drain(library)
        for _ in 0..<8 {
            var misses: Int32 = 0, high: Int32 = 0
            sqlite3_db_status(db, SQLITE_DBSTATUS_CACHE_MISS, &misses, &high, 1)
            let queryStart = clock.systemUptime
            let results = try repository.managedSummaries(category: "custom", query: "title ")
            elapsed("categorySearch", from: queryStart)
            sqlite3_db_status(db, SQLITE_DBSTATUS_CACHE_MISS, &misses, &high, 0)
            print("BENCH searchPageMisses pages=\(misses)")
            XCTAssertEqual(results.count, 400)

            let searchStart = clock.systemUptime
            for key in ["t", "ti", "tit", "titl", "title", "title 1", "title 14", "title 14950"] {
                manager.root.search.field.stringValue = key
                manager.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
            }
            await drain(library)
            manager.root.layoutSubtreeIfNeeded()
            elapsed("gridSearchBurst", from: searchStart)
            XCTAssertEqual(manager.root.libraryView.items.map(\.summary.id), ["p14950"])

            let weekly = WeeklyPicksView(frame: NSRect(x: 0, y: 0, width: 1160, height: 816))
            let weeklyStart = clock.systemUptime
            let state = try await library.weeklyDigestState()
            let categories = try await library.weeklyCategories()
            weekly.display(state.issue, categories: categories)
            weekly.layoutSubtreeIfNeeded()
            elapsed("cachedWeeklyReadAndLayout", from: weeklyStart)
            XCTAssertEqual(weekly.issue, issue)
            XCTAssertEqual(weekly.cardViews.count, 3)
        }
        let launcher = LauncherView(library: library)
        launcher.navigate(to: .entries("coding"), animate: false)
        await drain(library)
        let last = launcher.numberOfRows(in: launcher.table) - 1
        XCTAssertGreaterThan(last, 19000)
        launcher.table.selectRowIndexes(IndexSet(integer: last), byExtendingSelection: false)
        for _ in 0..<8 {
            let start = clock.systemUptime
            for _ in 0..<100 { launcher.remember() }
            print("BENCH rememberSelection ms=\((clock.systemUptime - start) * 10)")
            XCTAssertEqual(launcher.navigation.restored.selection, last)
        }
    }

    @MainActor func testReading() {
        let long = String(repeating: "一段长文，同时保留代码与换行。\n", count: 5000)
        let short = PromptEntry(id: "one", categoryID: "coding", title: "标题", summary: "",
                                originalExperience: long, source: "", explanation: "", prompt: "短提示")
        let article = PromptEntry(id: "two", categoryID: "coding", title: "标题", summary: "",
                                  originalExperience: "", source: "", explanation: "", prompt: long)
        for _ in 0..<8 {
            autoreleasepool {
                let detail = DetailDocument(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
                let start = clock.systemUptime
                detail.setEntry(short)
                elapsed("launcherShortDetail", from: start)
                XCTAssertEqual(detail.promptTextView.string, short.prompt)
                let view = ManagementLibraryView(frame: NSRect(x: 0, y: 0, width: 900, height: 700))
                view.presentation = .detail
                view.layoutSubtreeIfNeeded()
                let viewport = view.scroll
                let bitmap = viewport.bitmapImageRepForCachingDisplay(in: viewport.bounds)!
                let paint = clock.systemUptime
                view.setEntry(article)
                view.layoutSubtreeIfNeeded()
                viewport.cacheDisplay(in: viewport.bounds, to: bitmap)
                elapsed("longPreviewPaint", from: paint)
            }
        }
    }

    @MainActor func testStatistics() async throws {
        let entry = try seedLargeLibrary()
        let library = PromptLibrary(repository: repository)
        let manager = ManagementWindowController(library: library)
        manager.root.search.field.stringValue = "title 14950"
        manager.showLibrary(category: "custom")
        await drain(library)
        func rss() -> Double {
            var info = proc_taskinfo()
            let size = Int32(MemoryLayout.size(ofValue: info))
            XCTAssertEqual(proc_pidinfo(getpid(), PROC_PIDTASKINFO, 0, &info, size), size)
            return Double(info.pti_resident_size) / 1048576
        }
        let before = rss()
        for i in 0..<8 {
            let start = clock.systemUptime
            manager.showStatistics()
            await drain(library)
            manager.root.layoutSubtreeIfNeeded()
            elapsed("openStatistics", from: start)
            let dashboard = try XCTUnwrap(manager.root.dashboard)
            XCTAssertEqual(dashboard.currentSummary.total, 100001 + i)
            XCTAssertEqual(dashboard.currentSummary.categoryCounts["custom"], 2000)
            print("BENCH statsRSSDelta MiB=\(rss() - before)")

            func chart(in view: NSView) -> UsageChart? {
                if let plot = view as? UsageChart { return plot }
                for child in view.subviews { if let plot = chart(in: child) { return plot } }
                return nil
            }
            let plot = try XCTUnwrap(chart(in: dashboard))
            let bitmap = try XCTUnwrap(plot.bitmapImageRepForCachingDisplay(in: plot.bounds))
            let paint = clock.systemUptime
            plot.cacheDisplay(in: plot.bounds, to: bitmap)
            elapsed("trendRedraw", from: paint)

            let write = clock.systemUptime
            try repository.recordUsage(entry, kind: .copy, date: Date())
            elapsed("recordCopy", from: write)
            let refresh = clock.systemUptime
            dashboard.reload()
            await drain(library)
            manager.root.layoutSubtreeIfNeeded()
            elapsed("refreshAfterCopy", from: refresh)
            XCTAssertEqual(dashboard.currentSummary.total, 100002 + i)
            manager.showLibrary(category: "custom")
            await drain(library)
        }
        let since = Calendar.current.startOfDay(for: Date().addingTimeInterval(-7 * 86400))
        for i in 0..<8 {
            let start = clock.systemUptime
            let report = try repository.usage(since: since, end: Date())
            let values = (report.total, report.copies, report.ranks.count)
            elapsed("storedSummary", from: start)
            XCTAssertEqual(values.0, 100009 + i)
            XCTAssertEqual(values.1, values.0)
            XCTAssertEqual(values.2, 101)
            try repository.recordUsage(entry, kind: .copy, date: Date())
        }
    }
}
#endif
