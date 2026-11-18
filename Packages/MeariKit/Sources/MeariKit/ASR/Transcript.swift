import Foundation

public struct TranscriptWord: Codable, Hashable, Sendable {
    public var word: String
    /// 세션 시작 기준 (초)
    public var start: TimeInterval
    public var end: TimeInterval
}

/// 스크립트 한 줄. 시각은 세션 시작 기준 초 (근거 칩·클릭 재생에 쓴다, T-08).
public struct TranscriptSegment: Codable, Hashable, Sendable, Identifiable {
    public var id: Int
    /// "me" 또는 "others"
    public var track: String
    public var start: TimeInterval
    public var end: TimeInterval
    public var text: String
    public var words: [TranscriptWord]
    public var avgLogprob: Double?
    public var noSpeechProb: Double?

    public init(id: Int, track: String, start: TimeInterval, end: TimeInterval, text: String, words: [TranscriptWord], avgLogprob: Double?, noSpeechProb: Double?) {
        self.id = id
        self.track = track
        self.start = start
        self.end = end
        self.text = text
        self.words = words
        self.avgLogprob = avgLogprob
        self.noSpeechProb = noSpeechProb
    }

    /// 신뢰도가 낮아 보이는 줄 (T-09 표시용)
    public var isLowConfidence: Bool { (avgLogprob ?? 0) < -0.8 }
}

public struct Transcript: Codable, Sendable {
    public var engine: String
    public var language: String?
    public var createdAt: Date
    public var segments: [TranscriptSegment]
    /// 전사하지 못한 조각 수 (네트워크·한도). 다음 실행 때 다시 보낸다.
    public var failedClips: Int
    public var totalClips: Int

    public var plainText: String {
        segments.map(\.text).joined(separator: " ")
    }
}
