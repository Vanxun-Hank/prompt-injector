import AVFoundation
import Foundation

@MainActor protocol VoiceCapture: AnyObject {
    func level() -> Float?
    func finish() throws -> Data
    func discard()
}

@MainActor private final class MicrophoneCapture: VoiceCapture {
    private let recorder: AVAudioRecorder
    private let directory: URL

    static func start() async throws -> VoiceCapture {
        guard !ReviewSession.isolated, Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil
        else { throw VoiceFailure.microphone }
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw VoiceFailure.permission }
        try Task.checkCancellation()
        return try MicrophoneCapture()
    }

    private init() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        directory = dir
        do {
            recorder = try AVAudioRecorder(url: dir.appendingPathComponent("input.wav"), settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false
            ])
            recorder.isMeteringEnabled = true
            guard recorder.record() else { throw VoiceFailure.microphone }
        } catch {
            try? FileManager.default.removeItem(at: dir)
            throw VoiceFailure.microphone
        }
    }

    func level() -> Float? {
        guard recorder.isRecording else { return nil }
        recorder.updateMeters()
        return min(1, max(0, (recorder.averagePower(forChannel: 0) + 54) / 48))
    }

    func finish() throws -> Data {
        defer { discard() }
        guard recorder.isRecording else { throw VoiceFailure.microphone }
        guard recorder.currentTime >= 0.15 else { throw VoiceFailure.silent }
        recorder.stop()
        return try Data(contentsOf: recorder.url)
    }

    func discard() {
        recorder.stop()
        try? FileManager.default.removeItem(at: directory)
    }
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
    private var capture: VoiceCapture?
    private var work: Task<Void, Never>?

    init(start: @escaping () async throws -> VoiceCapture = { try await MicrophoneCapture.start() },
         recognize: @escaping (Data) async throws -> String = QwenTranscription.recognize) {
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
                self.change(.listening, "voice-record")
                while !Task.isCancelled {
                    guard let value = clip.level() else { throw VoiceFailure.microphone }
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
            let data = try capture.finish()
            change(.transcribing, "voice-transcribe")
            work = Task { [weak self, recognize] in
                do {
                    try Task.checkCancellation()
                    let text = try await recognize(data)
                    try Task.checkCancellation()
                    guard let self else { return }
                    self.work = nil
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
        capture?.discard()
        capture = nil
        change(.idle, "voice-cancel")
    }

    private func failed(_ error: Error) {
        let failure = error as? VoiceFailure ?? .invalidResponse
        capture?.discard()
        capture = nil
        work = nil
        phase = .idle
        DiagnosticLog.shared.write(.companionFailed, level: .warning, fields: .init(stage: "voice-failed"))
        onFailure?(failure)
        onChange?()
    }
}
