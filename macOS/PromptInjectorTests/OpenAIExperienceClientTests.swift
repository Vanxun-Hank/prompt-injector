import XCTest
@testable import PromptInjector

private final class OpenAIProtocol: URLProtocol {
    static var respond: ((URLRequest) throws -> (Int, Data))!
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let (status, data) = try Self.respond(request)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": request.url?.host == "api.openai.com" ? "application/json" : request.url?.pathExtension == "html" ? "text/html" : "text/plain"])!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data); client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

final class OpenAIExperienceClientTests: XCTestCase {
    var session: URLSession!
    let candidateJSON = """
    {"title":"先复现再修复","summary":"问题能复现时","explanation":"仅针对可复现的问题，先写失败测试固定行为。","prompt":"若问题可复现，先添加最小失败测试，验证失败，再修复并重跑。","categoryID":"debugging","newCategoryName":null}
    """
    override func setUp() {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [OpenAIProtocol.self]
        session = URLSession(configuration: config)
    }
    override func tearDown() { session.invalidateAndCancel(); session = nil; OpenAIProtocol.respond = nil }
    func response(_ content: String, finish: String = "stop") throws -> Data {
        try JSONSerialization.data(withJSONObject: ["status": finish == "stop" ? "completed" : "incomplete", "output": [["type": "reasoning"], ["type": "message", "role": "assistant", "content": [["type": "output_text", "text": content]]]]])
    }
    func testRequestContainsCurrentCategoriesExactInputJSONAndNoTools() throws {
        let client = OpenAIExperienceClient(session: session, key: { "test-only-key" })
        let raw = "仅在可复现时，先写测试。\n\"引号\"😀", source = "署名 / https://example.com/?a=1&b=2"
        let categories = PromptCategory.initial + [.init(id: "sixth", name: "学习", symbol: "folder")]
        let request = try client.request(experience: raw, source: source, categories: categories)
        XCTAssertEqual(request.url?.absoluteString, "https://api.openai.com/v1/responses")
        XCTAssertEqual(request.httpMethod, "POST"); XCTAssertEqual(request.timeoutInterval, 180)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-only-key")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(body["model"] as? String, OpenAIWeeklyClient.model)
        XCTAssertEqual((body["reasoning"] as? [String: String])?["effort"], "medium")
        XCTAssertEqual((body["text"] as? [String: [String: Any]])?["format"]?["type"] as? String, "json_schema")
        XCTAssertEqual(body["store"] as? Bool, false)
        XCTAssertNil(body["tools"])
        let messages = try XCTUnwrap(body["input"] as? [[String: String]])
        XCTAssertEqual(body["instructions"] as? String, OpenAIExperienceClient.systemPrompt)
        XCTAssertTrue(OpenAIExperienceClient.systemPrompt.contains("先说明再做"))
        XCTAssertTrue(OpenAIExperienceClient.systemPrompt.contains("原文明示要确认"))
        let input = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(XCTUnwrap(messages.last?["content"]).utf8)) as? [String: Any])
        XCTAssertEqual(input["originalExperience"] as? String, raw); XCTAssertEqual(input["source"] as? String, source)
        XCTAssertEqual((input["categories"] as? [[String: String]])?.last?["id"], "sixth")
    }
    func testSuccessfulHTTPResponseValidatesAllFieldsAndIgnoresReasoning() async throws {
        let data = try response(candidateJSON)
        OpenAIProtocol.respond = { _ in XCTAssertFalse(Thread.isMainThread); return (200, data) }
        let client = OpenAIExperienceClient(session: session, key: { "test-only-key" })
        let result = try await client.generate(experience: "仅在问题能复现时，先写失败测试再修复。", source: "本人", categories: PromptCategory.initial)
        XCTAssertEqual(result.title, "先复现再修复"); XCTAssertEqual(result.categoryID, "debugging")
        XCTAssertFalse(result.prompt.isEmpty); XCTAssertFalse(result.explanation.isEmpty); XCTAssertFalse(result.summary.isEmpty)
        let draft = EditorDraft(entry: GenerationTests().entry(), original: nil, candidate: result)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(draft), as: UTF8.self).contains("模拟思考"))
    }
    func testKeyFileImportRefusesInvalidOrLinkedInputWithoutConsumingIt() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("key.txt"), link = dir.appendingPathComponent("link.txt")
        for value in ["请在此输入", "\n ", String(repeating: "x", count: 1025)] {
            let data = Data(value.utf8); try data.write(to: file)
            XCTAssertThrowsError(try OpenAIKeychain.importFile(file))
            XCTAssertEqual(try Data(contentsOf: file), data)
        }
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        XCTAssertThrowsError(try OpenAIKeychain.importFile(link))
    }
    func testHTTPFailureTimeoutAndTruncatedOrEmptyResponsesAreRejected() async throws {
        let client = OpenAIExperienceClient(session: session, key: { "test-only-key" })
        for status in [401, 402, 429, 500] {
            OpenAIProtocol.respond = { _ in (status, Data("sensitive error body".utf8)) }
            do { _ = try await client.generate(experience: "经验", source: "", categories: PromptCategory.initial); XCTFail("HTTP failure accepted") }
            catch GenerationFailure.http(let code) { XCTAssertEqual(code, status) }
        }
        OpenAIProtocol.respond = { _ in throw URLError(.timedOut) }
        do { _ = try await client.generate(experience: "经验", source: "", categories: PromptCategory.initial); XCTFail("Timeout accepted") }
        catch let error as URLError { XCTAssertEqual(error.code, .timedOut) }
        for data in [try response(candidateJSON, finish: "length"), try response(" "), Data("{}".utf8), Data("not JSON".utf8)] {
            XCTAssertThrowsError(try OpenAIExperienceClient.responseText(data))
        }
        XCTAssertThrowsError(try client.request(experience: " ", source: "", categories: []))
        XCTAssertThrowsError(try client.request(experience: String(repeating: "字", count: 60001), source: "", categories: []))
    }
    private func body(_ request: URLRequest) throws -> [String: Any] {
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }; var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable { let n = stream.read(&buffer, maxLength: buffer.count); if n <= 0 { break }; data.append(buffer, count: n) }
        }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
    func testDirectFetchHasNoAPIKeyAndIdentifyPreservesExactQuotes() async throws {
        let client = OpenAIExperienceClient(session: session, key: { "fixture-key" }, publicHost: { _ in true }, verifiedPeer: { _ in true }), raw = "仅可复现时先测试。"
        OpenAIProtocol.respond = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://example.com/article")
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            return (200, Data(raw.utf8))
        }
        let fetched = try await client.fetch(URL(string: "https://example.com/article")!); XCTAssertEqual(fetched, raw)
        OpenAIProtocol.respond = { request in
            let body = try self.body(request)
            XCTAssertNil(body["tools"]); XCTAssertNotNil(body["text"])
            let messages = try XCTUnwrap(body["input"] as? [[String: String]])
            let input = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(XCTUnwrap(messages[0]["content"]).utf8)) as? [String: Any])
            XCTAssertEqual(input["originalText"] as? String, raw)
            XCTAssertEqual(input["sourceUnits"] as? [String], [raw]); XCTAssertEqual(input["numbered"] as? Bool, false)
            return (200, try self.response("{\"experiences\":[{\"title\":\"先测试\",\"original\":\"仅可复现时先测试。\"}]}"))
        }
        let items = try await client.identify(fetched); XCTAssertEqual(items.first?.original, raw)
        OpenAIProtocol.respond = { _ in (404, Data("private error".utf8)) }
        do { _ = try await client.fetch(URL(string: "https://example.com/missing")!); XCTFail("Unavailable page accepted") }
        catch GenerationFailure.fetchUnavailable { }
    }
    func testDiscussionSendsOnlyCurrentHistoryAndOrganizeSendsFreshCategoriesAndDiscussion() async throws {
        let client = OpenAIExperienceClient(session: session, key: { "fixture-key" }, publicHost: { _ in true }, verifiedPeer: { _ in true })
        let context = "全篇仅适用于能稳定复现的问题。\n仅可复现时先测试。"
        var item = ExperienceItem(title: "先验证", original: "仅可复现时先测试。")
        item.messages = [.init(role: .user, content: "为什么？"), .init(role: .assistant, content: "先固定问题。"), .init(role: .user, content: "请保留这个前提。")]
        OpenAIProtocol.respond = { request in
            let body = try self.body(request), messages = try XCTUnwrap(body["input"] as? [[String: String]])
            XCTAssertNil(body["tools"]); XCTAssertNil(body["text"])
            let input = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(XCTUnwrap(messages[0]["content"]).utf8)) as? [String: Any])
            XCTAssertEqual(input["originalContext"] as? String, context)
            XCTAssertEqual(Array(messages.suffix(3)).compactMap { $0["content"] }, item.messages.map(\.content))
            return (200, try self.response("原文的条件必须保留。"))
        }
        let reply = try await client.discuss(item, source: "本人", context: context); XCTAssertEqual(reply, "原文的条件必须保留。")
        OpenAIProtocol.respond = { request in
            let body = try self.body(request), messages = try XCTUnwrap(body["input"] as? [[String: String]])
            let input = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(XCTUnwrap(messages[0]["content"]).utf8)) as? [String: Any])
            XCTAssertNil(input["discussion"], "V6 generation must not revive legacy chat requirements")
            XCTAssertEqual(input["originalContext"] as? String, context)
            XCTAssertEqual((input["categories"] as? [[String: String]])?.last?["id"], "live-sixth")
            return (200, try self.response(self.candidateJSON))
        }
        _ = try await client.organize(item, source: "本人", context: context, categories: PromptCategory.initial + [.init(id: "live-sixth", name: "新增类", symbol: "folder")])
    }
    func testPublicHTMLUsesArticleTextAndFailsClosedForAmbiguousOrUnverifiedPages() async throws {
        let url = URL(string: "https://example.com/article.html")!
        let client = OpenAIExperienceClient(session: session, key: { XCTFail("Key requested for source"); return "" },
                                            publicHost: { _ in true }, verifiedPeer: { _ in true })
        OpenAIProtocol.respond = { request in
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            return (200, Data("<html><body><nav>菜单</nav><article><p>第一段</p><p>第二段</p></article></body></html>".utf8))
        }
        let blocked = OpenAIExperienceClient(session: session, key: { "fixture-key" }, publicHost: { _ in true }, verifiedPeer: { _ in false })
        do { _ = try await blocked.fetch(url); XCTFail("Unverified source peer accepted") } catch GenerationFailure.fetchUnavailable {}
        let article = try await client.fetch(url)
        XCTAssertEqual(article, "第一段\n第二段")
        OpenAIProtocol.respond = { _ in (200, Data("<html><body><article>原帖</article><article>回复</article></body></html>".utf8)) }
        do { _ = try await client.fetch(url); XCTFail("Mixed authors accepted") } catch GenerationFailure.fetchUnavailable {}
        for address in ["127.0.0.1", "10.2.3.4", "192.168.1.2", "169.254.169.254", "::1", "fc00::1", "::ffff:127.0.0.1"] {
            XCTAssertFalse(PublicPageNetwork.publicAddress(address))
        }
    }

    func testSocialFetchDoesNotAttributeRepliesToTheLinkedAuthor() async throws {
        let post = "1. 保留适用条件。2. 真实运行检查。"
        let markdown = "# X 上的作者：“\(post)”\n\n- \(post)\n- 回复：把所有要求一律变成必须执行。"
        OpenAIProtocol.respond = { _ in (200, Data(markdown.utf8)) }
        let client = OpenAIExperienceClient(session: session, key: { "fixture-key" }, publicHost: { _ in true }, verifiedPeer: { _ in true })
        let result = try await client.fetch(URL(string: "https://x.com/author/status/1")!)
        XCTAssertEqual(result, post)
    }
}
