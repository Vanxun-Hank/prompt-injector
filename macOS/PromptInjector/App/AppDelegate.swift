import AppKit
import Carbon

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    var verificationDatabaseDirectory: URL?
    var controller: LauncherWindowController?
    var management: ManagementWindowController?
    private(set) var status: NSStatusItem?
    private var hotKey: EventHotKeyRef?
    private var companionKey: EventHotKeyRef?
    private var companion: CompanionWindowController?
    private var conversation: CompanionCoordinator?
    private var loadingConversation: Task<Void, Never>?
    private var wantsCompanion = false
    private var hotKeyHandler: EventHandlerRef?
    private var lastExternalApp: NSRunningApplication?
    private var shortcutItems: [NSMenuItem] = []
    private var terminationReady = false
    private var terminationInProgress = false
    private var applicationLibrary: PromptLibrary?
    private var selectedShortcut: Int { ShortcutPreference.resolve(UserDefaults.standard.integer(forKey: "launcher.shortcut.v1"), optionCount: shortcutOptions.count) }
    private let shortcutOptions: [(title: String, carbon: UInt32)] = [
        ("⇧⌥Space", UInt32(shiftKey | optionKey)),
        ("⌃⇧Space", UInt32(controlKey | shiftKey))
    ]

    private func launchUtilityIfRequested() -> Bool {
        if CommandLine.arguments.contains("--verify-weekly-live") { runWeeklyLiveVerification(); return true }
        if CommandLine.arguments.contains("--apply-experiment-review") { applyExperienceReview(); return true }
        if CommandLine.arguments.contains("--experiment-experiences") { runExperienceExperiment(); return true }
        if CommandLine.arguments.contains("--verify-experience") { runExperienceVerification(); return true }
        if CommandLine.arguments.contains("--verify-generation") { runGenerationVerification(); return true }
        if let index = CommandLine.arguments.firstIndex(of: "--verify-termination"), CommandLine.arguments.count > index + 1 {
            // Headless process regression: no window, menu, shortcut registration or external target capture.
            let library = PromptLibrary(repository: SQLitePromptRepository(url: URL(fileURLWithPath: CommandLine.arguments[index + 1])))
            applicationLibrary = library
            if let entry = try? PromptSeed.entries().first { library.recordUsage(entry, kind: .copy) }
            Task { @MainActor in NSApp.terminate(nil) }
            return true
        }
        return false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        DiagnosticLog.shared.write(.appStarted)
        if !ReviewSession.isolated && launchUtilityIfRequested() { return }
        if let icon = DesignAssets.image("AppIcon", template: false) { NSApp.applicationIconImage = icon }
        let storedShortcut = UserDefaults.standard.integer(forKey: "launcher.shortcut.v1")
        if storedShortcut != selectedShortcut {
            DiagnosticLog.shared.write(.preferenceInvalid, level: .warning, fields: .init(shortcutIndex: storedShortcut, preference: "shortcut"))
            UserDefaults.standard.set(selectedShortcut, forKey: "launcher.shortcut.v1")
        }
        AccessibilityAccess.refresh()
        lastExternalApp = NSWorkspace.shared.frontmostApplication
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(applicationActivated(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        let library: PromptLibrary
        if ReviewSession.isolated {
            // Runtime verification never opens or seeds the user's database.
            let url = ReviewSession.directory.appendingPathComponent("library.sqlite3")
            verificationDatabaseDirectory = url.deletingLastPathComponent()
            library = PromptLibrary(repository: SQLitePromptRepository(url: url, seed: ReviewSession.seed))
        } else { library = PromptLibrary() }
        applicationLibrary = library
        controller = LauncherWindowController(library: library)
        setupMenu()
        if !ReviewSession.isolated { registerShortcut() }
        if companionKey == nil { installCompanionFallback() }
        let args = CommandLine.arguments
        if !ReviewSession.isolated && args.contains("--companion") {
            toggleCompanion()
        } else if args.contains("--manage") || !args.contains("--start-hidden") {
            openManagement()
        } else {
            DiagnosticLog.shared.write(.managementWindowState, fields: .init(stage: "start-hidden"))
        }
        if ReviewSession.bundle && args.contains("--qa-companion") { toggleCompanion() }
        if args.contains("--verify-ui") && !ReviewSession.interactive { runVerification() }
    }
    @objc private func applicationActivated(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        lastExternalApp = app
    }
    private func externalTarget() -> NSRunningApplication? {
        if ReviewSession.isolated { return nil }
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier { return front }
        // The chat composer is not an externally captured target. Never paste
        // through to the application the user left before opening Companion.
        if companion?.window?.isKeyWindow == true { return nil }
        return lastExternalApp
    }
    @objc func toggle() {
        guard let controller else { return }
        if controller.isPresented { controller.hide() }
        else {
            let target = externalTarget()
            hideCompanion()
            controller.show(capturing: target)
        }
    }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc func openManagement() {
        guard let controller else { return }
        if controller.isPresented { controller.hide(animated: false) }
        hideCompanion()
        if management == nil {
            let manager = ManagementWindowController(library: controller.launcher.library)
            management = manager
            manager.requestCompanion = { [weak self] in self?.loadConversation() }
            manager.root.companion.resume = { [weak self, weak manager] in
                guard manager?.root.page == .companion, manager?.window?.isVisible == true else { return }
                self?.toggleCompanion()
            }
        }
        let window = management?.window
        let minimized = window?.isMiniaturized == true
        DiagnosticLog.shared.write(.managementOpened, fields: .init(stage: minimized ? "restore" : "show"))
        if minimized { window?.deminiaturize(nil) }
        management?.show()
    }
    @objc private func openStatistics() { openManagement(); management?.showStatistics() }
    @objc private func importWeeklyOpenAIKey() {
        Task {
            let result = await Task.detached {
                Result {
                    try OpenAIKeychain.prepareSetupFile()
                    let size = try OpenAIKeychain.setupFile.resourceValues(forKeys: [.fileSizeKey]).fileSize
                    guard size != 0 else { return false }
                    try OpenAIKeychain.importSetupFile()
                    return true
                }
            }.value
            switch result {
            case .success(true):
                openManagement(); management?.showWeekly()
            case .success(false):
                NSWorkspace.shared.activateFileViewerSelecting([OpenAIKeychain.setupFile])
            case .failure(let error):
                let alert = NSAlert()
                alert.messageText = "无法导入 OpenAI API key"
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
        }
    }

    private func runWeeklyLiveVerification() {
        Task {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("PromptInjector-Weekly-" + UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let library = PromptLibrary(repository: SQLitePromptRepository(url: directory.appendingPathComponent("library.sqlite3")))
            let period = WeeklyPeriod.previous(to: Date())
            do {
                if CommandLine.arguments.contains("--import-openai-setup-key") {
                    try await Task.detached { try OpenAIKeychain.importSetupFile() }.value
                }
                let candidates = WeeklyCandidate.shortlist(try await V2EXWeeklySource().collect(), in: period)
                guard !candidates.isEmpty else { throw WeeklyDigestFailure.unreadableFeed }
                print("weekly candidates period=\(period.id) source=V2EX count=\(candidates.count)")
                let issue = try await WeeklyDigestRefresh(source: StaticWeeklySource(posts: candidates)).update(period: period, library: library)
                let stored = try await library.weeklyDigestState()
                guard let issue, stored.issue == issue else { throw WeeklyDigestFailure.staleIssue }
                print("weekly live period=\(period.id) source=V2EX candidates=\(candidates.count) model=\(OpenAIWeeklyClient.model) cards=\(issue.cards.count) persisted=true")
                let preview = issue.cards.map { card in
                    ["platform": card.platform, "title": card.title, "summary": card.summary,
                     "action": card.action, "url": card.url.absoluteString]
                }
                let encoded = try JSONEncoder().encode(preview)
                print("weekly preview " + String(decoding: encoded, as: UTF8.self))
                NSApp.terminate(nil)
            } catch {
                fputs("weekly live failed: \(error.localizedDescription)\n", stderr)
                Darwin.exit(1)
            }
        }
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if terminationReady { return .terminateNow }
        if terminationInProgress { return .terminateCancel }
        guard let library = applicationLibrary else { return .terminateNow }
        terminationInProgress = true
        companion?.surface.voice.cancel()
        DiagnosticLog.shared.write(.appStopping, fields: .init(stage: "drain-library"))
        let finish: (Bool) -> Void = { [weak self] saved in
            guard let self else { return }
            guard saved else { self.terminationInProgress = false; self.management?.show(); return }
            Task { @MainActor in
                await self.loadingConversation?.value
                if let conversation = self.conversation, !(await conversation.shutdown()) {
                    self.terminationInProgress = false
                    if self.companion?.isPresented != true { self.toggleCompanion() }
                    return
                }
                library.flush {
                    self.terminationReady = true; self.terminationInProgress = false
                    NSApp.terminate(nil)
                }
            }
        }
        if let management, management.needsTerminationSave {
            management.prepareForTermination(finish)
        } else { finish(true) }
        // Unwind the current task before durable writes finish; terminateLater's modal loop blocks their main-queue callbacks.
        return .terminateCancel
    }
    @objc private func requestAccessibility() { AccessibilityAccess.request() }
    func applicationDidBecomeActive(_ notification: Notification) { AccessibilityAccess.refresh() }
    private func setupMenu() {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menuIcon = DesignAssets.image("MenuBar")
        menuIcon?.size = NSSize(width: 18, height: 18)
        status?.button?.image = menuIcon
        status?.button?.setAccessibilityLabel("Prompt Injector")
        status?.button?.toolTip = "Prompt Injector"
        status?.button?.target = self
        status?.button?.action = #selector(statusItemClicked(_:))
        status?.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        let menu = NSMenu()
        let manage = NSMenuItem(title: "管理内容…", action: #selector(openManagement), keyEquivalent: ",")
        manage.target = self; menu.addItem(manage)
        let statistics = NSMenuItem(title: "使用统计", action: #selector(openStatistics), keyEquivalent: "")
        statistics.target = self; menu.addItem(statistics)
        let openAI = NSMenuItem(title: "导入 OpenAI API key…", action: #selector(importWeeklyOpenAIKey), keyEquivalent: "")
        openAI.target = self; menu.addItem(openAI)
        menu.addItem(.separator())
        let shortcuts = NSMenu(title: "唤醒快捷键")
        for (index, option) in shortcutOptions.enumerated() {
            let item = NSMenuItem(title: option.title, action: #selector(changeShortcut(_:)), keyEquivalent: "")
            item.target = self; item.tag = index; item.state = index == selectedShortcut ? .on : .off
            shortcutItems.append(item); shortcuts.addItem(item)
        }
        let shortcutsItem = NSMenuItem(title: "唤醒快捷键", action: nil, keyEquivalent: "")
        shortcutsItem.submenu = shortcuts; menu.addItem(shortcutsItem)
        let permission = NSMenuItem(title: "辅助功能权限…", action: #selector(requestAccessibility), keyEquivalent: "")
        permission.target = self; menu.addItem(permission)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "退出", action: #selector(quit), keyEquivalent: "q")
        quit.target = self; menu.addItem(quit)
        if ReviewSession.isolated {
            for item in [openAI, shortcutsItem, permission] { menu.removeItem(item) }
        }
        let main: NSMenu
        if ReviewSession.isolated {
            let reviewMenu = ReviewMainMenu()
            reviewMenu.toggleLauncher = { [weak self] in self?.toggle() }
            main = reviewMenu
        } else {
            main = NSMenu()
        }
        let appItem = NSMenuItem(); appItem.submenu = menu
        main.addItem(appItem)
        let edit = NSMenu(title: "编辑")
        edit.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "z"); redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let editItem = NSMenuItem(); editItem.submenu = edit; main.addItem(editItem)
        let windows = NSMenu(title: "窗口")
        windows.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let fullScreen = windows.addItem(withTitle: "进入／退出全屏幕", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fullScreen.keyEquivalentModifierMask = [.control, .command]
        let windowItem = NSMenuItem(); windowItem.submenu = windows; main.addItem(windowItem)
        NSApp.mainMenu = main
    }
    @objc private func statusItemClicked(_ button: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            let menu = NSApp.mainMenu?.items.first?.submenu?.copy() as? NSMenu
            let point = NSPoint(x: button.bounds.minX, y: button.isFlipped ? button.bounds.maxY : button.bounds.minY)
            menu?.popUp(positioning: nil, at: point, in: button)
            return
        }
        openManagement()
    }

    private func registerShortcut() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let pointer = Unmanaged.passUnretained(self).toOpaque()
        let handlerStatus = InstallEventHandler(GetApplicationEventTarget(), { _, event, data in
            guard let data, let event else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let result = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard result == noErr, let route = CompanionShortcut.route(hotKeyID) else { return OSStatus(eventNotHandledErr) }
            let app = Unmanaged<AppDelegate>.fromOpaque(data).takeUnretainedValue()
            DispatchQueue.main.async {
                if route == .chat { app.toggleCompanion() } else { app.toggle() }
            }
            return noErr
        }, 1, &spec, pointer, &hotKeyHandler)
        guard handlerStatus == noErr else {
            DiagnosticLog.shared.write(.shortcutFailed, level: .error, fields: .init(stage: "handler", systemCode: Int(handlerStatus)))
            status?.button?.toolTip = "快捷键不可用"
            return
        }
        installShortcut(min(selectedShortcut, shortcutOptions.count - 1))
        let result = RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey), CompanionShortcut.chatID,
                                         GetApplicationEventTarget(), 0, &companionKey)
        if result == noErr {
            if hotKey != nil { status?.button?.toolTip = "Prompt Injector" }
            DiagnosticLog.shared.write(.shortcutRegistered, fields: .init(stage: "companion"))
        } else {
            companionKey = nil
            DiagnosticLog.shared.write(.shortcutFailed, level: .warning, fields: .init(stage: "companion", systemCode: Int(result)))
        }
    }
    @objc private func changeShortcut(_ sender: NSMenuItem) { installShortcut(sender.tag) }
    private func installShortcut(_ index: Int) {
        guard shortcutOptions.indices.contains(index) else { return }
        if hotKey != nil && selectedShortcut == index { return }
        var candidate: EventHotKeyRef?
        let result = RegisterEventHotKey(UInt32(kVK_Space), shortcutOptions[index].carbon, EventHotKeyID(signature: 0x50494E4A, id: UInt32(index + 1)), GetApplicationEventTarget(), 0, &candidate)
        if result == noErr {
            DiagnosticLog.shared.write(.shortcutRegistered, fields: .init(shortcutIndex: index))
            if let hotKey { UnregisterEventHotKey(hotKey) }
            hotKey = candidate
            UserDefaults.standard.set(index, forKey: "launcher.shortcut.v1")
            shortcutItems.forEach { $0.state = $0.tag == index ? .on : .off }
            status?.button?.toolTip = companionKey == nil ? "⌥Space 不可用，右键打开伴侣窗口" : "Prompt Injector"
        }
        if result != noErr {
            DiagnosticLog.shared.write(.shortcutFailed, level: .error, fields: .init(stage: "registration", systemCode: Int(result), shortcutIndex: index))
            status?.button?.toolTip = "快捷键被占用"
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // A visible launcher also counts as a window here. Only defer to AppKit
        // when the actual management window is already on screen.
        if flag, let window = management?.window, window.isVisible, !window.isMiniaturized,
           controller?.isPresented != true, companion?.isPresented != true { return true }
        openManagement()
        return false
    }
    func applicationWillTerminate(_ notification: Notification) {
        if ReviewSession.isolated { ReviewSession.clipboard.releaseGlobally() }
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let companionKey { UnregisterEventHotKey(companionKey) }
        if let hotKeyHandler { RemoveEventHandler(hotKeyHandler) }
        DiagnosticLog.shared.write(.appStopped)
        DiagnosticLog.shared.flush()
    }
}

enum CompanionShortcut: Equatable {
    case launcher, chat
    static let chatID = EventHotKeyID(signature: 0x50494E4A, id: 3)
    static func route(_ key: EventHotKeyID) -> Self? {
        guard key.signature == chatID.signature else { return nil }
        switch key.id {
        case 1, 2: return .launcher
        case chatID.id: return .chat
        default: return nil
        }
    }
}

extension AppDelegate {
    private func installCompanionFallback() {
        // Classic or another app may already own Option-Space. Never change their settings.
        let item = NSMenuItem(title: "伴侣窗口", action: #selector(toggleCompanion), keyEquivalent: "")
        item.target = self
        NSApp.mainMenu?.items.first?.submenu?.insertItem(item, at: 1)
        if !ReviewSession.isolated { status?.button?.toolTip = "⌥Space 不可用，右键打开伴侣窗口" }
    }

    private func hideCompanion() {
        wantsCompanion = false
        if companion?.isPresented == true { companion?.hide() }
    }

    @objc private func toggleCompanion() {
        guard !terminationInProgress else { return }
        if let controller, controller.isPresented { controller.hide(animated: false) }
        if let conversation {
            presentConversation(conversation)
            return
        }
        wantsCompanion.toggle()
        loadConversation()
    }

    private func presentConversation(_ runtime: CompanionCoordinator) {
        if companion == nil { companion = CompanionWindowController(model: runtime.model) }
        companion?.toggle()
    }

    private func loadConversation() {
        if let conversation {
            management?.root.companion.bind(conversation.model)
            return
        }
        guard loadingConversation == nil else { return }
        loadingConversation = Task { @MainActor in
            defer { self.loadingConversation = nil }
            let isolated = ReviewSession.isolated
            let root = isolated ? ReviewSession.directory : SQLitePromptRepository.defaultURL.deletingLastPathComponent()
            let url = root.appendingPathComponent("Companion/conversations.sqlite3")
            do {
                let store = try await Task.detached { try CompanionStore(url: url, log: .shared) }.value
                let service: CompanionAPI = isolated ? CompanionPreviewAPI() : CompanionOpenAI()
                let runtime = CompanionCoordinator(store: store, api: service, log: .shared, autoSchedule: !isolated)
                try await runtime.restore()
                conversation = runtime
                if management?.root.page == .companion { management?.root.companion.bind(runtime.model) }
                if wantsCompanion && !terminationInProgress { presentConversation(runtime) }
            } catch {
                DiagnosticLog.shared.write(.companionFailed, level: .error, fields: .init(stage: "open"))
                management?.root.companion.loadFailed(CompanionCoordinator.message(for: error))
                guard wantsCompanion && !terminationInProgress else { return }
                wantsCompanion = false
                let alert = NSAlert()
                alert.messageText = "无法打开伴侣窗口"
                alert.informativeText = CompanionCoordinator.message(for: error)
                alert.runModal()
            }
        }
    }
}
