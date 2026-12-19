import XCTest
@testable import PromptInjector

extension CompanionStoreTests {
    func testImportEditDeleteAndConditionalScope() async throws {
        let store = try CompanionStore(url: url)
        try await store.memory(.importMemory("  默认简体中文\n尽量精炼  "))
        try await store.memory(.importMemory("阅读论文时，先展示原文"))
        let list = try await store.memories()
        XCTAssertEqual(list.count, 2)
        let id = try await newSession(store)
        let turn = try await store.start(sessionID: id, prompt: "下周计划", retry: false)
        let context = try await store.context(for: turn, budget: 200)
        XCTAssertEqual(context.memories.map(\.text), ["默认简体中文\n尽量精炼"])
        let scoped = try await newSession(store)
        let paper = try await store.start(sessionID: scoped, prompt: "分析这篇论文", retry: false)
        let active = try await store.context(for: paper, budget: 200)
        XCTAssertEqual(active.memories, list)
        try await store.memory(.editMemory(list[0], "读论文时提供中英对照"))
        do {
            try await store.memory(.deleteMemory(list[0]))
            XCTFail("Stale selection removed a newer preference")
        } catch CompanionStoreError.changed {}
        try await store.memory(.deleteMemory(list[1]))
        let reopened = try await CompanionStore(url: url).memories()
        XCTAssertEqual(reopened.map(\.text), ["读论文时提供中英对照"])
        XCTAssertEqual(reopened.first?.version, 2)
    }

    func testSpecificPreferenceCannotFollowTranslationIntoUnrelatedSubject() async throws {
        let store = try CompanionStore(url: url)
        try await store.memory(.importMemory("翻译论文时提供中英对照"))
        let session = try await newSession(store)
        try await completed(store, session, "翻译论文")
        let menu = try await store.start(sessionID: session, prompt: "翻译这个菜单", retry: false)
        let context = try await store.context(for: menu, budget: 1000)
        XCTAssertTrue(context.memories.isEmpty)
    }

    func testRejectedMemoryHasNoPartialWrites() async throws {
        let store = try CompanionStore(url: url)
        try await store.memory(.importMemory("Answer in English"))
        for invalid in [" answer in English. ", "密码=something", "x@example.org", " ", String(repeating: "a", count: 4001)] {
            do {
                try await store.memory(.importMemory(invalid))
                XCTFail("Accepted invalid preference")
            } catch is CompanionStoreError {}
        }
        let list = try await store.memories()
        XCTAssertEqual(list.map(\.text), ["Answer in English"])
    }

    func testNewTopicInSameSessionOverridesPreviousSubject() async throws {
        let store = try CompanionStore(url: url)
        try await store.memory(.importMemory("翻译论文时提供中英对照"))
        let id = try await newSession(store)
        try await completed(store, id, "请翻译论文")
        let menu = try await store.start(sessionID: id, prompt: "翻译这份菜单", retry: false)
        let ctx = try await store.context(for: menu, budget: 400)
        XCTAssertTrue(ctx.memories.isEmpty)
    }
}
