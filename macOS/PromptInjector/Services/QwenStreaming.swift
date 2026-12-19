import Foundation

/// A single utterance can have multiple revisions per sentence. Only complete sentences
/// belong in the draft, and only once the task itself has finished.
struct StreamingTranscript {
    private var sentences = [Int: String]()
    private var pending = Set<Int>()

    mutating func accept(_ event: [String: Any], taskID: String) throws -> String? {
        guard let header = event["header"] as? [String: Any], header["task_id"] as? String == taskID else {
            throw VoiceFailure.invalidResponse
        }
        switch header["event"] as? String {
        case "result-generated":
            guard let payload = event["payload"] as? [String: Any],
                  let output = payload["output"] as? [String: Any],
                  let sentence = output["sentence"] as? [String: Any] else { throw VoiceFailure.invalidResponse }
            if sentence["heartbeat"] as? Bool == true { return nil }
            guard let id = sentence["sentence_id"] as? Int else { throw VoiceFailure.invalidResponse }
            if sentence["sentence_end"] as? Bool == true {
                guard let text = sentence["text"] as? String else { throw VoiceFailure.invalidResponse }
                sentences[id] = text
                pending.remove(id)
            } else if sentences[id] == nil, let text = sentence["text"] as? String, !text.isEmpty {
                pending.insert(id)
            }
            return nil
        case "task-finished":
            guard pending.isEmpty else { throw VoiceFailure.invalidResponse }
            let result = sentences.keys.sorted().compactMap { sentences[$0] }.joined()
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !result.isEmpty else { throw VoiceFailure.silent }
            return result
        default: throw VoiceFailure.invalidResponse
        }
    }
}

enum QwenStreaming {
    static let model = "qwen-audio-3.1-asr-flash-streaming"
    typealias Frames = AsyncThrowingStream<Data, Error>

    static func recognize(_ frames: Frames) async throws -> String {
        try Task.checkCancellation()
        guard !ReviewSession.isolated, let credential = try? QwenCredential.load() else { throw VoiceFailure.missingKey }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 10
        let session = URLSession(configuration: config, delegate: RejectRedirects(), delegateQueue: nil)
        var request = URLRequest(url: URL(string: "wss://\(credential.host)/api-ws/v1/inference")!)
        request.setValue("Bearer " + credential.key, forHTTPHeaderField: "Authorization")
        let socket = session.webSocketTask(with: request)
        let id = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        defer { session.invalidateAndCancel() }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            socket.resume()
            try await command("run-task", id: id, socket: socket)
            let initial = try await read(socket)
            guard let header = initial["header"] as? [String: Any],
                  header["task_id"] as? String == id, header["event"] as? String == "task-started" else {
                throw VoiceFailure.invalidResponse
            }
            DiagnosticLog.shared.write(.companionStage, fields: .init(stage: "voice-stream-ready"))
            // Read continuously so revisions and heartbeats don't build up while speaking.
            return try await withThrowingTaskGroup(of: String?.self) { group in
                group.addTask {
                    for try await frame in frames {
                        try Task.checkCancellation()
                        try await socket.send(.data(frame))
                    }
                    try Task.checkCancellation()
                    try await command("finish-task", id: id, socket: socket)
                    return nil
                }
                group.addTask {
                    var transcript = StreamingTranscript()
                    while true {
                        let event = try await read(socket)
                        if let result = try transcript.accept(event, taskID: id) { return result }
                    }
                }
                defer { group.cancelAll(); socket.cancel(with: .normalClosure, reason: nil) }
                var text: String?
                for try await value in group {
                    if let value { text = value }
                }
                guard let text else { throw VoiceFailure.invalidResponse }
                return text
            }
        } onCancel: {
            socket.cancel(with: .goingAway, reason: nil)
        }
    }

    private static func command(_ action: String, id: String, socket: URLSessionWebSocketTask) async throws {
        var payload: [String: Any] = ["input": [String: String]()]
        if action == "run-task" {
            payload["task_group"] = "audio"
            payload["task"] = "asr"
            payload["function"] = "recognition"
            payload["model"] = model
            payload["parameters"] = ["sample_rate": 16000, "format": "pcm"] as [String: Any]
        }
        let header = ["action": action, "task_id": id, "streaming": "duplex"]
        let bytes = try JSONSerialization.data(withJSONObject: ["header": header, "payload": payload])
        try await socket.send(.string(String(decoding: bytes, as: UTF8.self)))
    }

    private static func read(_ socket: URLSessionWebSocketTask) async throws -> [String: Any] {
        try Task.checkCancellation()
        guard case .string(let message) = try await socket.receive(),
              let event = try JSONSerialization.jsonObject(with: Data(message.utf8)) as? [String: Any] else {
            throw VoiceFailure.invalidResponse
        }
        return event
    }
}

