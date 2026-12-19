import AVFoundation

/// The output queue owns all mutations. The main thread drains copies of complete
/// 100 ms packets, retaining one copy of the recording for a possible Filetrans retry.
final class VoicePCM: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    static let settings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1,
        AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        AVLinearPCMIsNonInterleaved: false
    ]
    let queue = DispatchQueue(label: "com.promptinjector.voice.pcm")
    private var audio = Data()
    private var offset = 0
    private var power: Float = 0
    private var valid = true
    private var lastSample = ContinuousClock.now

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        append(sampleBuffer)
    }

    func append(_ sample: CMSampleBuffer) {
        guard valid, let description = sample.formatDescription,
              let format = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
              format.mFormatID == kAudioFormatLinearPCM, format.mBitsPerChannel == 16,
              format.mSampleRate == 16000, format.mChannelsPerFrame == 1,
              format.mFormatFlags & kAudioFormatFlagIsBigEndian == 0,
              let buffer = sample.dataBuffer else { valid = false; return }
        let count = CMBlockBufferGetDataLength(buffer)
        guard count > 0, count % 2 == 0 else { return }
        var bytes = Data(count: count)
        let status = bytes.withUnsafeMutableBytes { ptr in
            CMBlockBufferCopyDataBytes(buffer, atOffset: 0, dataLength: count, destination: ptr.baseAddress!)
        }
        guard status == noErr else { valid = false; return }
        lastSample = .now
        audio.append(bytes)
        let peak = bytes.withUnsafeBytes { ptr in
            ptr.bindMemory(to: Int16.self).reduce(Float(0)) { max($0, abs(Float($1))) }
        }
        power = max(power * 0.7, min(1, max(0, (20 * log10(max(1, peak) / 32768) + 54) / 54)))
    }

    func level() -> Float? {
        queue.sync { valid && lastSample.duration(to: .now) < .seconds(3) ? power : nil }
    }

    func drain() -> Data {
        queue.sync {
            let end = audio.count / 3200 * 3200
            guard valid, end > offset else { return Data() }
            defer { offset = end }
            return audio.subdata(in: offset..<end)
        }
    }

    func finish() throws -> Data {
        try queue.sync {
            guard valid else { throw VoiceFailure.microphone }
            guard audio.count >= 4800 else { throw VoiceFailure.silent }
            return audio
        }
    }
}

@MainActor final class MicrophoneCapture: VoiceCapture {
    private let session: AVCaptureSession
    private let samples: VoicePCM

    static func start() async throws -> VoiceCapture {
        guard !ReviewSession.isolated, Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil
        else { throw VoiceFailure.microphone }
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw VoiceFailure.permission }
        try Task.checkCancellation()
        let capture = try MicrophoneCapture()
        try await capture.launch()
        return capture
    }

    private init() throws {
        session = AVCaptureSession()
        samples = VoicePCM()
        guard let device = AVCaptureDevice.default(for: .audio), let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { throw VoiceFailure.microphone }
        session.addInput(input)
        let output = AVCaptureAudioDataOutput()
        guard session.canAddOutput(output) else { throw VoiceFailure.microphone }
        session.addOutput(output)
        output.audioSettings = VoicePCM.settings
        output.setSampleBufferDelegate(samples, queue: samples.queue)
    }

    private func launch() async throws {
        let session = self.session
        try await Task.detached {
            session.startRunning()
            guard session.isRunning else { throw VoiceFailure.microphone }
        }.value
    }

    func level() -> Float? { session.isRunning ? samples.level() : nil }
    func drainPCM() -> Data { samples.drain() }

    func finish() throws -> Data {
        guard session.isRunning else { throw VoiceFailure.microphone }
        session.stopRunning()
        return try samples.finish()
    }

    func discard() { session.stopRunning() }
}
