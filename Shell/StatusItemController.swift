import AppKit
import MeariKit
import Observation

/// 메뉴바 아이콘 (A-01). 좌클릭 = 패널, 우클릭·⌃클릭 = 빠른 메뉴, ⌥클릭 = 바로 녹음 시작/종료.
final class StatusItemController: NSObject {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let model: AppModel
    private let shell: ShellCoordinator
    private var ticker: Timer?

    init(model: AppModel, shell: ShellCoordinator) {
        self.model = model
        self.shell = shell
        super.init()
        // 사용자가 ⌘ 드래그로 옮긴 위치를 기억한다 (A-16 5).
        statusItem.autosaveName = "MeariStatusItem"
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(handleClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageLeading
        }
        observeModel()
    }

    /// 아이콘 버튼의 화면 좌표. 아이콘이 화면에 보이지 않으면 nil.
    /// 판단은 위치로만 한다: 화면 밖이거나 노치와 겹치면 가려진 것으로 본다.
    /// 상태 막대 창의 occlusionState는 아이콘이 보일 때도 visible을 주지 않아서 쓰지 않는다 (2026-11-18 이 Mac에서 확인).
    var visibleButtonFrame: NSRect? {
        guard let button = statusItem.button, let window = button.window, window.isVisible else { return nil }
        let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(frame) }) else { return nil }
        if let notch = Self.notchRect(on: screen), frame.intersects(notch) { return nil }
        return frame
    }

    /// 노치 영역 (노치가 없는 화면이면 nil). 노치 좌우의 보조 영역 사이 공간이다.
    static func notchRect(on screen: NSScreen) -> NSRect? {
        guard let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea else { return nil }
        let width = right.minX - left.maxX
        guard width > 0 else { return nil }
        return NSRect(x: left.maxX, y: min(left.minY, right.minY), width: width, height: max(left.height, right.height))
    }

    #if DEBUG
    var debugWindow: NSWindow? { statusItem.button?.window }

    /// 노치 검사 값 확인용.
    var debugPlacement: String {
        guard let button = statusItem.button, let window = button.window else { return "no button window" }
        let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
        let screen = NSScreen.screens.first { $0.frame.intersects(frame) }
        let notch = screen.flatMap(Self.notchRect(on:))
        return "frame=\(frame) occlusionVisible=\(window.occlusionState.contains(.visible)) screen=\(screen?.frame ?? .zero) notch=\(notch.map { "\($0)" } ?? "none")"
    }
    #endif

    func setHighlighted(_ highlighted: Bool) {
        statusItem.button?.highlight(highlighted)
    }

    // MARK: - 클릭

    @objc private func handleClick(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let flags = event?.modifierFlags ?? []
        if event?.type == .rightMouseUp || flags.contains(.control) {
            showQuickMenu()
        } else if flags.contains(.option) {
            shell.toggleRecording()
        } else {
            shell.togglePanel()
        }
    }

    private func showQuickMenu() {
        shell.closePanel()
        statusItem.menu = shell.makeQuickMenu()
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    // MARK: - 그리기

    private func observeModel() {
        withObservationTracking {
            render()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeModel() }
        }
    }

    private func render() {
        guard let button = statusItem.button else { return }
        let phase = model.phase
        let showsTime = model.showsElapsedInMenuBar

        switch phase {
        case .idle:
            button.image = Self.symbol("waveform", template: true)
            button.attributedTitle = NSAttributedString()
            button.setAccessibilityLabel("메아리")
        case .recording:
            button.image = Self.symbol("record.circle.fill", color: .systemRed)
            button.setAccessibilityLabel("메아리, 녹음 중")
        case .paused:
            button.image = Self.symbol("pause.circle", template: true)
            button.setAccessibilityLabel("메아리, 일시정지")
        }

        if phase == .idle || !showsTime {
            button.attributedTitle = NSAttributedString()
        } else {
            renderElapsed()
        }
        updateTicker(running: phase == .recording && showsTime)
    }

    private func renderElapsed() {
        guard let button = statusItem.button else { return }
        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular)
        button.attributedTitle = NSAttributedString(
            string: " " + MeariFormat.clock(model.elapsed()),
            attributes: [.font: font]
        )
    }

    private func updateTicker(running: Bool) {
        if running {
            guard ticker == nil else { return }
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.renderElapsed() }
            }
            timer.tolerance = 0.05
            // 메뉴가 열려 있는 동안에도 갱신한다.
            RunLoop.main.add(timer, forMode: .common)
            ticker = timer
        } else {
            ticker?.invalidate()
            ticker = nil
        }
    }

    private static func symbol(_ name: String, template: Bool = false, color: NSColor? = nil) -> NSImage? {
        var config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        if let color {
            config = config.applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        }
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        image?.isTemplate = template
        return image
    }
}
