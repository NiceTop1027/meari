import AppKit
import MeariKit
import OSLog

final class AppDelegate: NSObject, NSApplicationDelegate, ShellCoordinator {
    private var model: AppModel!
    private var statusItem: StatusItemController!
    private var panel: PanelController!
    private var libraryWindow: LibraryWindowController?
    private var settingsWindow: SettingsWindowController?
    private let log = Logger(subsystem: "com.me.meari", category: "ui")

    lazy var commands = ShellCommands(
        toggleRecording: { [weak self] in self?.toggleRecording() },
        togglePause: { [weak self] in self?.model.togglePause() },
        openLibrary: { [weak self] id in self?.showLibrary(selecting: id) },
        openSettings: { [weak self] in self?.showSettings() },
        togglePin: { [weak self] in
            guard let self else { return }
            self.panel.setPinned(!self.model.isPanelPinned)
        }
    )

    // MARK: - 수명주기

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenuBuilder.make(target: self)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        model = AppModel(library: LibraryStore.makeInitial())
        statusItem = StatusItemController(model: model, shell: self)
        panel = PanelController(model: model, shell: self) { [weak self] in
            self?.statusItem.visibleButtonFrame
        }
        registerHotKeys()
        handleLaunchArguments()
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
        center.register(Shortcut.pause.combo, name: "pause") { [weak self] in self?.model.togglePause() }
    }

    /// 개발 중 확인용 실행 인자: -MeariOpenPanel YES, -MeariOpenLibrary YES, -MeariStartRecording YES
    private func handleLaunchArguments() {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: "MeariStartRecording") { model.startRecording() }
        if defaults.bool(forKey: "MeariOpenLibrary") { showLibrary(selecting: nil) }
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
    private func runSnapshotScript() {
        let steps: [(TimeInterval, @MainActor @Sendable () -> Void)] = [
            (0.6, {
                FileHandle.standardError.write(Data("[snapshot] status item: \(self.statusItem.debugPlacement)\n".utf8))
                NSApp.appearance = NSAppearance(named: .aqua)
                self.showLibrary(selecting: nil)
                self.libraryWindow?.debugResize(to: NSSize(width: 1280, height: 800))
            }),
            (0.4, { self.panel.show() }),
            (0.8, {
                self.snapshotAll(suffix: "light")
                let p = self.panel.debugWindow
                FileHandle.standardError.write(Data("[snapshot] panel frame=\(p.frame) alpha=\(p.alphaValue) iconHidden=\(self.model.statusItemHidden)\n".utf8))
            }),
            (0.1, { NSApp.appearance = NSAppearance(named: .darkAqua) }),
            (0.8, { self.snapshotAll(suffix: "dark") }),
            (0.1, { self.model.startRecording() }),
            (0.8, {
                DebugSnapshot.write(self.panel.debugWindow, name: "panel-recording-dark")
                DebugSnapshot.write(self.libraryWindow?.window, name: "library-recording-dark")
                DebugSnapshot.write(self.statusItem.debugWindow, name: "statusitem-recording-dark")
            }),
            (0.1, { NSApp.appearance = NSAppearance(named: .aqua) }),
            (0.8, {
                DebugSnapshot.write(self.panel.debugWindow, name: "panel-recording-light")
                FileHandle.standardError.write(Data("[snapshot] recording panel frame=\(self.panel.debugWindow.frame)\n".utf8))
                DebugSnapshot.write(self.statusItem.debugWindow, name: "statusitem-recording-light")
            }),
            (0.1, { self.model.stopRecording(); self.libraryWindow?.debugResize(to: NSSize(width: 860, height: 520)) }),
            (0.8, { DebugSnapshot.write(self.libraryWindow?.window, name: "library-min-light") }),
            (0.1, { self.showSettings() }),
            (0.8, {
                DebugSnapshot.write(self.settingsWindow?.window, name: "settings-general-light")
                FileHandle.standardError.write(Data("[snapshot] status item later: \(self.statusItem.debugPlacement)\n".utf8))
            }),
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
        DebugSnapshot.write(statusItem.debugWindow, name: "statusitem-idle-\(suffix)")
    }
    #endif

    // MARK: - ShellCoordinator

    func togglePanel() { panel.toggle() }
    func closePanel() { panel.close() }

    func panelVisibilityChanged(_ visible: Bool) {
        statusItem.setHighlighted(visible)
    }

    func toggleRecording() {
        if model.isRecordingActive {
            let duration = model.stopRecording()
            log.info("녹음 종료 \(duration, format: .fixed(precision: 1))s")
        } else {
            model.startRecording()
            log.info("녹음 시작 mode=\(self.model.mode.rawValue, privacy: .public)")
        }
    }

    // MARK: - 창

    func showLibrary(selecting lectureID: Lecture.ID?) {
        panel.close()
        if libraryWindow == nil {
            libraryWindow = LibraryWindowController(model: model, commands: commands) { [weak self] in
                self?.updateActivationPolicy()
            }
        }
        libraryWindow?.present(selecting: lectureID)
        updateActivationPolicy()
    }

    func showSettings() {
        panel.close()
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController(model: model) { [weak self] in
                self?.updateActivationPolicy()
            }
        }
        NSApp.setActivationPolicy(.regular)
        settingsWindow?.present()
    }

    /// 창이 하나라도 열려 있으면 Dock·⌘Tab에 나타나고, 모두 닫히면 메뉴바 전용으로 돌아간다 (A-05).
    private func updateActivationPolicy() {
        let hasWindow = [libraryWindow?.window, settingsWindow?.window].contains { $0?.isVisible == true }
        let policy: NSApplication.ActivationPolicy = hasWindow ? .regular : .accessory
        if NSApp.activationPolicy() != policy {
            NSApp.setActivationPolicy(policy)
        }
        if hasWindow { NSApp.activate() }
    }

    // MARK: - 빠른 메뉴 (A-03)

    func makeQuickMenu() -> NSMenu {
        let menu = NSMenu()
        let recordTitle = model.isRecordingActive ? "녹음 종료" : "녹음 시작"
        menu.addItem(item(recordTitle, #selector(menuToggleRecording), key: "r"))
        if model.isRecordingActive {
            let pauseTitle = model.phase == .paused ? "재개" : "일시정지"
            menu.addItem(item(pauseTitle, #selector(menuTogglePause), key: "p"))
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
    @objc func menuTogglePause() { model.togglePause() }
    @objc func menuOpenLibrary() { showLibrary(selecting: nil) }
    @objc func menuOpenSettings() { showSettings() }
    @objc func menuOpenLecture(_ sender: NSMenuItem) {
        showLibrary(selecting: sender.representedObject as? UUID)
    }
}
