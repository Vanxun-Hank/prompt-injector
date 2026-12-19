import XCTest
@testable import PromptInjector

private final class CompanionHTTPStub: URLProtocol {
    static var handler: ((URLRequest) throws -> (Int, String))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            guard let handler = Self.handler else { throw URLError(.badServerResponse) }
            let (status, payload) = try handler(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            for byte in payload.utf8 { client?.urlProtocol(self, didLoad: Data([byte])) }
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

private actor CompanionText {
    var text = ""
    func append(_ value: String) { text += value }
}

final class CompanionAPITests: XCTestCase {
    private let turn = CompanionTurn(sessionID: "A", id: "T", attemptID: "R", prompt: "当前问题")
    private let part = "data: {\"type\":\"response.output_text.delta\",\"sequence_number\":2,\"delta\":\"试验🖋\"}\r\n\r\n"
    private let done = "data: {\"type\":\"response.completed\",\"sequence_number\":3,\"response\":{\"status\":\"completed\"}}\n\n"
    private func api() -> CompanionOpenAI {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CompanionHTTPStub.self]
        return CompanionOpenAI(key: { "fixture" }, configuration: config)
    }
    override func tearDown() { CompanionHTTPStub.handler = nil; super.tearDown() }

    func testStreamWireOrderAndPrivacy() async throws {
        let result = CompanionText()
        let stream = ": heartbeat\r\n\r\nevent: response.output_text.delta\r\n" + part + part + done
        CompanionHTTPStub.handler = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.openai.com/v1/responses")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
            return (200, stream)
        }
        let api = api()
        let request = try api.request(instructions: "rules", messages: [["role":"user","content":"hello"]], stream: true)
        let payload = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(payload["store"] as? Bool, false)
        XCTAssertEqual(payload["stream"] as? Bool, true)
        XCTAssertNil(payload["tools"])
        try await api.chat(turn, context: .init()) { await result.append($0) }
        let text = await result.text
        XCTAssertEqual(text, "试验🖋")
    }
    func testIncompleteOrMalformedStreamNeverReportsSuccess() async {
        let api = api()
        for body in [part, done, "data: bad\n\n", part + "data: {\"type\":\"response.output_text.done\"}\n\n",
                     part + done.replacingOccurrences(of: ":3,", with: ":4,"),
                     part + "data: {\"type\":\"response.failed\"}\n\n",
                     part + "data: {\"type\":\"response.incomplete\"}\n\n"] {
            CompanionHTTPStub.handler = { _ in (200, body) }
            do {
                try await api.chat(turn, context: .init()) { _ in }
                XCTFail("Expected stream failure")
            } catch { XCTAssertTrue(error is CompanionFailure, "\(error)") }
        }
    }
    func testQuotaAndRateLimitRemainDistinctAndNeverEchoPayload() async {
        let api = api()
        for (status, code, expected) in [(401, "invalid_api_key", "无效"), (429,"credit_balance_exhausted","余额"),
                                         (429,"insufficient_quota","余额"), (429,"rate_limit_exceeded","过多"), (503,"","503")] {
            CompanionHTTPStub.handler = { _ in (status, "{\"error\":{\"code\":\"\(code)\",\"message\":\"secret\"}}") }
            do {
                try await api.chat(turn, context: .init()) { _ in }
                XCTFail()
            } catch {
                XCTAssertTrue(error.localizedDescription.contains(expected))
                XCTAssertFalse(error.localizedDescription.contains("secret"))
            }
        }
    }
    func testNonStreamingResponses() async throws {
        let api = api()
        let job = CompanionCompaction(sessionID: "A", boundary: nil, previous: "", turns: [turn])
        func respond(_ content: String) {
            CompanionHTTPStub.handler = { _ in
                let body = try JSONSerialization.data(withJSONObject: ["status":"completed","output":[
                    ["type":"message","role":"assistant","content":[["type":"output_text","text":content]]]]])
                return (200, String(decoding: body, as: UTF8.self))
            }
        }
        respond("先翻译。")
        let summary = try await api.summarize(job)
        XCTAssertEqual(summary, "先翻译。")
        respond(#"{"proposals":[{"text":"译文在前","sources":["T"],"replaces":[],"conflict":null}]}"#)
        let proposals = try await api.extract(.init(dream: false, revision: 0, cursor: 0, through: 1, turns: [turn], memories: []))
        XCTAssertEqual(proposals.first?.sources, ["T"])
    }

    func testRefusalIsShownButNotAcceptedAsLearnableCompletion() async throws {
        let response = part.replacingOccurrences(of: "output_text.delta", with: "refusal.delta") + done
        CompanionHTTPStub.handler = { _ in (200, response) }
        let received = CompanionText()
        do {
            try await api().chat(turn, context: .init()) { await received.append($0) }
            XCTFail("Refused output must not be treated as an answer")
        } catch { XCTAssertEqual(error as? CompanionFailure, .refused) }
        let value = await received.text
        XCTAssertEqual(value, "试验🖋")
    }
}
