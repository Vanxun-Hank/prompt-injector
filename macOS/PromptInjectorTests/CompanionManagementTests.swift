import AppKit
import XCTest
@testable import PromptInjector

@MainActor final class CompanionManagementTests: XCTestCase {
    func testSidebarRestoresChatOnlyWhenSelectionSucceeds() async throws {
        _ = NSApplication.shared
        let manager = ManagementWindowController(library: PromptLibrary(entries: []))
        let root = manager.root
        let model = CompanionModel()
        let surface = CompanionSurface(model: model)
        let history = [CompanionHistory(id: "a", title: "上次的问题")]
        model.state = .init(sessionID: "b", history: history)
        manager.requestCompanion = { [weak root] in root?.companion.bind(model) }
        var resumes = 0
        root.companion.resume = { resumes += 1 }
        var actions: [CompanionAction] = []
        model.perform = { [weak model] action in actions.append(action); model?.state.busy = true }
        root.chats.onPress?()
        root.layoutSubtreeIfNeeded()
        XCTAssertTrue(root.chats.selected)
        XCTAssertFalse(root.all.selected)
        XCTAssertFalse(root.companion.isHidden)
        XCTAssertTrue(root.libraryView.isHidden)
        XCTAssertFalse(surface.subviews.contains { $0 is CompanionLibraryView || $0 is LogoView })
        let row = try XCTUnwrap(root.companion.content.historyButtons.first)
        row.onPress?()
        XCTAssertEqual(actions, [.open("a")])
        XCTAssertEqual(resumes, 0)
        model.state = .init(sessionID: "b", history: history, error: "读取失败")
        XCTAssertEqual(resumes, 0)
        row.onPress?()
        let turn = CompanionTurn(sessionID: "a", id: "t", attemptID: "attempt", prompt: "上次的问题", status: .completed)
        model.state = .init(sessionID: "a", turns: [turn], history: history)
        XCTAssertEqual(resumes, 1)
        XCTAssertEqual(surface.transcript.rows.first?.turn?.id, "t")
        root.all.onPress?()
        root.layoutSubtreeIfNeeded()
        XCTAssertTrue(root.companion.isHidden)
        XCTAssertTrue(root.all.selected)
        XCTAssertFalse(root.chats.selected)
    }

    func testManagementEditSurvivesNavigationAndSavesToSharedStore() async throws {
        _ = NSApplication.shared
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try CompanionStore(url: dir.appendingPathComponent("chat.sqlite3"))
        let runtime = CompanionCoordinator(store: store, api: CompanionPreviewAPI(), autoSchedule: false)
        try await runtime.restore()
        let manager = ManagementWindowController(library: PromptLibrary(entries: []))
        let root = manager.root
        manager.requestCompanion = { [weak root] in root?.companion.bind(runtime.model) }
        root.memories.onPress?()
        root.layoutSubtreeIfNeeded()
        let page = root.companion.content
        XCTAssertTrue(root.memories.selected)
        XCTAssertTrue(root.memories.frame.maxY < root.categoryLabel.frame.minY)
        page.importButton.onPress?()
        page.editor.string = "默认先给译文"
        page.editor.didChangeText()
        root.chats.onPress?()
        root.layoutSubtreeIfNeeded()
        XCTAssertTrue(page.isHidden)
        root.memories.onPress?()
        root.layoutSubtreeIfNeeded()
        XCTAssertTrue(page.editing)
        XCTAssertEqual(page.editor.string, "默认先给译文")
        page.saveButton.onPress?()
        for _ in 0..<100 where runtime.model.state.busy { try await Task.sleep(for: .milliseconds(10)) }
        let saved = try await store.memories()
        XCTAssertEqual(saved.map(\.text), ["默认先给译文"])
        XCTAssertEqual(page.memoryButtons.count, 1)
        XCTAssertFalse(page.editing)
        XCTAssertFalse(manager.window?.isVisible ?? true)
    }
}
