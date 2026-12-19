import Foundation

/// Explicit live smoke test with one synthesized phrase. Never accepts external audio or uses the microphone.
enum QwenLive {
    static func run() async -> Int32 {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: directory) }
            let url = directory.appendingPathComponent("fixture.wav")
            let say = Process()
            say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
            say.arguments = ["-v", "Tingting", "-o", url.path, "--data-format=LEI16@16000", "你好，今天是星期三。"]
            try say.run()
            say.waitUntilExit()
            guard say.terminationStatus == 0 else { return 2 }
            let audio = try Data(contentsOf: url)
            let start = ContinuousClock.now
            let result = try await QwenTranscription.recognize(audio)
            let match = result.contains("你好") && result.contains("星期三")
            print("Synthetic ASR match=\(match) duration=\(start.duration(to: .now))")
            return match ? 0 : 1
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
