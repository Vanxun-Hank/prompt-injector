import AppKit
import XCTest
@testable import PromptInjector

final class WeeklyDigestTests: XCTestCase {
    private let clock = ISO8601DateFormatter()
    private var period: WeeklyPeriod {
        .previous(to: clock.date(from: "2026-11-24T02:00:00Z")!, timeZone: TimeZone(identifier: "Asia/Hong_Kong")!)
    }

    func testWeekUsesPublicationDateAndCanonicalTopicNotBumpOrTrackingFragment() throws {
        XCTAssertEqual(period.id, "2026-11-16")
        XCTAssertTrue(period.contains(clock.date(from: "2026-11-15T16:00:00Z")!))
        XCTAssertFalse(period.contains(clock.date(from: "2026-11-22T16:00:00Z")!))
        let xml = """
        <feed xmlns="http://www.w3.org/2005/Atom">
          <entry><title>复现后再修</title><link rel="alternate" href="https://www.v2ex.com/t/101#reply9"/>
          <published>2026-11-17T15:50:00Z</published><content type="html"><![CDATA[<p>先复现问题，再保留满足条件的日志。</p><script>omit</script>]]></content></entry>
          <entry><title>今天顶上来的旧帖</title><link href="https://v2ex.com/t/102"/>
          <published>2026-11-01T00:00:00Z</published><updated>2026-11-17T09:00:00Z</updated><content>旧帖方法</content></entry>
          <entry><title>第三方链接</title><link href="https://v2ex.com.example.org/t/103"/>
          <published>2026-11-17T00:00:00Z</published><content>不能变成候选链接</content></entry>
        </feed>
        """
        let posts = try V2EXWeeklySource.parse(Data(xml.utf8))
        XCTAssertEqual(posts.count, 2)
        let selected = WeeklyCandidate.shortlist(posts + posts, in: period)
        XCTAssertEqual(selected.map(\.id), ["v2ex:101"])
        XCTAssertEqual(selected.first?.url.absoluteString, "https://www.v2ex.com/t/101")
        XCTAssertEqual(selected.first?.body, "先复现问题，再保留满足条件的日志。")
        XCTAssertThrowsError(try V2EXWeeklySource.parse(Data("<html>blocked</html>".utf8)))
    }

    func testResponsesUsesStrictSchemaAndAcceptsZeroOrGroundedCardsOnly() throws {
        let candidates = [post(1), post(2)]
        let categories = PromptCategory.initial
        let client = OpenAIWeeklyClient(key: { "fixture-key" })
        let request = try client.request(candidates: candidates, categories: categories, period: period)
        XCTAssertEqual(request.url?.absoluteString, "https://api.openai.com/v1/responses")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(body["store"] as? Bool, false)
        let tool = try XCTUnwrap((body["tools"] as? [[String: Any]])?.first)
        XCTAssertEqual(tool["type"] as? String, "web_search")
        XCTAssertEqual((tool["filters"] as? [String: [String]])?["allowed_domains"], ["reddit.com", "x.com", "twitter.com"])
        XCTAssertEqual(body["max_tool_calls"] as? Int, 6)
        let format = try XCTUnwrap((body["text"] as? [String: Any])?["format"] as? [String: Any])
        XCTAssertEqual(format["strict"] as? Bool, true)

        func decode(_ rows: [[String: String]], status: String = "completed") throws -> [WeeklyCard] {
            let input = try JSONSerialization.data(withJSONObject: ["cards": rows])
            let data = try JSONSerialization.data(withJSONObject: [
                "status": status, "output": [["type": "reasoning"], ["type": "web_search_call", "status": "completed", "action": ["type": "search"]], ["type": "message", "role": "assistant", "content": [
                    ["type": "output_text", "text": String(decoding: input, as: UTF8.self)]
                ]]]
            ])
            return try OpenAIWeeklyClient.decode(data, candidates: candidates, categories: categories, period: period)
        }

        let row = ["candidateID": "v2ex:1", "categoryID": "debugging", "topic": "最小重现",
                   "title": "先做最小重现", "summary": "在修补代码前收集证据", "action": "先写一个稳定失败的用例",
                   "evidence": candidates[0].body]
        XCTAssertEqual(try decode([]), [])
        XCTAssertEqual(try decode([row]).first?.url, candidates[0].url)
        var another = row
        another["candidateID"] = "v2ex:2"
        XCTAssertThrowsError(try decode([row, another]))
        XCTAssertThrowsError(try decode([row, row, row, row]))
        another["topic"] = "第二种检查"
        XCTAssertEqual(try decode([row, another]).count, 2)
        XCTAssertThrowsError(try decode([row], status: "incomplete"))
        for (key, badValue) in [("categoryID", "invented"), ("candidateID", "v2ex:404"), ("evidence", "输入里完全没有的文字不能算依据")] {
            var invalid = row; invalid[key] = badValue
            XCTAssertThrowsError(try decode([invalid]))
        }
    }

