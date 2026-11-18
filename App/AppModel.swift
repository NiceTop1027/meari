import Foundation
import MeariKit
import Observation

/// 셸 전체가 보는 UI 상태. 오디오·전사는 MeariKit 쪽 세션이 맡고, 여기에는 화면에 필요한 값만 둔다.
@Observable
final class AppModel {
    var mode: RecordingMode {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: DefaultsKey.mode) }
    }
    private(set) var phase: RecordingPhase = .idle
    private(set) var clock = RecordingClock()
    private(set) var recordingStartedAt: Date?
    var recordingTitle: String = ""

    /// 입력 레벨 0...1 (녹음 엔진이 붙으면 20Hz로 갱신된다).
    var micLevel: Float = 0
    var systemLevel: Float = 0

    var inputDeviceName: String?
    var isPanelPinned = false
    /// 메뉴바 아이콘이 노치 뒤에 숨었거나 보이지 않는다 (A-16).
    var statusItemHidden = false

    var showsElapsedInMenuBar: Bool {
        didSet { UserDefaults.standard.set(showsElapsedInMenuBar, forKey: DefaultsKey.showsElapsed) }
    }

    let library: LibraryStore

    init(library: LibraryStore) {
        self.library = library
        let defaults = UserDefaults.standard
        mode = defaults.string(forKey: DefaultsKey.mode).flatMap(RecordingMode.init(rawValue:)) ?? .lecture
        showsElapsedInMenuBar = defaults.object(forKey: DefaultsKey.showsElapsed) as? Bool ?? true
        refreshInputDevice()
    }

    var isRecordingActive: Bool { phase != .idle }

    func elapsed(at date: Date = .now) -> TimeInterval {
        clock.elapsed(at: date)
    }

    func refreshInputDevice() {
        inputDeviceName = AudioDevices.defaultInputName()
    }

    // MARK: - 녹음 상태 전환

    func startRecording(now: Date = .now) {
        guard phase == .idle else { return }
        clock.start(at: now)
        recordingStartedAt = now
        recordingTitle = library.suggestedTitle(for: mode, at: now)
        phase = .recording
    }

    func togglePause(now: Date = .now) {
        switch phase {
        case .recording:
            clock.pause(at: now)
            phase = .paused
        case .paused:
            clock.resume(at: now)
            phase = .recording
        case .idle:
            break
        }
    }

    @discardableResult
    func stopRecording(now: Date = .now) -> TimeInterval {
        guard phase != .idle else { return 0 }
        let total = clock.stop(at: now)
        phase = .idle
        micLevel = 0
        systemLevel = 0
        recordingStartedAt = nil
        return total
    }
}

enum DefaultsKey {
    static let mode = "recordingMode"
    static let showsElapsed = "showsElapsedInMenuBar"
}
