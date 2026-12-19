import XCTest
@testable import PromptInjector

final class QwenTranscriptionTests: XCTestCase {
    private let policy = #"{"data":{"upload_host":"https://fixture.oss-cn-beijing.aliyuncs.com","upload_dir":"private","oss_access_key_id":"fixture","signature":"signature","policy":"policy"}}"#
    private let pending = #"{"output":{"task_id":"test","task_status":"PENDING"}}"#
    private let complete = #"{"output":{"task_id":"test","task_status":"SUCCEEDED","results":[{"subtask_status":"SUCCEEDED","transcription_url":"https://fixture.oss-cn-beijing.aliyuncs.com/result"}]}}"#
    private let sample = Data("synthetic".utf8)
    private func client(_ send: @escaping QwenTranscription.Transport) throws -> QwenTranscription {
        try QwenTranscription(credential: QwenCredential(host: "ws-test.cn-beijing.maas.aliyuncs.com",
            key: "sk-ws-A.example.only.synthetic"), interval: .zero, send: send)
    }

    func testASRUsesWorkspaceOnlyForAuthAndPrivateAudio() async throws {
        var requests: [URLRequest] = []
        var responses = [policy, "", pending, pending, complete, #"{"transcripts":[{"text":" 早上好 "}]}"#]
        let service = try client { req in
            requests.append(req)
            guard !responses.isEmpty else { throw VoiceFailure.invalidResponse }
            return (Data(responses.removeFirst().utf8), 200)
        }
        let text = try await service.run(sample)
        XCTAssertEqual(text, "早上好")
        XCTAssertEqual(requests.count, 6)
        for (i, request) in requests.enumerated() {
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization") != nil, ![1,5].contains(i))
            if ![1,5].contains(i) { XCTAssertEqual(request.url?.host, "ws-test.cn-beijing.maas.aliyuncs.com") }
        }
        let form = String(decoding: try XCTUnwrap(requests[1].httpBody), as: UTF8.self)
        XCTAssertTrue(form.contains("synthetic\r\n--"))
        XCTAssertTrue(form.contains("x-oss-object-acl\"\r\n\r\nprivate"))
        let submit = String(decoding: try XCTUnwrap(requests[2].httpBody), as: UTF8.self)
        XCTAssertTrue(submit.contains(QwenTranscription.model))
        XCTAssertTrue(submit.contains("file_urls"))
        XCTAssertEqual(requests[2].value(forHTTPHeaderField: "X-DashScope-OssResourceResolve"), "enable")
        XCTAssertEqual(requests[3].url?.path, "/api/v1/tasks/test")
    }

    func testUnsafeOrFailedJobsAndSilence() async throws {
        for (steps, error) in [
            ([policy.replacingOccurrences(of: "aliyuncs.com", with: "aliyuncs.com.example")], VoiceFailure.invalidResponse),
            ([policy, "", pending, complete.replacingOccurrences(of: "https:", with: "http:")], .invalidResponse),
            ([policy, "", pending, #"{"output":{"task_id":"test","task_status":"FAILED"}}"#], .request("job", 0)),
            ([policy, "", pending, complete, #"{"transcripts":[]}"#], .silent)
        ] {
            var sequence = steps
            let service = try client { _ in
                guard !sequence.isEmpty else { XCTFail(); throw VoiceFailure.invalidResponse }
                return (Data(sequence.removeFirst().utf8), 200)
            }
            do { _ = try await service.run(sample); XCTFail() }
            catch let actual as VoiceFailure { XCTAssertEqual(actual, error) }
        }
    }

    func testCancellationAfterPolicyPreventsUpload() async throws {
        let service = try client { request in
            XCTAssertEqual(request.httpMethod, "GET")
            withUnsafeCurrentTask { $0?.cancel() }
            return (Data(self.policy.utf8), 200)
        }
        let job = Task { try await service.run(sample) }
        do { _ = try await job.value; XCTFail() } catch is CancellationError {}
    }
}