    func testRateLimitAndQuotaHaveDistinctFeedback() {
        let quota = Data(#"{"error":{"code":"insufficient_quota","message":"do not show this"}}"#.utf8)
        let rate = Data(#"{"error":{"code":"rate_limit_exceeded"}}"#.utf8)
        guard case .openAIQuota = OpenAIWeeklyClient.failure(for: 429, body: quota),
              case .openAIRateLimit = OpenAIWeeklyClient.failure(for: 429, body: rate) else {
            return XCTFail("Expected locally classified OpenAI failures")
        }
        XCTAssertFalse(OpenAIWeeklyClient.failure(for: 429, body: quota).localizedDescription.contains("do not show"))
    }

    func testPublicSearchCardsRequireOriginalPostAndToolEvidenceInIssueWeek() throws {
        let original = "https://www.reddit.com/r/codex/comments/abcd123/specific_workflow/"
        let row: [String: String] = [
            "postURL": original, "publishedAt": "2026-11-20T15:00:00Z", "categoryID": "coding", "topic": "测试顺序",
            "title": "按层跑测试", "summary": "快速确认代码改动的行为", "action": "先运行受改动影响的测试",
            "evidence": "Start with the smallest deterministic test that covers the change."
        ]
        func decode(_ row: [String: String], opened: String?) throws -> [WeeklyCard] {
            let text = String(decoding: try JSONSerialization.data(withJSONObject: ["cards": [row]]), as: UTF8.self)
            var items: [[String: Any]] = [
                ["type": "message", "role": "assistant", "content": [["type": "output_text", "text": text]]]
            ]
            if let opened { items.append(["type": "web_search_call", "status": "completed", "action": ["type": "open_page", "url": opened]]) }
            let data = try JSONSerialization.data(withJSONObject: ["status": "completed", "output": items])
            return try OpenAIWeeklyClient.decode(data, candidates: [], categories: PromptCategory.initial, period: period)
        }
        let picked = try decode(row, opened: original)
        XCTAssertEqual(picked.first?.url.absoluteString, "https://www.reddit.com/r/codex/comments/abcd123/")
        XCTAssertEqual(picked.first?.platform, "Reddit")
        XCTAssertThrowsError(try decode(row, opened: nil))
        var invalid = row
        invalid["publishedAt"] = "2026-11-23T00:00:00Z"
        XCTAssertThrowsError(try decode(invalid, opened: original))
        invalid = row; invalid["postURL"] = "https://reddit.com.example.org/r/codex/comments/abcd123/"
        XCTAssertThrowsError(try decode(invalid, opened: invalid["postURL"]))

        let stamp = clock.date(from: row["publishedAt"]!)!
        let snowflake = (UInt64(stamp.timeIntervalSince1970 * 1_000) - 1_288_834_974_657) << 22
        let x = "https://x.com/example/status/\(snowflake)"
        var xPost = row; xPost["postURL"] = x
        XCTAssertEqual(try decode(xPost, opened: x).first?.published, stamp)
        xPost["publishedAt"] = "2026-11-21T15:00:00Z"
        XCTAssertThrowsError(try decode(xPost, opened: x))
    }

    func testPersistentClaimAndOlderIssueSurviveFailedSelectionAndRestart() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("library.sqlite3")
        let library = PromptLibrary(repository: SQLitePromptRepository(url: url, seed: { [] }))
        let old = WeeklyPeriod.previous(to: period.start, timeZone: TimeZone(identifier: "Asia/Hong_Kong")!)
        let earlier = WeeklyIssue(period: old, cards: [])
        let firstClaim = try await library.claimWeeklyDigest(old)
        XCTAssertTrue(firstClaim)
        try await library.publishWeeklyDigest(earlier)

        let refresh = WeeklyDigestRefresh(source: StaticWeeklySource(posts: [post(1)]), selector: BrokenWeeklySelector())
        do {
            _ = try await refresh.update(period: period, library: library)
            XCTFail("The simulated model failure should be reported")
        } catch WeeklyDigestFailure.invalidSelection {}

        let reopened = PromptLibrary(repository: SQLitePromptRepository(url: url, seed: { [] }))
        let state = try await reopened.weeklyDigestState()
        XCTAssertEqual(state.issue, earlier)
        XCTAssertEqual(state.attemptedPeriod, period.id)
        let secondClaim = try await reopened.claimWeeklyDigest(period)
        XCTAssertFalse(secondClaim)
        do {
            try await reopened.publishWeeklyDigest(earlier)
            XCTFail("A late result must not overwrite the newer week")
        } catch WeeklyDigestFailure.staleIssue {}
        let next = WeeklyPeriod.previous(to: period.end + 8 * 86_400, timeZone: TimeZone(identifier: "Asia/Hong_Kong")!)
        let empty = WeeklyDigestRefresh(source: StaticWeeklySource(posts: []), selector: EmptyWeeklySelector())
        let updated = try await empty.update(period: next, library: reopened)
        XCTAssertEqual(updated, WeeklyIssue(period: next, cards: []))
        let final = try await library.weeklyDigestState()
        XCTAssertEqual(final.issue, updated)
        let later = WeeklyPeriod.previous(to: next.end + 8 * 86_400, timeZone: TimeZone(identifier: "Asia/Hong_Kong")!)
        async let first = library.claimWeeklyDigest(later)
        async let second = reopened.claimWeeklyDigest(later)
        let concurrent = try await [first, second]
        XCTAssertEqual(concurrent.filter { $0 }.count, 1)
        let afterClaim = try await reopened.weeklyDigestState()
        XCTAssertEqual(afterClaim.issue, updated)
        XCTAssertEqual(afterClaim.attemptedPeriod, later.id)
    }

    @MainActor func testReadingViewCentersOneFitsTwoAndScrollsThreeAtBothWidths() {
        for width: CGFloat in [820, 1_160] {
            let view = WeeklyPicksView(frame: NSRect(x: 0, y: 0, width: width, height: 720))
            for count in 0...3 {
                view.display(WeeklyFixture.issue(period: period, count: count), categories: PromptCategory.initial)
                view.layoutSubtreeIfNeeded()
                XCTAssertEqual(view.cardViews.count, count)
                XCTAssertEqual(view.next.isHidden, count < 3)
                switch count {
                case 1: XCTAssertEqual(view.cardViews[0].frame.midX, width / 2, accuracy: 0.01)
                case 2: XCTAssertEqual(view.cardViews[1].frame.maxX, width, accuracy: 0.01)
                case 3:
                    view.move(toEnd: true, animated: false)
                    XCTAssertEqual(view.cardViews.last!.frame.maxX - view.scrollOffset, width, accuracy: 0.01)
                    view.move(toEnd: false, animated: false)
                    XCTAssertEqual(view.scrollOffset, 0, accuracy: 0.01)
                default: XCTAssertTrue(view.scroll.isHidden)
                }
            }
            var opened: URL?
            view.openSource = { opened = $0 }
            view.cardViews[0].source.performClick(nil)
            XCTAssertEqual(opened, view.cardViews[0].card.url)
        }
    }

    private func post(_ id: Int) -> WeeklyCandidate {
        .init(id: "v2ex:\(id)", url: URL(string: "https://www.v2ex.com/t/\(id)")!, published: period.start + 60,
              platform: "V2EX", title: "最小重现", body: "先写一个稳定失败的用例，再记录系统版本和当时的输入。")
    }
}

private struct BrokenWeeklySelector: WeeklySelecting {
    func checkAvailability() throws {}
    func selectWeeklyCards(from candidates: [WeeklyCandidate], categories: [PromptCategory], period: WeeklyPeriod) async throws -> [WeeklyCard] {
        throw WeeklyDigestFailure.invalidSelection
    }
}

private struct EmptyWeeklySelector: WeeklySelecting {
    func checkAvailability() throws {}
    func selectWeeklyCards(from candidates: [WeeklyCandidate], categories: [PromptCategory], period: WeeklyPeriod) async throws -> [WeeklyCard] { [] }
}
