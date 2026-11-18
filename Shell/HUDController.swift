import AppKit
import Observation
import SwiftUI

/// 라이브 HUD 창 (A-04). 포커스를 빼앗지 않고, 항상 위, 모든 공간·전체 화면 위에 뜬다.
/// 화면 공유에는 보이지 않게 한다(Q-09, `sharingType = .none`; 실제 공유로 확인 필요).
final class HUDController {
    private let panel: NSPanel
    private let model: AppModel
    private var contentHeight: CGFloat = 120
    private var moveObserver: NSObjectProtocol?
    private static let originKey = "hudOrigin"

    init(model: AppModel, commands: ShellCommands) {
        self.model = model
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: HUDMetrics.width, height: 120),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.sharingType = .none
        panel.animationBehavior = .none

        let hosting = NSHostingView(rootView: HUDView(model: model, commands: commands) { [weak self] height in
            self?.contentHeightDidChange(height)
        })
        hosting.sizingOptions = []
        panel.contentView = MaterialBackground.make(content: hosting, cornerRadius: 16, role: .hud)

        moveObserver = NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveOrigin() }
        }
        observeVisibility()
    }

    private func observeVisibility() {
        withObservationTracking {
            let visible = model.hudVisible
            DispatchQueue.main.async { [weak self] in self?.apply(visible: visible) }
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeVisibility() }
        }
    }

    private func apply(visible: Bool) {
        if visible, !panel.isVisible {
            panel.setFrame(frame(height: contentHeight), display: true)
            panel.orderFrontRegardless()
        } else if !visible, panel.isVisible {
            panel.orderOut(nil)
        }
    }

    private func contentHeightDidChange(_ height: CGFloat) {
        guard abs(height - contentHeight) > 0.5 else { return }
        contentHeight = height
        guard panel.isVisible else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // 아래쪽 모서리를 고정하고 위로 자란다
            var frame = self.panel.frame
            frame.size.height = height
            self.panel.setFrame(self.clamped(frame), display: true)
        }
    }

    private func frame(height: CGFloat) -> NSRect {
        let screen = NSScreen.main ?? NSScreen.screens[0]
        var origin: NSPoint
        if let saved = UserDefaults.standard.string(forKey: Self.originKey).map(NSPointFromString), saved != .zero {
            origin = saved
        } else {
            // 기본은 오른쪽 아래 (시안 E)
            origin = NSPoint(x: screen.visibleFrame.maxX - HUDMetrics.width - HUDMetrics.margin,
                             y: screen.visibleFrame.minY + HUDMetrics.margin)
        }
        return clamped(NSRect(origin: origin, size: NSSize(width: HUDMetrics.width, height: height)))
    }

    /// 화면 밖으로 나가지 않게 (높이가 늘어날 때도).
    private func clamped(_ rect: NSRect) -> NSRect {
        guard let screen = NSScreen.screens.first(where: { $0.visibleFrame.intersects(rect) }) ?? NSScreen.main else { return rect }
        let visible = screen.visibleFrame
        var r = rect
        r.size.height = min(r.height, visible.height * 0.6)
        r.origin.x = min(max(r.minX, visible.minX), visible.maxX - r.width)
        r.origin.y = min(max(r.minY, visible.minY), visible.maxY - r.height)
        return r.integral
    }

    private func saveOrigin() {
        UserDefaults.standard.set(NSStringFromPoint(panel.frame.origin), forKey: Self.originKey)
    }

    #if DEBUG
    var debugWindow: NSWindow { panel }
    #endif
}
