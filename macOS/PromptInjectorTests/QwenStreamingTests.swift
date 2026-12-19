import Foundation
import XCTest
@testable import PromptInjector

final class QwenStreamingTests: XCTestCase {
    private func event(_ name: String = "result-generated", sentence: [String: Any] = [:]) -> [String: Any] {
        ["header": ["event": name, "task_id": "t"], "payload": ["output": ["sentence": sentence]]]
    }

    func testOnlyFinalSentencesInOrderWithRevisionsAndHeartbeats() throws {
        var state = StreamingTranscript()
        for sentence: [String: Any] in [
            ["heartbeat": true, "sentence_id": 0],
            ["sentence_id": 1, "text": "早", "sentence_end": false],
            ["sentence_id": 2, "text": "很好。", "sentence_end": true],
            ["sentence_id": 1, "text": "昨天", "sentence_end": true],
            ["sentence_id": 1, "text": "今天", "sentence_end": true],
            ["sentence_id": 2, "text": "很好。", "sentence_end": true]
        ] {
            XCTAssertNil(try state.accept(event(sentence: sentence), taskID: "t"))
        }
        XCTAssertEqual(try state.accept(event("task-finished"), taskID: "t"), "今天很好。")
    }

    func testNeverPublishFailedMismatchedSilentOrIncompleteJobs() throws {
        var state = StreamingTranscript()
        XCTAssertThrowsError(try state.accept(event("task-failed"), taskID: "t"))
        XCTAssertThrowsError(try state.accept(event("task-finished"), taskID: "other"))
        XCTAssertThrowsError(try state.accept(event("task-finished"), taskID: "t")) { XCTAssertEqual($0 as? VoiceFailure, .silent) }
        _ = try state.accept(event(sentence: ["sentence_id": 1, "sentence_end": true, "text": "好。"]), taskID: "t")
        _ = try state.accept(event(sentence: ["sentence_id": 2, "sentence_end": false, "text": "还有"]), taskID: "t")
        XCTAssertThrowsError(try state.accept(event("task-finished"), taskID: "t")) { XCTAssertEqual($0 as? VoiceFailure, .invalidResponse) }
    }

    @MainActor func testHandshakeBacklogAndShortTailSentOnceWithoutFiletrans() async throws {
        let audio = Data((0..<9702).map { UInt8($0 % 251) })
        let dictation = StreamingDictation { frames in
            var received = Data()
            for try await data in frames {
                XCTAssertLessThanOrEqual(data.count, 3200)
                received.append(data)
            }
            XCTAssertEqual(received, audio)
            return "结果"
        }
        dictation.append(audio.prefix(6400))
        let result = try await dictation.finish(audio) { _ in XCTFail(); return "" }
        XCTAssertEqual(result, "结果")
    }

    @MainActor func testDisconnectTimeoutAndBackpressureFallbackOnlyAfterConfirmation() async throws {
        for mode in ["disconnect", "timeout", "overflow"] {
            let audio = Data(repeating: 1, count: mode == "overflow" ? 3200 * 70 : 6400)
            var attempts = 0
            let dictation = StreamingDictation(timeout: .milliseconds(30)) { _ in
                if mode == "disconnect" { throw URLError(.networkConnectionLost) }
                try await Task.sleep(for: .seconds(10))
                return "unexpected"
            }
            dictation.append(audio)
            await Task.yield()
            XCTAssertEqual(attempts, 0)
            let result = try await dictation.finish(audio) { wav in
                attempts += 1
                XCTAssertEqual(String(decoding: wav.prefix(4), as: UTF8.self), "RIFF")
                XCTAssertEqual(wav.dropFirst(44), audio)
                return "备用"
            }
            XCTAssertEqual(result, "备用")
            do { _ = try await dictation.finish(audio) { _ in attempts += 1; return "" }; XCTFail() }
            catch is CancellationError {}
            XCTAssertEqual(attempts, 1)
        }
    }

    @MainActor func testCancellationAndSilenceNeverRetry() async throws {
        for mode in ["silent", "cancel"] {
            let dictation = StreamingDictation { _ in
                if mode == "silent" { throw VoiceFailure.silent }
                try await Task.sleep(for: .seconds(20))
                return "late"
            }
            let job = Task { try await dictation.finish(Data(repeating: 1, count: 6400)) { _ in XCTFail(); return "" } }
            if mode == "cancel" {
                try await Task.sleep(for: .milliseconds(10))
                dictation.cancel()
            }
            do { _ = try await job.value; XCTFail() }
            catch is CancellationError { XCTAssertEqual(mode, "cancel") }
            catch VoiceFailure.silent { XCTAssertEqual(mode, "silent") }
        }
    }
}
