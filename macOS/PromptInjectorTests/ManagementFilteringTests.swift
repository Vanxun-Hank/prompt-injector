import XCTest
import AppKit
@testable import PromptInjector

final class ManagementFilteringTests: XCTestCase {
    @MainActor func testChangingCategoryImmediatelyClearsOldRowsAndRejectsEarlierQueries() async throws {
        _ = NSApplication.shared
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let repo = SQLitePromptRepository(url: dir.appendingPathComponent("library.sqlite3")), library = PromptLibrary(repository: repo)
        let manager = ManagementWindowController(library: library)
        func settle() async { await withCheckedContinuation { c in library.flush { c.resume() } } }
        manager.showLibrary(category: "coding"); await settle()
        XCTAssertFalse(manager.root.libraryView.items.isEmpty)
        manager.showLibrary(category: "requirements")
        XCTAssertTrue(manager.root.libraryView.items.isEmpty, "Old category must not remain visible under a new filter")
        manager.showLibrary(category: "coding")
        manager.root.search.field.stringValue = "不存在的特定内容"
        manager.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        await settle()
        XCTAssertTrue(manager.root.libraryView.items.isEmpty)
        XCTAssertNil(manager.selectedEntry)
        XCTAssertTrue(manager.root.subtitle.stringValue.hasPrefix("0 条"))
        manager.window?.orderOut(nil)
    }
    @MainActor func testSupersededQueuedSearchesOnlyLoadTheFinalGrid() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = DiagnosticLog(directory: directory.appendingPathComponent("log"))
        let repo = SQLitePromptRepository(url: directory.appendingPathComponent("library.sqlite3"), logger: log)
        let gate = DispatchSemaphore(value: 0)
        repo.didOpen = { _ in _ = gate.wait(timeout: .now() + 3) }
        let library = PromptLibrary(repository: repo), manager = ManagementWindowController(library: library)
        let seed = try XCTUnwrap(PromptSeed.entries().first)
        for query in ["unused", "other", seed.title] {
            manager.root.search.field.stringValue = query
            manager.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        }
        gate.signal()
        await withCheckedContinuation { c in library.flush { c.resume() } }
        XCTAssertEqual(manager.root.libraryView.presentation, .grid)
        XCTAssertEqual(manager.root.libraryView.items.map(\.summary.id), [seed.id])
        XCTAssertNil(manager.selectedEntry)
        log.flush()
        let lines = try String(contentsOf: log.directoryURL.appendingPathComponent("events.jsonl"), encoding: .utf8)
        XCTAssertEqual(lines.split(separator: "\n").filter { $0.contains("\"stage\":\"management-list\"") }.count, 1)
    }

}
