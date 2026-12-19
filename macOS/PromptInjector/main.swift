import AppKit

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
