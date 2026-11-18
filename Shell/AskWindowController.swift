import AppKit
import MeariKit
import SwiftUI

/// "메아리에게 묻기" 창 (⌥⌘K).
final class AskWindowController: NSWindowController, NSWindowDelegate {
    let ask: AskModel
    private let onClose: () -> Void

    init(ask: AskModel, openSource: @escaping (AskDocument) -> Void, onClose: @escaping () -> Void) {
        self.ask = ask
        self.onClose = onClose
        let hosting = NSHostingController(rootView: AskView(ask: ask, openSource: openSource))
        hosting.sizingOptions = [.minSize]
        let window = NSWindow(contentViewController: hosting)
        window.title = "메아리에게 묻기"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.setContentSize(NSSize(width: 600, height: 680))
        window.center()
        window.setFrameAutosaveName("MeariAskWindow")
        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func present() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func windowWillClose(_ notification: Notification) {
        DispatchQueue.main.async { [onClose] in onClose() }
    }
}
