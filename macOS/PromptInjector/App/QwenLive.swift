import Foundation
import AVFoundation

/// Explicit live smoke test with one synthesized phrase. Never accepts external audio or uses the microphone.
enum QwenLive {
    @MainActor static func run() async -> Int32 {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: directory) }
            let url = directory.appendingPathComponent("fixture.wav")
            let say = Process()
            say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
            let long = CommandLine.arguments.contains("--verify-qwen-long")
            let forceFailure = CommandLine.arguments.contains("--verify-qwen-fallback")
            let phrase = long ? "你好，今天是星期三。我想测试一下语音输入，看看识别结束以后，多久能拿到完整的文字。" : "你好，今天是星期三。"
            say.arguments = ["-v", "Tingting", "-o", url.path, "--data-format=LEI16@16000", phrase]
            try say.run()
            say.waitUntilExit()
            guard say.terminationStatus == 0 else { return 2 }
            let asset = AVURLAsset(url: url)
            guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return 2 }
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: VoicePCM.settings)
            reader.add(output)
            guard reader.startReading() else { return 2 }
            let samples = VoicePCM()
            let stream = forceFailure ? StreamingDictation { _ in throw URLError(.networkConnectionLost) } : StreamingDictation()
            defer { stream.cancel() }
            let start = ContinuousClock.now
            var bytes = 0
            while let sample = output.copyNextSampleBuffer() {
                samples.queue.sync { samples.append(sample) }
                let data = samples.drain()
                for offset in stride(from: 0, to: data.count, by: 3200) {
                    bytes += 3200
                    try await Task.sleep(until: start + .milliseconds(bytes / 32), clock: .continuous)
                    stream.append(data.subdata(in: offset..<offset + 3200))
                }
            }
            let audio = try samples.finish()
            guard reader.status == .completed, audio.count > 4800 else { return 2 }
            try await Task.sleep(until: start + .milliseconds(audio.count / 32), clock: .continuous)
            let confirmed = ContinuousClock.now
            var usedFallback = false
            let result = try await stream.finish(audio) { wav in
                usedFallback = true
                guard forceFailure else { throw VoiceFailure.invalidResponse }
                return try await QwenTranscription.recognize(wav)
            }
            let match = result.contains("你好") && result.contains("星期三") && (!long || (result.contains("语音输入") && result.contains("文字")))
            print("Synthetic ASR match=\(match) audioMS=\(audio.count / 32) fallback=\(usedFallback) afterConfirm=\(confirmed.duration(to: .now))")
            return match && usedFallback == forceFailure ? 0 : 1
        } catch VoiceFailure.request(let stage, let code) {
            print("Synthetic ASR failed at \(stage), status=\(code)")
        } catch let failure as VoiceFailure {
            print("Synthetic ASR failed: \(failure.message)")
        } catch {
            print("Synthetic ASR failed, code=\((error as NSError).code)")
        }
        return 1
    }
}
