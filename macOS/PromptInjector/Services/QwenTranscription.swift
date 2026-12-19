import Foundation

enum VoiceFailure: Error, Equatable {
    case permission, microphone, missingKey, invalidResponse, silent, timeout, request(String, Int)

    var message: String {
        switch self {
        case .permission: return "请在系统设置的隐私与安全性中允许使用麦克风。"
        case .microphone: return "无法录音，请检查麦克风。"
        case .missingKey: return "无法读取千问语音凭证。"
        case .silent: return "没有识别到语音，请再试一次。"
        case .timeout: return "转写超时，请稍后再试。"
        case .request(_, 401), .request(_, 403): return "语音服务拒绝访问，请检查凭证和业务空间。"
        default: return "转写失败，请检查网络后重试。"
        }
    }
}

struct QwenTranscription {
    static let model = "qwen-audio-3.1-asr-flash-filetrans"
    typealias Transport = (URLRequest) async throws -> (Data, Int)
    private let credential: QwenCredential
    private let send: Transport
    private let interval: Duration

    init(credential: QwenCredential, interval: Duration = .milliseconds(550), send: @escaping Transport) {
        self.credential = credential
        self.send = send
        self.interval = interval
    }

    static func recognize(_ audio: Data) async throws -> String {
        guard !ReviewSession.isolated, let credential = try? QwenCredential.load() else { throw VoiceFailure.missingKey }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 60
        let session = URLSession(configuration: configuration, delegate: RejectRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        return try await Self(credential: credential) { request in
            let (data, response) = try await session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        }.run(audio)
    }

    // Only the three API calls below receive the bearer token. OSS has its own short-lived signature.
    private func api(_ path: String) -> URLRequest {
        var request = URLRequest(url: URL(string: "https://\(credential.host)/api/v1/" + path)!)
        request.setValue("Bearer " + credential.key, forHTTPHeaderField: "Authorization")
        return request
    }

    private func fetch(_ request: URLRequest, stage: String) async throws -> Data {
        try Task.checkCancellation()
        let (bytes, status) = try await send(request)
        try Task.checkCancellation()
        guard (200..<300).contains(status) else { throw VoiceFailure.request(stage, status) }
        return bytes
    }

    private func json<T: Decodable>(_ request: URLRequest, stage: String) async throws -> T {
        let data = try await fetch(request, stage: stage)
        guard let result = try? JSONDecoder().decode(T.self, from: data) else { throw VoiceFailure.request(stage, 0) }
        return result
    }

    private struct Policy: Decodable {
        struct Fields: Decodable {
            let oss_access_key_id, signature, policy, upload_dir, upload_host: String
        }
        let data: Fields
    }
    private struct Job: Decodable {
        struct Output: Decodable {
            struct File: Decodable {
                let subtask_status: String
                let transcription_url: String?
            }
            let task_id: String
            let task_status: String
            let results: [File]?
        }
        let output: Output
    }
    private struct ResultFile: Decodable {
        struct Transcript: Decodable { let text: String }
        let transcripts: [Transcript]
    }

    private func storageURL(_ string: String) throws -> URL {
        guard let url = URL(string: string), url.scheme == "https", url.user == nil, url.password == nil,
              url.port == nil, let host = url.host, host.hasSuffix(".aliyuncs.com") else {
            throw VoiceFailure.invalidResponse
        }
        return url
    }

    private func upload(_ audio: Data) async throws -> String {
        let response: Policy = try await json(api("uploads?action=getPolicy&model=" + Self.model), stage: "policy")
        let fields = response.data
        let file = UUID().uuidString + ".wav"
        let object = fields.upload_dir + "/" + file
        let boundary = "PI-" + UUID().uuidString
        var request = URLRequest(url: try storageURL(fields.upload_host))
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=" + boundary, forHTTPHeaderField: "Content-Type")
        var body = Data()
        for (field, value) in [("OSSAccessKeyId", fields.oss_access_key_id), ("Signature", fields.signature),
                               ("policy", fields.policy), ("key", object), ("x-oss-object-acl", "private"),
                               ("x-oss-forbid-overwrite", "true"), ("success_action_status", "200")] {
            body.append(contentsOf: "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(field)\"\r\n\r\n\(value)\r\n".utf8)
        }
        body.append(contentsOf: "--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(file)\"\r\nContent-Type: audio/wav\r\n\r\n".utf8)
        body.append(audio)
        body.append(contentsOf: "\r\n--\(boundary)--\r\n".utf8)
        request.httpBody = body
        _ = try await fetch(request, stage: "upload")
        return "oss://" + object
    }

    func run(_ audio: Data) async throws -> String {
        guard !audio.isEmpty else { throw VoiceFailure.silent }
        let fileURL = try await upload(audio)
        var request = api("services/audio/asr/transcription")
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("enable", forHTTPHeaderField: "X-DashScope-Async")
        request.setValue("enable", forHTTPHeaderField: "X-DashScope-OssResourceResolve")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": Self.model, "input": ["file_urls": [fileURL]]
        ])
        var job: Job = try await json(request, stage: "submit")
        let id = job.output.task_id
        guard id.wholeMatch(of: #/[A-Za-z0-9_-]{1,128}/#) != nil else { throw VoiceFailure.invalidResponse }
        let deadline = ContinuousClock.now + .seconds(120)
        var delay = interval
        while ["PENDING", "RUNNING", "QUEUING"].contains(job.output.task_status) {
            guard ContinuousClock.now < deadline else { throw VoiceFailure.timeout }
            try await Task.sleep(for: delay)
            job = try await json(api("tasks/" + id), stage: "poll")
            guard job.output.task_id == id else { throw VoiceFailure.invalidResponse }
            delay = min(delay * 1.5, .seconds(3))
        }
        guard job.output.task_status == "SUCCEEDED", let file = job.output.results?.first,
              file.subtask_status == "SUCCEEDED", let url = file.transcription_url else {
            throw VoiceFailure.request("job", 0)
        }
        let result: ResultFile = try await json(URLRequest(url: try storageURL(url)), stage: "download")
        let text = result.transcripts.map(\.text).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw VoiceFailure.silent }
        return text
    }
}
