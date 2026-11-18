import Foundation
import MeariKit
import Observation

/// 셸 전체가 보는 UI 상태. 오디오·전사는 RecordingController와 MeariKit이 맡고, 여기에는 화면에 필요한 값만 둔다.
@Observable
final class AppModel {
    var mode: RecordingMode {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: DefaultsKey.mode) }
    }
    /// 강의 모드에서 시스템 소리도 녹음 (온라인 수업, C-01)
    var lectureCapturesSystemAudio: Bool {
        didSet { UserDefaults.standard.set(lectureCapturesSystemAudio, forKey: DefaultsKey.lectureSystemAudio) }
    }
    private(set) var phase: RecordingPhase = .idle
    private(set) var clock = RecordingClock()
    private(set) var recordingStartedAt: Date?
    var recordingTitle: String = ""

    /// 입력 레벨 0...1 (녹음 엔진이 20Hz로 갱신)
    var micLevel: Float = 0
    var systemLevel: Float = 0
    /// 녹음 중인 채널
    private(set) var recordingTracks: Set<String> = []

    var inputDeviceName: String?
    var isPanelPinned = false
    /// 메뉴바 아이콘이 노치 뒤에 숨었거나 보이지 않는다 (A-16).
    var statusItemHidden = false
    /// 녹음 시작 실패·권한 문제 (5.9)
    var recordingIssue: RecordingIssue?

    var showsElapsedInMenuBar: Bool {
        didSet { UserDefaults.standard.set(showsElapsedInMenuBar, forKey: DefaultsKey.showsElapsed) }
    }

    let library: LibraryStore

    init(library: LibraryStore) {
        self.library = library
        let defaults = UserDefaults.standard
        mode = defaults.string(forKey: DefaultsKey.mode).flatMap(RecordingMode.init(rawValue:)) ?? .lecture
        lectureCapturesSystemAudio = defaults.bool(forKey: DefaultsKey.lectureSystemAudio)
        showsElapsedInMenuBar = defaults.object(forKey: DefaultsKey.showsElapsed) as? Bool ?? true
        refreshInputDevice()
    }

    var isRecordingActive: Bool { phase != .idle }

    /// 지금 모드에서 시스템 소리(상대 채널)를 녹음하는지.
    var capturesSystemAudio: Bool {
        switch mode {
        case .meeting: true
        case .lecture: lectureCapturesSystemAudio
        case .inPerson, .memo: false
        }
    }

    func elapsed(at date: Date = .now) -> TimeInterval {
        clock.elapsed(at: date)
    }

    func refreshInputDevice() {
        inputDeviceName = AudioDevices.defaultInputName()
    }

    // MARK: - 녹음 상태 전환 (엔진이 실제로 시작·종료된 뒤에 부른다)

    func didStartRecording(title: String, tracks: Set<String>, now: Date = .now) {
        guard phase == .idle else { return }
        clock.start(at: now)
        recordingStartedAt = now
        recordingTitle = title
        recordingTracks = tracks
        recordingIssue = nil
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
    func didStopRecording(now: Date = .now) -> TimeInterval {
        guard phase != .idle else { return 0 }
        let total = clock.stop(at: now)
        phase = .idle
        micLevel = 0
        systemLevel = 0
        recordingTracks = []
        recordingStartedAt = nil
        return total
    }
}

enum RecordingIssue: Equatable {
    case microphoneDenied
    case failed(String)

    var message: String {
        switch self {
        case .microphoneDenied:
            "마이크 권한이 꺼져 있어요. 시스템 설정 > 개인정보 보호 및 보안 > 마이크에서 메아리를 켜 주세요."
        case .failed(let detail):
            "녹음을 시작하지 못했어요. \(detail)"
        }
    }
}

enum DefaultsKey {
    static let mode = "recordingMode"
    static let showsElapsed = "showsElapsedInMenuBar"
    static let lectureSystemAudio = "lectureCapturesSystemAudio"
}
