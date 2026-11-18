import Foundation

/// 녹음 세션 기록 (7.5). 청크가 닫힐 때마다 디스크에 다시 쓴다.
public struct SessionManifest: Codable, Identifiable, Hashable, Sendable {
    public enum State: String, Codable, Sendable {
        /// 녹음 중 (앱이 죽으면 이 상태로 남는다 → 다음 실행 때 복구)
        case recording
        /// 녹음이 끝나고 청크가 닫혔다
        case stopped
        /// 채널별 m4a가 만들어졌다
        case finalized
        /// 전사 중
        case transcribing
        /// 전사 완료
        case transcribed
        /// 처리 실패 (청크·m4a는 남아 있다)
        case failed
    }

    public enum Source: String, Codable, Sendable {
        case recording
        case imported
    }

    public struct Track: Codable, Hashable, Sendable {
        /// "me"(마이크) 또는 "others"(시스템 소리)
        public var name: String
        public var device: String?
        public var sampleRate: Double
        public var chunks: [String]
        /// 세션 시작부터 이 트랙 첫 샘플까지 (초)
        public var startOffset: TimeInterval
        public var frames: Int64
        public var droppedFrames: Int
        /// 마무리 후 보관 파일 (예: "me.m4a")
        public var audioFile: String?

        public var duration: TimeInterval { sampleRate > 0 ? Double(frames) / sampleRate : 0 }
    }

    public struct Gap: Codable, Hashable, Sendable {
        public var track: String
        public var from: TimeInterval
        public var to: TimeInterval
        public var reason: String
    }

    public let id: String
    public var source: Source
    public var mode: RecordingMode
    public var title: String
    public var startedAt: Date
    public var endedAt: Date?
    public var tracks: [Track]
    public var gaps: [Gap]
    public var state: State
    public var lastError: String?
    /// 원본 파일 이름 (가져오기)
    public var originalFileName: String?
    /// 사용자가 제목을 직접 바꿨으면 노트 제목으로 덮어쓰지 않는다
    public var titleEdited: Bool?
    /// 녹음 중 실시간 전사를 끝까지 했다 → 녹음 후 전체를 다시 전사하지 않는다
    public var liveTranscription: Bool?

    public init(id: String, source: Source, mode: RecordingMode, title: String, startedAt: Date, tracks: [Track]) {
        self.id = id
        self.source = source
        self.mode = mode
        self.title = title
        self.startedAt = startedAt
        self.tracks = tracks
        gaps = []
        state = source == .recording ? .recording : .stopped
    }

    /// 녹음한 길이 (가장 긴 트랙 기준).
    public var duration: TimeInterval {
        tracks.map { $0.startOffset + $0.duration }.max() ?? 0
    }

    /// "20261118-103012-4F2A"
    public static func makeID(at date: Date = .now) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        let suffix = UUID().uuidString.prefix(4)
        return "\(f.string(from: date))-\(suffix)"
    }
}
