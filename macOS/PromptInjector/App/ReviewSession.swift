import AppKit

/// A review bundle stays isolated even when opened directly from Finder.
enum ReviewSession {
    static let bundle = Bundle.main.object(forInfoDictionaryKey: "PIReview") as? Bool == true ||
        Bundle.main.bundleIdentifier?.hasPrefix("com.promptinjector.local.review") == true
    static let isolated = bundle || CommandLine.arguments.contains("--verify-ui")
    static let interactive = isolated && (!CommandLine.arguments.contains("--verify-ui") ||
        CommandLine.arguments.contains("--qa-workbench") || CommandLine.arguments.contains("--qa-interactive"))
    static let directory = FileManager.default.temporaryDirectory.appendingPathComponent("PromptInjector-QA-" + UUID().uuidString)
    @MainActor static let clipboard: NSPasteboard = isolated ? NSPasteboard.withUniqueName() : .general

    static func seed() throws -> [PromptEntry] {
        let entries = try PromptSeed.entries()
        guard interactive else { return entries }
        return entries.enumerated().map { index, e in
            guard index == 0 else { return e }
            let paragraphs = (1...14).map { "第 \($0) 步　" + e.prompt }
            return PromptEntry(id: e.id, categoryID: e.categoryID, title: e.title, summary: e.summary,
                originalExperience: e.originalExperience, source: "https://github.com/example/demo",
                explanation: e.explanation, prompt: paragraphs.joined(separator: "\n\n"))
        }
    }
}

extension ExperienceFixtureService: PromptGenerating {
    func generate(experience: String, source: String, categories: [PromptCategory]) async throws -> GeneratedPrompt {
        try await organize(.init(title: "用脚本验证规则", original: experience), source: source, context: "", categories: categories)
    }
}

/// Isolate standard text actions as well as the full-Prompt buttons.
@MainActor final class ReviewTextView: NSTextView {
    override func copy(_ sender: Any?) {
        guard selectedRange().length > 0 else { return }
        let board = ReviewSession.clipboard
        board.clearContents()
        board.setString((string as NSString).substring(with: selectedRange()), forType: .string)
    }
    override func cut(_ sender: Any?) {
        guard isEditable, selectedRange().length > 0 else { return }
        copy(sender); insertText("", replacementRange: selectedRange())
    }
    override func paste(_ sender: Any?) {
        guard isEditable, let value = ReviewSession.clipboard.string(forType: .string) else { return }
        insertText(value, replacementRange: selectedRange())
    }
    override func pasteAsPlainText(_ sender: Any?) { paste(sender) }
    override func pasteAsRichText(_ sender: Any?) { paste(sender) }
}

@MainActor extension ReviewSession {
    static func openSource(_ url: URL) {
        guard !isolated else { return }
        NSWorkspace.shared.open(url)
    }
    static func textView() -> NSTextView {
        isolated ? ReviewTextView(frame: .zero) : NSTextView()
    }
}

/// Only the foreground review app handles this key. No global registration or menu command.
@MainActor final class ReviewMainMenu: NSMenu {
    var toggleLauncher: (() -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .control, .option])
        guard event.type == .keyDown, modifiers == [.command, .shift],
              event.charactersIgnoringModifiers?.lowercased() == "l" else {
            return super.performKeyEquivalent(with: event)
        }
        if !event.isARepeat { toggleLauncher?() }
        return true
    }
}
