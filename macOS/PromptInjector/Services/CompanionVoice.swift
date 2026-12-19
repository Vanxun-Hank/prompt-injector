import Foundation

@MainActor protocol VoiceCapture: AnyObject {
    func level() -> Float?
    func drainPCM() -> Data
    func finish() throws -> Data
    func discard()
}

extension VoiceCapture {
    func drainPCM() -> Data { Data() }
}

@MainActor final class CompanionVoice {
    enum Phase { case idle, requesting, listening, transcribing }
    private(set) var phase = Phase.idle
    var active: Bool { phase != .idle }
    var onChange: (() -> Void)?
    var onLevel: ((Float) -> Void)?
    var onText: ((String) -> Void)?
    var onFailure: ((VoiceFailure) -> Void)?
    private let start: () async throws -> VoiceCapture
    private let recognize: (Data) async throws -> String
    private let makeStream: () -> StreamingDictation?
    private var current: StreamingDictation?
    private var capture: VoiceCapture?
    private var work: Task<Void, Never>?

    convenience init() {
        self.init(start: { try await MicrophoneCapture.start() }, makeStream: { StreamingDictation() })
    }

    init(start: @escaping () async throws -> VoiceCapture,
         makeStream: @escaping () -> StreamingDictation? = { nil },
         recognize: @escaping (Data) async throws -> String = QwenTranscription.recognize) {
        self.makeStream = makeStream
        self.start = start
        self.recognize = recognize
    }

    private func change(_ next: Phase, _ stage: String) {
        phase = next
        DiagnosticLog.shared.write(.companionStage, fields: .init(stage: stage))
        onChange?()
    }

    func begin() {
        guard !active else { return }
        change(.requesting, "voice-request")
        work = Task { [weak self, start] in
            do {
                try Task.checkCancellation()
                let clip = try await start()
                guard let self, !Task.isCancelled else { clip.discard(); return }
                self.capture = clip
                self.current = self.makeStream()
                self.change(.listening, "voice-record")
                while !Task.isCancelled {
                    guard let value = clip.level() else { throw VoiceFailure.microphone }
                    self.current?.append(clip.drainPCM())
                    self.onLevel?(value)
                    try await Task.sleep(for: .milliseconds(50))
                }
            } catch {
                if !Task.isCancelled { self?.failed(error) }
            }
        }
    }

    func confirm() {
        guard phase == .listening, let capture else { return }
        work?.cancel()
        self.capture = nil
        do {
            let started = ContinuousClock.now
            let data = try capture.finish()
            let stream = current
            change(.transcribing, "voice-transcribe")
            work = Task { [weak self, recognize] in
                do {
                    try Task.checkCancellation()
                    let text: String
                    if let stream {
                        text = try await stream.finish(data, fallback: recognize)
                    } else {
                        text = try await recognize(data)
                    }
                    try Task.checkCancellation()
                    guard let self else { return }
                    self.work = nil
                    self.current = nil
                    let elapsed = started.duration(to: .now).components
                    let ms = Int(elapsed.seconds) * 1000 + Int(elapsed.attoseconds / 1_000_000_000_000_000)
                    DiagnosticLog.shared.write(.companionStage, fields: .init(stage: "voice-confirmed", elapsedMilliseconds: ms))
                    self.change(.idle, "voice-complete")
                    self.onText?(text)
                } catch {
                    if !Task.isCancelled { self?.failed(error) }
                }
            }
        } catch { failed(error) }
    }

    func cancel() {
        guard active else { return }
        work?.cancel()
        work = nil
        current?.cancel()
        current = nil
        capture?.discard()
        capture = nil
        change(.idle, "voice-cancel")
    }

    private func failed(_ error: Error) {
        let failure = error as? VoiceFailure ?? .invalidResponse
        current?.cancel()
        current = nil
        capture?.discard()
        capture = nil
        work = nil
        phase = .idle
        DiagnosticLog.shared.write(.companionFailed, level: .warning, fields: .init(stage: "voice-failed"))
        onFailure?(failure)
        onChange?()
    }
}
