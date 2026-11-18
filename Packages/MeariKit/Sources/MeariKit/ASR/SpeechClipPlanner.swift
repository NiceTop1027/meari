import Foundation

/// 전송할 발화 조각 (초, 트랙 기준).
public struct SpeechClip: Codable, Hashable, Sendable {
    public var start: TimeInterval
    public var end: TimeInterval

    public init(start: TimeInterval, end: TimeInterval) {
        self.start = start
        self.end = end
    }

    public var duration: TimeInterval { end - start }
    /// 결과 캐시 키
    public var key: String { String(format: "%.2f-%.2f", start, end) }
}

/// 에너지 기반 VAD로 발화 구간을 찾고 Groq에 보낼 조각으로 묶는다 (T-01, 8.4).
/// 무음은 보내지 않는다 → 한도 절약 + Whisper 환각 방지.
public enum SpeechClipPlanner {
    public struct Options: Sendable {
        public var frameSeconds: Double = 0.03
        /// 이보다 짧은 쉼은 발화의 일부로 본다
        public var minSilence: Double = 0.5
        public var minSpeech: Double = 0.3
        public var padding: Double = 0.2
        /// 조각 최대 길이 (강의 20초, 8.4 `me` 10~20초)
        public var maxClip: Double = 20
        /// 이보다 긴 무음(판서 등)은 조각을 끊는다
        public var breakGap: Double = 2.0
        /// 소음 바닥(하위 10%) + 여유
        public var marginDB: Float = 10
        public var minThresholdDB: Float = -55
        public var maxThresholdDB: Float = -30

        public init() {}
    }

    public static func threshold(for energies: [Float], options: Options = Options()) -> Float {
        guard !energies.isEmpty else { return options.minThresholdDB }
        let sorted = energies.sorted()
        let floor = sorted[min(sorted.count - 1, sorted.count / 10)]
        return min(options.maxThresholdDB, max(options.minThresholdDB, floor + options.marginDB))
    }

    /// 발화 구간 (초).
    public static func speechRegions(energies: [Float], options: Options = Options()) -> [SpeechClip] {
        let threshold = threshold(for: energies, options: options)
        let frame = options.frameSeconds
        var regions: [SpeechClip] = []
        var regionStart: Int?
        var silentRun = 0
        let minSilenceFrames = Int((options.minSilence / frame).rounded(.up))
        for (i, energy) in energies.enumerated() {
            if energy >= threshold {
                if regionStart == nil { regionStart = i }
                silentRun = 0
            } else if let start = regionStart {
                silentRun += 1
                if silentRun >= minSilenceFrames {
                    regions.append(.init(start: Double(start) * frame, end: Double(i - silentRun + 1) * frame))
                    regionStart = nil
                    silentRun = 0
                }
            }
        }
        if let start = regionStart {
            regions.append(.init(start: Double(start) * frame, end: Double(energies.count - silentRun) * frame))
        }
        let total = Double(energies.count) * frame
        var padded: [SpeechClip] = []
        for region in regions where region.duration >= options.minSpeech {
            let r = SpeechClip(start: max(0, region.start - options.padding), end: min(total, region.end + options.padding))
            if let last = padded.last, r.start <= last.end {
                padded[padded.count - 1].end = max(last.end, r.end)
            } else {
                padded.append(r)
            }
        }
        return padded
    }

    /// 발화 구간을 최대 `maxClip`초 조각으로 묶는다. 긴 발화는 가장 조용한 지점에서 자른다.
    public static func clips(energies: [Float], options: Options = Options()) -> [SpeechClip] {
        let regions = speechRegions(energies: energies, options: options)
        var pieces: [SpeechClip] = []
        for region in regions {
            var cursor = region.start
            while region.end - cursor > options.maxClip {
                let cut = quietestPoint(energies: energies, from: cursor + options.maxClip * 0.6, to: cursor + options.maxClip, frame: options.frameSeconds)
                pieces.append(.init(start: cursor, end: cut))
                cursor = cut
            }
            pieces.append(.init(start: cursor, end: region.end))
        }
        var clips: [SpeechClip] = []
        for piece in pieces {
            if let last = clips.last, piece.start - last.end <= options.breakGap, piece.end - last.start <= options.maxClip {
                clips[clips.count - 1].end = piece.end
            } else {
                clips.append(piece)
            }
        }
        return clips
    }

    static func quietestPoint(energies: [Float], from: Double, to: Double, frame: Double) -> Double {
        let lo = max(0, Int(from / frame))
        let hi = min(energies.count - 1, Int(to / frame))
        guard lo < hi else { return to }
        var best = lo
        for i in lo...hi where energies[i] < energies[best] { best = i }
        return Double(best) * frame
    }
}
