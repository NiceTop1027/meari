import AppKit
import MeariKit

/// 셸 구성 요소(아이콘·패널·창)가 서로를 직접 알지 않도록 가운데에서 잇는다.
protocol ShellCoordinator: AnyObject {
    var commands: ShellCommands { get }
    func togglePanel()
    func closePanel()
    func toggleRecording()
    func makeQuickMenu() -> NSMenu
    func panelVisibilityChanged(_ visible: Bool)
}

/// SwiftUI 화면이 부르는 동작.
struct ShellCommands {
    var toggleRecording: () -> Void
    var togglePause: () -> Void
    var openLibrary: (Lecture.ID?) -> Void
    var openSettings: () -> Void
    var togglePin: () -> Void
    var importFiles: () -> Void
    var openMicrophoneSettings: () -> Void
    var retryTranscription: () -> Void
    var regenerateNote: (Lecture.ID) -> Void
    var toggleHUD: () -> Void
    var answerRecentQuestion: () -> Void
    var dismissQuestion: (String) -> Void
    /// Ask 창 열기 (강의 ID를 주면 "이 강의" 범위)
    var openAsk: (Lecture.ID?) -> Void
    /// Ask 창을 열고 바로 묻기
    var ask: (String) -> Void
    /// 라이브러리에서 강의를 열고 그 시각부터 재생
    var openLecture: (Lecture.ID, TimeInterval?) -> Void
}

/// 전역 단축키 기본값 (A-07). 화면에 표시할 때도 이 값을 쓴다.
enum Shortcut {
    static let panel = (combo: HotKeyCenter.Combo.optionCommand(0x2E), label: "⌥⌘M") // kVK_ANSI_M
    static let record = (combo: HotKeyCenter.Combo.optionCommand(0x0F), label: "⌥⌘R") // kVK_ANSI_R
    static let pause = (combo: HotKeyCenter.Combo.optionCommand(0x23), label: "⌥⌘P") // kVK_ANSI_P
    static let hud = (combo: HotKeyCenter.Combo.optionCommand(0x04), label: "⌥⌘H") // kVK_ANSI_H
    static let ask = (combo: HotKeyCenter.Combo.optionCommand(0x00), label: "⌥⌘A") // kVK_ANSI_A
    static let search = (combo: HotKeyCenter.Combo.optionCommand(0x28), label: "⌥⌘K") // kVK_ANSI_K
}
