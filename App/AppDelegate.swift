import AppKit
import MeariKit
import OSLog
import UniformTypeIdentifiers

final class AppDelegate: NSObject, NSApplicationDelegate, ShellCoordinator {
    private var model: AppModel!
    private var recorder: RecordingController!
    private var statusItem: StatusItemController!
    private var panel: PanelController!
    private var libraryWindow: LibraryWindowController?
    private var settingsWindow: SettingsWindowController?
    private var hud: HUDController!
    private var askModel: AskModel!
    private var askWindow: AskWindowController?
    private let log = Logger(subsystem: "com.me.meari", category: "ui")

    lazy var commands = ShellCommands(
        toggleRecording: { [weak self] in self?.toggleRecording() },
        togglePause: { [weak self] in self?.recorder.togglePause() },
        openLibrary: { [weak self] id in self?.showLibrary(selecting: id) },
        openSettings: { [weak self] in self?.showSettings() },
        togglePin: { [weak self] in
            guard let self else { return }
            self.panel.setPinned(!self.model.isPanelPinned)
        },
        importFiles: { [weak self] in self?.chooseFilesToImport() },
        openMicrophoneSettings: {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
        },
        retryTranscription: { [weak self] in self?.recorder.retryWaitingSessions() },
        regenerateNote: { [weak self] id in self?.recorder.regenerateNote(for: id) },
        toggleHUD: { [weak self] in self?.toggleHUD() },
        answerRecentQuestion: { [weak self] in self?.recorder.answerRecentQuestion() },
        dismissQuestion: { [weak self] id in self?.recorder.dismissQuestion(id) },
        openAsk: { [weak self] id in self?.showAsk(scope: id) },
        ask: { [weak self] text in
            self?.showAsk(scope: nil)
            self?.askModel.ask(text)
        },
        openLecture: { [weak self] id, time in self?.showLibrary(selecting: id, at: time) }
    )

