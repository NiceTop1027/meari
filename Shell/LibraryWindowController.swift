import AppKit
import MeariKit
import Observation
import SwiftUI

/// 라이브러리에서 무엇을 보고 있는지. 패널·메뉴에서 특정 노트를 열 때 바깥에서 바꾼다.
@Observable
final class LibrarySelection {
    struct SeekRequest: Equatable {
        var lectureID: Lecture.ID
        var time: TimeInterval
        var token = UUID()
    }

    var sidebar: SidebarItem? = .allNotes
    var lectureID: Lecture.ID?
    /// Ask 근거 칩 등에서 "그 순간부터 재생" 요청
    var seekRequest: SeekRequest?
}

/// 라이브러리 창 (A-05). 열면 Dock에 나타나고, 닫으면 메뉴바 전용으로 돌아간다.
final class LibraryWindowController: NSWindowController, NSWindowDelegate {
    private let selection = LibrarySelection()
    private let model: AppModel
    private let onClose: () -> Void

    init(model: AppModel, commands: ShellCommands, onClose: @escaping () -> Void) {
        self.model = model
        self.onClose = onClose
        let hosting = NSHostingController(rootView: LibraryView(model: model, commands: commands, selection: selection))
        hosting.sizingOptions = [.minSize]
        hosting.sceneBridgingOptions = [.toolbars, .title]

        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.title = "메아리"
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.setContentSize(NSSize(width: 1180, height: 760))
        window.center()
        window.setFrameAutosaveName("MeariLibraryWindow")
        super.init(window: window)
        window.delegate = self
        selectDefault()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func present(selecting lectureID: Lecture.ID?, at time: TimeInterval? = nil) {
        if let lectureID, let lecture = model.library.lecture(id: lectureID) {
            selection.sidebar = lecture.courseID.map(SidebarItem.course) ?? .allNotes
            if let time { selection.seekRequest = .init(lectureID: lectureID, time: time) }
            selection.lectureID = lectureID
        }
        applyDebugWindowSize()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        // 창이 실제로 사라진 뒤에 활성화 정책을 바꾼다.
        DispatchQueue.main.async { [onClose] in onClose() }
    }

    private func selectDefault() {
        guard let latest = model.library.recentLectures.first else { return }
        selection.sidebar = latest.courseID.map(SidebarItem.course) ?? .allNotes
        selection.lectureID = latest.id
    }

    /// 스크린샷 확인용: -MeariLibrarySize 1280x800
    private func applyDebugWindowSize() {
        guard let spec = UserDefaults.standard.string(forKey: "MeariLibrarySize") else { return }
        let parts = spec.split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2 else { return }
        debugResize(to: NSSize(width: parts[0], height: parts[1]))
    }

    /// 창 전체(제목 막대 포함) 크기를 맞춘다.
    func debugResize(to size: NSSize) {
        guard let window else { return }
        window.setFrame(NSRect(origin: window.frame.origin, size: size), display: true)
        window.center()
    }
}
