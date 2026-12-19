import AppKit
import XCTest
@testable import PromptInjector

@MainActor final class CompanionVoiceTests: XCTestCase {
    @MainActor private final class Clip: VoiceCapture {
        var discarded = false
        var confirmed = 0
        var pcm = Data([1])
        var frames = Data()
        func drainPCM() -> Data {
            defer { frames = Data() }
            return frames
        }
        func level() -> Float? { 0.4 }
        func finish() throws -> Data { confirmed += 1; return pcm }
        func discard() { discarded = true }
    }

    private func waitUntil(_ predicate: () -> Bool) async throws {
        for _ in 0..<100 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Voice state did not settle")
    }

    func testLiveFramesBeforeConfirmAndOnlyOneDraftAfterConfirm() async throws {
        let clip = Clip()
        clip.pcm = Data(repeating: 1, count: 6800)
        clip.frames = clip.pcm.prefix(6400)
        var sent = Data()
        let voice = CompanionVoice(start: { clip }, makeStream: {
            StreamingDictation { frames in
                for try await frame in frames { sent.append(frame) }
                return "新文字"
            }
        }, recognize: { _ in XCTFail("unexpected fallback"); return "" })
        let model = CompanionModel()
        let view = CompanionSurface(model: model, voice: voice)
        var edits = [CompanionAction]()
        model.perform = { edits.append($0) }
        model.state.draft = "保留"
        view.microphone.onPress?()
        try await waitUntil { sent.count == 6400 }
        XCTAssertTrue(edits.isEmpty)
        XCTAssertEqual(voice.phase, .listening)
        view.sendButton.onPress?()
        view.sendButton.onPress?()
        try await waitUntil { !voice.active }
        XCTAssertEqual(sent, clip.pcm)
        XCTAssertEqual(clip.confirmed, 1)
        XCTAssertEqual(edits, [.draft("保留新文字")])
    }

    func testStreamDisconnectThenSwitchDoesNotUploadFile() async throws {
        let clip = Clip()
        clip.frames = Data(repeating: 0, count: 3200)
        var failed = false
        let voice = CompanionVoice(start: { clip }, makeStream: {
            StreamingDictation { frames in
                for try await _ in frames { failed = true; throw URLError(.networkConnectionLost) }
                return ""
            }
        }, recognize: { _ in XCTFail("cancelled before confirmation"); return "" })
        let model = CompanionModel()
        let view = CompanionSurface(model: model, voice: voice)
        model.state = .init(sessionID: "a", draft: "旧草稿")
        view.microphone.onPress?()
        try await waitUntil { failed }
        model.state = .init(sessionID: "b", draft: "新草稿")
        XCTAssertFalse(voice.active)
        XCTAssertTrue(clip.discarded)
        XCTAssertEqual(clip.confirmed, 0)
        XCTAssertEqual(view.input.string, "新草稿")
    }

    func testConfirmOnceAppendsEditableDraftWithoutSending() async throws {
        for expanded in [true, false] {
            let clip = Clip()
            var calls = 0
            let voice = CompanionVoice(start: { clip }, recognize: { _ in calls += 1; return "你好" })
            let model = CompanionModel()
            var events = [CompanionAction]()
            model.perform = { [weak model] action in
                events.append(action)
                if case let .draft(text) = action { model?.state.draft = text }
            }
            let view = CompanionSurface(model: model, voice: voice)
            model.state = .init(sessionID: "first", draft: "前文🎧", turns: expanded ?
                [.init(sessionID: "first", id: "1", attemptID: "1", prompt: "hello", status: .completed)] : [])
            view.frame = NSRect(origin: .zero, size: expanded ? CompanionGeometry.minimum : CompanionGeometry.compactMinimum)
            view.layoutSubtreeIfNeeded()
            XCTAssertFalse(view.microphone.frame.intersects(view.sendButton.frame))
            view.microphone.onPress?()
            try await waitUntil { voice.phase == .listening }
            view.layoutSubtreeIfNeeded()
            XCTAssertEqual(view.composerHeight, 56)
            XCTAssertFalse(view.input.isEditable)
            XCTAssertFalse(view.cancelVoice.isHidden)
            XCTAssertTrue(view.sendButton.isEnabled)
            view.sendButton.onPress?()
            XCTAssertEqual(voice.phase, .transcribing)
            XCTAssertFalse(view.sendButton.isEnabled)
            view.sendButton.onPress?()
            try await waitUntil { !voice.active }
            XCTAssertEqual(calls, 1)
            XCTAssertEqual(clip.confirmed, 1)
            XCTAssertEqual(view.input.string, "前文🎧你好")
            XCTAssertTrue(view.input.isEditable)
            XCTAssertEqual(view.input.selectedRange().location, view.input.string.utf16.count)
            XCTAssertEqual(events, [.draft("前文🎧你好")])
        }
    }