    // MARK: - 수명주기

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenuBuilder.make(target: self)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let library = LibraryStore.makeInitial()
        library.reloadSessions()
        model = AppModel(library: library)
        recorder = RecordingController(model: model)
        askModel = AskModel(library: library, store: .app)
        statusItem = StatusItemController(model: model, shell: self)
        panel = PanelController(model: model, shell: self) { [weak self] in
            self?.statusItem.visibleButtonFrame
        }
        hud = HUDController(model: model, commands: commands)
        registerHotKeys()
        recorder.resumePendingWork()
        handleLaunchArguments()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // 녹음 중이면 청크를 닫고 끝낸다. 마무리·전사는 다음 실행 때 이어서 한다 (7.9).
        recorder.stopForTermination()
        return .terminateNow
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showLibrary(selecting: nil) }
        return true
    }

    private func registerHotKeys() {
        let center = HotKeyCenter.shared
        center.register(Shortcut.panel.combo, name: "panel") { [weak self] in self?.togglePanel() }
        center.register(Shortcut.record.combo, name: "record") { [weak self] in self?.toggleRecording() }
        center.register(Shortcut.pause.combo, name: "pause") { [weak self] in self?.recorder.togglePause() }
        center.register(Shortcut.hud.combo, name: "hud") { [weak self] in self?.toggleHUD() }
        center.register(Shortcut.ask.combo, name: "ask") { [weak self] in self?.recorder.answerRecentQuestion() }
        center.register(Shortcut.search.combo, name: "search") { [weak self] in self?.toggleAsk() }
    }

    /// ⌥⌘H 자막 창 보이기/숨기기. 녹음 중이 아니면 띄우지 않는다.
    func toggleHUD() {
        if model.hudVisible {
            model.hudVisible = false
        } else if model.isRecordingActive {
            model.hudVisible = true
        }
    }

    /// 개발 확인용 실행 인자:
    /// -MeariOpenPanel YES · -MeariOpenLibrary YES · -MeariStartRecording YES · -MeariRecordSeconds 8 · -MeariImportFile <경로>
    private func handleLaunchArguments() {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: "MeariStartRecording") {
            Task {
                await recorder.start()
                let seconds = defaults.double(forKey: "MeariRecordSeconds")
                if seconds > 0 {
                    try? await Task.sleep(for: .seconds(seconds))
                    recorder.stop()
                }
            }
        }
        if let id = defaults.string(forKey: "MeariRegenerateNote") {
            recorder.regenerateNote(for: id)
        }
        if let path = defaults.string(forKey: "MeariImportFile") {
            recorder.importFiles([URL(fileURLWithPath: path)])
        }
        if defaults.bool(forKey: "MeariOpenLibrary") { showLibrary(selecting: nil) }
        if defaults.bool(forKey: "MeariOpenSettings") { showSettings() }
        #if DEBUG
        if let question = defaults.string(forKey: "MeariAsk") {
            // 확인용: Ask 창을 열고 묻는다. -MeariSnapshotDir가 있으면 답이 온 뒤 창을 PNG로 남긴다.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self else { return }
                self.showAsk(scope: nil)
                self.askModel.onAnswered = { [weak self] _ in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        DebugSnapshot.write(self?.askWindow?.window, name: "ask")
                    }
                }
                self.askModel.ask(question)
            }
        }
        #endif
        #if DEBUG
        if defaults.bool(forKey: "MeariDemoLive") {
            // 스크린샷용 예시 화면: 녹음 중 화면(자막·질문 카드·자막 창)을 띄운다. 실제로 녹음하지 않는다.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let self else { return }
                self.model.didStartRecording(title: "운영체제 7주차", tracks: ["me"])
                self.model.liveActive = true
                self.model.debugFillLiveSample()
                self.model.hudVisible = true
                self.panel.show()
            }
        }
        #endif
        if defaults.bool(forKey: "MeariOpenPanel") {
            // 상태 아이콘 창이 자리 잡은 뒤에 연다.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.panel.show() }
        }
        #if DEBUG
        if DebugSnapshot.directory != nil { runSnapshotScript() }
        #endif
    }

    #if DEBUG
    /// 확인용 장면을 차례로 띄우고 PNG로 남긴다 (라이트/다크, 대기/녹음, 1280×800/최소 크기).
    /// 녹음 장면은 화면 상태만 바꾼다(실제 녹음 아님).
    private func runSnapshotScript() {
        let steps: [(TimeInterval, @MainActor @Sendable () -> Void)] = [
            (0.6, {
                NSApp.appearance = NSAppearance(named: .aqua)
                self.showLibrary(selecting: nil)
                self.libraryWindow?.debugResize(to: NSSize(width: 1280, height: 800))
            }),
            (0.4, { self.panel.show() }),
            (0.8, { self.snapshotAll(suffix: "light") }),
            (0.1, { NSApp.appearance = NSAppearance(named: .darkAqua) }),
            (0.8, { self.snapshotAll(suffix: "dark") }),
            (0.1, {
                self.model.didStartRecording(title: "11월 18일 (수) 강의", tracks: ["me"])
                self.model.liveActive = true
                self.model.hudVisible = true
                self.model.debugFillLiveSample()
            }),
            (0.8, {
                DebugSnapshot.write(self.panel.debugWindow, name: "panel-recording-dark")
                DebugSnapshot.write(self.libraryWindow?.window, name: "library-recording-dark")
                DebugSnapshot.write(self.hud.debugWindow, name: "hud-dark")
            }),
            (0.1, { NSApp.appearance = NSAppearance(named: .aqua) }),
            (0.8, {
                DebugSnapshot.write(self.panel.debugWindow, name: "panel-recording-light")
                DebugSnapshot.write(self.hud.debugWindow, name: "hud-light")
            }),
            (0.1, { self.model.didStopRecording(); self.libraryWindow?.debugResize(to: NSSize(width: 860, height: 520)) }),
            (0.8, { DebugSnapshot.write(self.libraryWindow?.window, name: "library-min-light") }),
            (0.1, { self.showSettings() }),
            (0.8, { DebugSnapshot.write(self.settingsWindow?.window, name: "settings-general-light") }),
        ]
        var delay: TimeInterval = 0
        for (wait, step) in steps {
            delay += wait
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: step)
        }
    }

    private func snapshotAll(suffix: String) {
        DebugSnapshot.write(panel.debugWindow, name: "panel-idle-\(suffix)")
        DebugSnapshot.write(libraryWindow?.window, name: "library-1280-\(suffix)")
    }
    #endif

    // MARK: - ShellCoordinator

    func togglePanel() { panel.toggle() }
    func closePanel() { panel.close() }

    func panelVisibilityChanged(_ visible: Bool) {
        statusItem.setHighlighted(visible)
    }

    func toggleRecording() {
        recorder.toggle()
    }

    // MARK: - 창

    func showLibrary(selecting lectureID: Lecture.ID?, at time: TimeInterval? = nil) {
        panel.close()
        if libraryWindow == nil {
            libraryWindow = LibraryWindowController(model: model, commands: commands) { [weak self] in
                self?.updateActivationPolicy()
            }
        }
        libraryWindow?.present(selecting: lectureID, at: time)
        updateActivationPolicy()
    }

    /// "메아리에게 묻기" 창 (M-02). 강의 ID를 주면 그 강의만 범위로.
    func showAsk(scope lectureID: Lecture.ID?) {
        panel.close()
        if askWindow == nil {
            askWindow = AskWindowController(ask: askModel, openSource: { [weak self] document in
                self?.showLibrary(selecting: document.sessionID, at: document.time)
            }) { [weak self] in
                self?.updateActivationPolicy()
            }
        }
        if lectureID != nil || askModel.turns.isEmpty { askModel.scopeLectureID = lectureID }
        askWindow?.present()
        updateActivationPolicy()
    }

    /// ⌥⌘K: 열려 있으면 닫고, 아니면 연다.
    func toggleAsk() {
        if let window = askWindow?.window, window.isVisible, window.isKeyWindow {
            window.performClose(nil)
        } else {
            showAsk(scope: nil)
        }
    }

    func showSettings() {
        panel.close()
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController(model: model, onKeysChanged: { [weak self] in
                self?.recorder.retryWaitingSessions()
            }) { [weak self] in
                self?.updateActivationPolicy()
            }
        }
        NSApp.setActivationPolicy(.regular)
        settingsWindow?.present()
    }

    /// 창이 하나라도 열려 있으면 Dock·⌘Tab에 나타나고, 모두 닫히면 메뉴바 전용으로 돌아간다 (A-05).
    private func updateActivationPolicy() {
        let hasWindow = [libraryWindow?.window, settingsWindow?.window, askWindow?.window].contains { $0?.isVisible == true }
        let policy: NSApplication.ActivationPolicy = hasWindow ? .regular : .accessory
        if NSApp.activationPolicy() != policy {
            NSApp.setActivationPolicy(policy)
        }
        if hasWindow { NSApp.activate() }
    }

    /// 파일 가져오기 (C-05)
    func chooseFilesToImport() {
        panel.close()
        let open = NSOpenPanel()
        open.title = "가져올 오디오 파일"
        open.prompt = "가져오기"
        open.allowsMultipleSelection = true
        open.canChooseDirectories = false
        open.allowedContentTypes = AudioImporter.supportedExtensions.compactMap { UTType(filenameExtension: $0) }
        NSApp.activate()
        guard open.runModal() == .OK else { return }
        recorder.importFiles(open.urls)
    }

    // MARK: - 빠른 메뉴 (A-03)

    func makeQuickMenu() -> NSMenu {
        let menu = NSMenu()
        let recordTitle = model.isRecordingActive ? "녹음 종료" : "녹음 시작"
        menu.addItem(item(recordTitle, #selector(menuToggleRecording), key: "r"))
        if model.isRecordingActive {
            let pauseTitle = model.phase == .paused ? "재개" : "일시정지"
            menu.addItem(item(pauseTitle, #selector(menuTogglePause), key: "p"))
            menu.addItem(item(model.hudVisible ? "자막 창 숨기기" : "자막 창 보기", #selector(menuToggleHUD), key: "h"))
            menu.addItem(item("방금 질문 답해 줘", #selector(menuAnswerRecent), key: "a"))
        }
        menu.addItem(.separator())

        let recentItem = NSMenuItem(title: "최근 노트", action: nil, keyEquivalent: "")
        let recentMenu = NSMenu()
        let recent = model.library.recentLectures.prefix(5)
        if recent.isEmpty {
            let empty = NSMenuItem(title: "아직 노트가 없어요", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            recentMenu.addItem(empty)
        }
        for lecture in recent {
            let entry = NSMenuItem(title: lecture.displayTitle, action: #selector(menuOpenLecture(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = lecture.id
            recentMenu.addItem(entry)
        }
        recentItem.submenu = recentMenu
        menu.addItem(recentItem)
        let askItem = item("메아리에게 묻기…", #selector(menuOpenAsk), key: "k")
        menu.addItem(askItem)
        menu.addItem(item("파일 가져오기…", #selector(menuImportFiles)))
        menu.addItem(item("라이브러리 열기", #selector(menuOpenLibrary)))
        menu.addItem(.separator())
        let settings = item("설정…", #selector(menuOpenSettings), key: ",")
        settings.keyEquivalentModifierMask = [.command]
        menu.addItem(settings)
        menu.addItem(item("메아리 종료", #selector(NSApplication.terminate(_:)), key: "q", modifiers: [.command], target: NSApp))
        return menu
    }

    private func item(
        _ title: String,
        _ action: Selector,
        key: String = "",
        modifiers: NSEvent.ModifierFlags = [.option, .command],
        target: AnyObject? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = key.isEmpty ? [] : modifiers
        item.target = target ?? self
        return item
    }

    @objc func menuToggleRecording() { toggleRecording() }
    @objc func menuTogglePause() { recorder.togglePause() }
    @objc func menuOpenLibrary() { showLibrary(selecting: nil) }
    @objc func menuOpenSettings() { showSettings() }
    @objc func menuImportFiles() { chooseFilesToImport() }
    @objc func menuOpenAsk() { showAsk(scope: nil) }
    @objc func menuToggleHUD() { toggleHUD() }
    @objc func menuAnswerRecent() { recorder.answerRecentQuestion() }
    @objc func menuOpenLecture(_ sender: NSMenuItem) {
        showLibrary(selecting: sender.representedObject as? String)
    }
}
