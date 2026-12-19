import AppKit

if CommandLine.arguments.contains("--import-qwen-key-file") {
    guard !ReviewSession.isolated, CommandLine.arguments.count == 3,
          CommandLine.arguments[1] == "--import-qwen-key-file" else { exit(2) }
    do {
        try QwenCredential.install(host: CommandLine.arguments[2])
        DiagnosticLog.shared.write(.credentialSaved, fields: .init(stage: "qwen-keychain"))
        DiagnosticLog.shared.flush()
        print("Qwen credential verified. Temporary file cleared.")
        exit(0)
    } catch {
        DiagnosticLog.shared.write(.credentialFailed, fields: .init(stage: "qwen-keychain"))
        DiagnosticLog.shared.flush()
        fputs("Qwen import failed. Check the file, host and existing Keychain item.\n", stderr)
        exit(1)
    }
}

if CommandLine.arguments.contains("--import-deepseek-key-file") {
    fputs("DeepSeek key import is retired. Configure an OpenAI key in the app.\n", stderr)
    exit(2)
}

if !ReviewSession.isolated, let index = CommandLine.arguments.firstIndex(of: "--import-openai-key-file"), CommandLine.arguments.count > index + 1 {
    do {
        try OpenAIKeychain.importFile(URL(fileURLWithPath: CommandLine.arguments[index + 1]))
        DiagnosticLog.shared.flush(); print("Keychain saved and verified; temporary input file cleared."); exit(0)
    } catch { fputs("Key import failed; input file retained.\n", stderr); exit(1) }
}

if CommandLine.arguments.contains(where: { ["--verify-qwen-live", "--verify-qwen-long", "--verify-qwen-fallback"].contains($0) }) {
    guard !ReviewSession.isolated, CommandLine.arguments.count == 2 else { exit(2) }
    Task { exit(await QwenLive.run()) }
    dispatchMain()
}

if CommandLine.arguments.contains("--verify-companion-live") {
    guard !ReviewSession.isolated else { exit(2) }
    if CommandLine.arguments.contains("--layout-only") {
        Task { @MainActor in await CompanionLive.verifyLayout() }
        RunLoop.main.run()
        exit(1)
    }
    Task { await CompanionLive.run(remainingOnly: CommandLine.arguments.contains("--edge-cases-only")) }
    dispatchMain()
}

MainActor.assumeIsolated {
    if ReviewSession.isolated && CommandLine.arguments.contains("--qa-companion-offscreen") {
        do { try CompanionOffscreen.run(); exit(0) }
        catch { fputs("Companion layout verification failed.\n", stderr); exit(1) }
    }
    let application = NSApplication.shared
    let delegate = AppDelegate()
    application.delegate = delegate
    application.run()
}