    func testCancelListeningAndHideNeverTranscribe() async throws {
        let model = CompanionModel()
        let clip = Clip()
        let voice = CompanionVoice(start: { clip }, recognize: { _ in XCTFail(); return "" })
        let panel = CompanionWindowController(model: model, voice: voice)
        model.state.draft = "留下"
        for hide in [false, true] {
            clip.discarded = false
            panel.surface.microphone.onPress?()
            try await waitUntil { voice.phase == .listening }
            if hide { panel.hide() } else { panel.surface.cancelVoice.onPress?() }
            XCTAssertFalse(voice.active)
            XCTAssertTrue(clip.discarded)
            XCTAssertEqual(panel.surface.input.string, "留下")
        }
    }

    func testSwitchDiscardsLateResultEvenWhenProviderIgnoresCancellation() async throws {
        var resume: CheckedContinuation<String, Never>?
        let voice = CompanionVoice(start: { Clip() }, recognize: { _ in await withCheckedContinuation { resume = $0 } })
        let model = CompanionModel()
        let view = CompanionSurface(model: model, voice: voice)
        model.perform = { _ in XCTFail("Unexpected edit or send") }
        model.state = .init(sessionID: "a", draft: "before")
        view.microphone.onPress?()
        try await waitUntil { voice.phase == .listening }
        voice.confirm()
        try await waitUntil { resume != nil }
        model.state = .init(sessionID: "b", draft: "after")
        XCTAssertFalse(voice.active)
        resume?.resume(returning: "late")
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(view.input.string, "after")
        XCTAssertTrue(view.input.isEditable)
    }

    func testEscapeDuringPermissionPromptPreventsLateRecording() async throws {
        let clip = Clip()
        var resume: CheckedContinuation<Void, Never>?
        let voice = CompanionVoice(start: {
            await withCheckedContinuation { resume = $0 }
            return clip
        }, recognize: { _ in XCTFail(); return "" })
        let view = CompanionSurface(model: CompanionModel(), voice: voice)
        view.microphone.onPress?()
        try await waitUntil { resume != nil }
        let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 1, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
            isARepeat: false, keyCode: 53))
        XCTAssertTrue(view.routeKey(escape))
        resume?.resume()
        try await waitUntil { clip.discarded }
        XCTAssertEqual(voice.phase, .idle)
    }

    func testFailureAndMarkedTextPreserveDraft() async throws {
        var starts = 0
        let voice = CompanionVoice(start: { starts += 1; throw VoiceFailure.permission }, recognize: { _ in XCTFail(); return "" })
        let model = CompanionModel()
        let view = CompanionSurface(model: model, voice: voice)
        model.state = .init(sessionID: "a", draft: "保留")
        view.microphone.onPress?()
        try await waitUntil { !voice.active }
        XCTAssertTrue(view.input.isEditable)
        XCTAssertEqual(view.input.string, "保留")
        XCTAssertTrue(view.subviews.contains { ($0 as? NSTextField)?.stringValue == VoiceFailure.permission.message && !$0.isHidden })
        view.input.setMarkedText("ni", selectedRange: .init(location: 2, length: 0), replacementRange: .init(location: NSNotFound, length: 0))
        view.microphone.onPress?()
        XCTAssertFalse(voice.active)
        XCTAssertEqual(starts, 1)
    }
}
