import Foundation

/// 녹음 모드 (PLAN C-01, 강의 프리셋 S-01).
public enum RecordingMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case lecture
    case meeting
    case inPerson
    case memo

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .lecture: "강의"
        case .meeting: "회의"
        case .inPerson: "대면"
        case .memo: "메모"
        }
    }

    /// 시스템 소리(상대 채널)를 함께 녹음하는지. 강의는 기본 한 채널(S-01).
    public var capturesSystemAudio: Bool { self == .meeting }
}

public struct Course: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public var name: String

    public init(id: UUID = UUID(), name: String) {
        self.id = id
        self.name = name
    }
}

/// 노트의 한 문장. `evidence`는 원문 구간 시작 시각(초)이다 (근거 칩).
public struct NoteLine: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public var text: String
    public var evidence: TimeInterval?
    /// 공지 종류 같은 짧은 배지 ("과제", "시험" 등).
    public var badge: String?

    public init(id: UUID = UUID(), text: String, evidence: TimeInterval? = nil, badge: String? = nil) {
        self.id = id
        self.text = text
        self.evidence = evidence
        self.badge = badge
    }
}

/// 강의 노트 템플릿(S-05)의 섹션.
public struct LectureNote: Hashable, Codable, Sendable {
    public var summary: [NoteLine]
    public var examPoints: [NoteLine]
    public var concepts: [NoteLine]
    public var notices: [NoteLine]
    public var questions: [NoteLine]

    public init(
        summary: [NoteLine] = [],
        examPoints: [NoteLine] = [],
        concepts: [NoteLine] = [],
        notices: [NoteLine] = [],
        questions: [NoteLine] = []
    ) {
        self.summary = summary
        self.examPoints = examPoints
        self.concepts = concepts
        self.notices = notices
        self.questions = questions
    }

    public var isEmpty: Bool {
        summary.isEmpty && examPoints.isEmpty && concepts.isEmpty && notices.isEmpty && questions.isEmpty
    }
}

public enum LectureStatus: String, Codable, Sendable {
    case recording
    case processing
    /// 녹음은 저장됐고, 키가 있어야 전사한다
    case waitingForKey
    case ready
    case failed
}

/// 재생할 채널 파일.
public struct LectureAudio: Hashable, Codable, Sendable {
    public var track: String
    public var url: URL
    /// 세션 시작부터 이 파일 첫 샘플까지 (초)
    public var startOffset: TimeInterval

    public init(track: String, url: URL, startOffset: TimeInterval) {
        self.track = track
        self.url = url
        self.startOffset = startOffset
    }
}

public struct Lecture: Identifiable, Hashable, Codable, Sendable {
    /// 녹음 세션이면 세션 ID
    public let id: String
    public var courseID: Course.ID?
    public var week: Int?
    public var topic: String
    public var startedAt: Date
    public var duration: TimeInterval
    public var location: String?
    public var mode: RecordingMode
    public var status: LectureStatus
    public var note: LectureNote?
    /// 플레이어 바에 찍는 마커 위치(초).
    public var markers: [TimeInterval]
    public var transcript: [TranscriptSegment]
    public var audio: [LectureAudio]
    /// "전사 중 12/40" 같은 진행 상황
    public var statusDetail: String?

    public init(
        id: String = UUID().uuidString,
        courseID: Course.ID? = nil,
        week: Int? = nil,
        topic: String,
        startedAt: Date,
        duration: TimeInterval,
        location: String? = nil,
        mode: RecordingMode = .lecture,
        status: LectureStatus = .ready,
        note: LectureNote? = nil,
        markers: [TimeInterval] = [],
        transcript: [TranscriptSegment] = [],
        audio: [LectureAudio] = [],
        statusDetail: String? = nil
    ) {
        self.id = id
        self.courseID = courseID
        self.week = week
        self.topic = topic
        self.startedAt = startedAt
        self.duration = duration
        self.location = location
        self.mode = mode
        self.status = status
        self.note = note
        self.markers = markers
        self.transcript = transcript
        self.audio = audio
        self.statusDetail = statusDetail
    }

    /// 두 채널(나/상대) 녹음인지
    public var isDualChannel: Bool { Set(transcript.map(\.track)).count > 1 || audio.count > 1 }

    /// "7주차 · 프로세스 스케줄링" (S-03 주차 이름).
    public var displayTitle: String {
        guard let week else { return topic }
        return "\(week)주차 · \(topic)"
    }
}
