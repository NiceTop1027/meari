import AppKit
import SwiftUI

/// 메뉴바 패널 창. 포커스를 가져가지 않는 패널이지만, 메모 입력을 위해 키 창은 될 수 있다 (A-02).
final class MenuBarPanel: NSPanel {
    var onCancel: (() -> Void)?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: PanelMetrics.width, height: 320),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        isFloatingPanel = true
        level = .statusBar
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovable = false
        isReleasedWhenClosed = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

enum PanelMetrics {
    static let width: CGFloat = 360
    static let maxHeight: CGFloat = 600
    static let gapBelowMenuBar: CGFloat = 6
    static let screenMargin: CGFloat = 8
    static let cornerRadius: CGFloat = 14
}

/// 패널 열기·닫기·위치·크기를 맡는다.
final class PanelController {
    private let panel = MenuBarPanel()
    private let model: AppModel
    private weak var shell: ShellCoordinator?
    private let anchorFrame: () -> NSRect?
    private var contentHeight: CGFloat = 320
    private var monitors: [Any] = []
    private var isClosing = false

    init(model: AppModel, shell: ShellCoordinator, anchorFrame: @escaping () -> NSRect?) {
        self.model = model
        self.shell = shell
        self.anchorFrame = anchorFrame

        let root = PanelView(model: model, commands: shell.commands) { [weak self] height in
            self?.contentHeightDidChange(height)
        }
        let hosting = NSHostingView(rootView: root)
        hosting.sizingOptions = []
        panel.contentView = MaterialBackground.make(content: hosting, cornerRadius: PanelMetrics.cornerRadius, role: .panel)
        panel.onCancel = { [weak self] in self?.close() }
        // 시작할 때 뷰 계층을 미리 만들어 둔다 (열림 목표 ≤ 100ms).
        panel.setFrame(NSRect(x: -10_000, y: -10_000, width: PanelMetrics.width, height: PanelMetrics.maxHeight), display: false)
        panel.contentView?.layoutSubtreeIfNeeded()
    }

    var isShown: Bool { panel.isVisible && !isClosing }

    #if DEBUG
    var debugWindow: NSWindow { panel }
    #endif

    func toggle() {
        isShown ? close() : show()
    }

    func show() {
        guard !isShown else { return }
        isClosing = false
        model.refreshInputDevice()
        let anchor = anchorFrame()
        model.statusItemHidden = anchor == nil
        // 바뀐 상태를 SwiftUI가 그리게 해서 새 내용 높이를 먼저 받는다.
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()

        let final = targetFrame(anchor: anchor)
        panel.setFrame(final, display: true)
        panel.alphaValue = 1
        panel.makeKeyAndOrderFront(nil)
        panel.invalidateShadow()
        animateIn()
        shell?.panelVisibilityChanged(true)
        installMonitors()
    }

    func close() {
        guard panel.isVisible, !isClosing else { return }
        isClosing = true
        removeMonitors()
        shell?.panelVisibilityChanged(false)
        let duration = 0.12
        if let layer = panel.contentView?.layer {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            fade.duration = duration
            fade.fillMode = .forwards
            fade.isRemovedOnCompletion = false
            layer.add(fade, forKey: Self.fadeKey)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self, self.isClosing else { return }
            self.panel.orderOut(nil)
            self.panel.contentView?.layer?.removeAnimation(forKey: Self.fadeKey)
            self.isClosing = false
        }
    }

    private static let fadeKey = "meari.panel.fade"

    /// 위에서 4pt 내려오며 페이드 (5.7: 스프링 응답 0.25s, 감쇠 1.0). 동작 줄이기면 페이드만.
    /// NSWindow animator(프레임·알파)는 이 패널에서 실행되지 않아서 내용 레이어에 Core Animation으로 건다.
    private func animateIn() {
        guard let layer = panel.contentView?.layer else { return }
        layer.removeAnimation(forKey: Self.fadeKey)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.2
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(fade, forKey: Self.fadeKey)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let slide = CASpringAnimation(perceptualDuration: 0.25, bounce: 0)
            slide.keyPath = "transform.translation.y"
            slide.fromValue = 4
            slide.toValue = 0
            layer.add(slide, forKey: "meari.panel.slide")
        }
    }

    func setPinned(_ pinned: Bool) {
        model.isPanelPinned = pinned
        if isShown {
            removeMonitors()
            installMonitors()
        }
    }

    // MARK: - 크기·위치

    private func contentHeightDidChange(_ height: CGFloat) {
        guard abs(height - contentHeight) > 0.5 else { return }
        contentHeight = height
        guard panel.isVisible, !isClosing else { return }
        // SwiftUI 레이아웃 도중에 창 크기를 바꾸면 무시되므로 다음 런루프에서 바꾼다.
        DispatchQueue.main.async { [weak self] in self?.applyContentHeight() }
    }

    private func applyContentHeight() {
        guard panel.isVisible, !isClosing else { return }
        let target = targetFrame(anchor: anchorFrame())
        guard target != panel.frame else { return }
        panel.setFrame(target, display: true)
        panel.invalidateShadow()
    }

    private func clampedHeight(on screen: NSScreen?) -> CGFloat {
        let available = (screen?.visibleFrame.height ?? PanelMetrics.maxHeight) - PanelMetrics.gapBelowMenuBar * 2
        return min(contentHeight, PanelMetrics.maxHeight, available)
    }

    private func targetFrame(anchor: NSRect?) -> NSRect {
        let width = PanelMetrics.width
        let screen = anchor.flatMap { a in NSScreen.screens.first { $0.frame.intersects(a) } } ?? NSScreen.main ?? NSScreen.screens[0]
        let visible = screen.visibleFrame
        let height = clampedHeight(on: screen)
        let top = visible.maxY - PanelMetrics.gapBelowMenuBar
        var x: CGFloat
        if let anchor {
            x = anchor.midX - width / 2
        } else {
            // 아이콘을 못 찾으면 화면 오른쪽 위 (A-16 2).
            x = visible.maxX - width
        }
        x = min(max(x, visible.minX + PanelMetrics.screenMargin), visible.maxX - width - PanelMetrics.screenMargin)
        return NSRect(x: x, y: top - height, width: width, height: height).integral
    }

    // MARK: - 바깥 클릭으로 닫기

    private func installMonitors() {
        guard monitors.isEmpty, !model.isPanelPinned else { return }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] event in
            MainActor.assumeIsolated {
                guard let self else { return }
                // 패널 안 클릭과 메뉴바 아이콘 클릭(토글이 처리)은 그냥 둔다.
                // 상태 막대 창 클래스는 비공개라서 클래스 이름으로 구분한다.
                if event.window === self.panel { return }
                if let window = event.window, window.className.contains("StatusBarWindow") { return }
                self.close()
            }
            return event
        }) {
            monitors.append(local)
        }
    }

    private func removeMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }
}