/// One producer per recording. Keep the startup backlog bounded even if the network stalls.
/// The complete PCM is held independently by the recorder until the user confirms.
@MainActor final class StreamingDictation {
    private let frames: QwenStreaming.Frames.Continuation
    private let stream: Task<String, Error>
    private let timeout: Duration
    private var submitted = 0
    private var finished = false
    private var cancelled = false

    init(timeout: Duration = .seconds(3),
         recognize: @escaping (QwenStreaming.Frames) async throws -> String = QwenStreaming.recognize) {
        let (input, continuation) = QwenStreaming.Frames.makeStream(bufferingPolicy: .bufferingOldest(64))
        frames = continuation
        self.timeout = timeout
        stream = Task {
            try Task.checkCancellation()
            return try await recognize(input)
        }
    }

    func append(_ pcm: Data) {
        guard !finished, !cancelled else { return }
        for offset in stride(from: 0, to: pcm.count, by: 3200) {
            let bytes = pcm.subdata(in: offset..<min(offset + 3200, pcm.count))
            guard case .enqueued = frames.yield(bytes) else {
                frames.finish(throwing: VoiceFailure.timeout)
                stream.cancel()
                return
            }
            submitted += bytes.count
        }
    }

    func cancel() {
        cancelled = true
        stream.cancel()
        frames.finish(throwing: CancellationError())
    }

    func finish(_ pcm: Data, fallback: (Data) async throws -> String) async throws -> String {
        guard !finished, !cancelled, !Task.isCancelled else { throw CancellationError() }
        if submitted < pcm.count { append(pcm.subdata(in: submitted..<pcm.count)) }
        finished = true
        frames.finish()
        let deadline = Task { [timeout, stream] in
            try await Task.sleep(for: timeout)
            stream.cancel()
        }
        defer { deadline.cancel() }
        do {
            let text = try await withTaskCancellationHandler {
                try await stream.value
            } onCancel: { [stream] in stream.cancel() }
            guard !cancelled, !Task.isCancelled else { throw CancellationError() }
            guard submitted == pcm.count, !stream.isCancelled else { throw VoiceFailure.invalidResponse }
            return text
        } catch VoiceFailure.silent { throw VoiceFailure.silent }
          catch VoiceFailure.missingKey { throw VoiceFailure.missingKey }
          catch {
            guard !cancelled, !Task.isCancelled else { throw CancellationError() }
            DiagnosticLog.shared.write(.companionStage, level: .warning, fields: .init(stage: "voice-filetrans-fallback"))
            let result = try await fallback(Self.wav(pcm))
            guard !cancelled, !Task.isCancelled else { throw CancellationError() }
            return result
        }
    }

    static func wav(_ pcm: Data) -> Data {
        var data = Data()
        func put<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: "RIFF".utf8)
        put(UInt32(36 + pcm.count))
        data.append(contentsOf: "WAVEfmt ".utf8)
        put(UInt32(16)); put(UInt16(1)); put(UInt16(1)); put(UInt32(16000))
        put(UInt32(32000)); put(UInt16(2)); put(UInt16(16))
        data.append(contentsOf: "data".utf8)
        put(UInt32(pcm.count))
        data.append(pcm)
        return data
    }
}
