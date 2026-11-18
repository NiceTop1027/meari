import AppKit
import SwiftUI

/// 설정 창 (A-06). 시스템 설정 앱처럼 툴바 탭을 쓰는 NSTabViewController.
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private let onClose: () -> Void

    init(model: AppModel, onKeysChanged: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.onClose = onClose
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        tabs.addTabViewItem(Self.tab("일반", symbol: "gearshape", view: GeneralSettingsView(model: model)))
        tabs.addTabViewItem(Self.tab("AI", symbol: "key", view: APIKeySettingsView(onSaved: onKeysChanged)))

        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func present() {
        if window?.isVisible == false { window?.center() }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func windowWillClose(_ notification: Notification) {
        DispatchQueue.main.async { [onClose] in onClose() }
    }

    private static func tab<Content: View>(_ title: String, symbol: String, view: Content) -> NSTabViewItem {
        let hosting = NSHostingController(rootView: view.frame(width: 480))
        hosting.sizingOptions = [.preferredContentSize]
        hosting.title = title // 창 제목으로 전달된다 (없으면 "무제")
        let item = NSTabViewItem(viewController: hosting)
        item.label = title
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        return item
    }
}
