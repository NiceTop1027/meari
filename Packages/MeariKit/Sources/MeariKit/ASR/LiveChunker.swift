import Foundation

/// 녹음 중에 들어오는 소리를 발화 조각으로 자른다 (T-01: 무음 ≥ 500ms에서 끊기).
/// 소음 바닥을 따라가는 에너지 VAD라 모델이 없다. 녹음 엔진의 소비 큐에서만 부른다.
public final class LiveChunker {
    public struct Options: Sendable {
        public var frameSeconds: Double = 0.03
        public var minSilence: Double = 0.5
        public var minSpeech: Double = 0.4
        /// 이 길이가 되면 가장 조용한 지점에서 강제로 자른다 (자막 반응 속도)
        public var maxClip: Double = 12
        /// 말 시작 앞에 붙이는 여유 (첫 음절 잘림 방지, 8.4)
        public var preRoll: Double = 0.3
        /// 말 끝 뒤에 남기는 여유
        public var tail: Double = 0.2
        public var marginDB: Float = 10
        public var minThresholdDB: Float = -55
        public var maxThresholdDB: Float = -30

        public init() {}
    }

    public struct Clip: Sendable {
        /// 트랙 시작 기준 (초)
        public var start: TimeInterval
        public var end: TimeInterval
        public var samples: [Float]
        public var sampleRate: Double
    }

    public let sampleRate: Double
    private let options: Options
    private let frameLength: Int

    private var frame: [Float] = []
    private var consumed: Int64 = 0             // 지금까지 받은 샘플 수 (트랙 시각)
    private var noiseFloor: Float = -60
    private var loudRun = 0
    private var silentRun = 0
    private var inSpeech = false
    private var clip: [Float] = []
    private var clipStart: Int64 = 0
    private var clipEnergies: [Float] = []
    private var history: [Float] = []           // 말 시작 전 여유분

    public init(sampleRate: Double, options: Options = Options()) {
        self.sampleRate = sampleRate
        self.options = options
        frameLength = max(1, Int(sampleRate * options.frameSeconds))
        frame.reserveCapacity(frameLength)
    }

    /// 지금 말하는 중인지 ("… 듣는 중" 표시)
    public var isSpeaking: Bool { inSpeech }

    public var threshold: Float {
        min(options.maxThresholdDB, max(options.minThresholdDB, noiseFloor + options.marginDB))
    }

    /// 샘플을 넣고, 완성된 조각을 돌려준다.
    public func append(_ samples: UnsafePointer<Float>, count: Int) -> [Clip] {
        var output: [Clip] = []
        for i in 0..<count {
            frame.append(samples[i])
            if frame.count == frameLength {
                if let finished = processFrame() { output.append(finished) }
                frame.removeAll(keepingCapacity: true)
            }
        }
        return output
    }

    /// 녹음 종료: 말하던 중이면 지금까지를 조각으로 낸다.
    public func flush() -> Clip? {
        guard inSpeech else { return nil }
        let speechFrames = clipEnergies.count - silentRun
        guard Double(speechFrames) * options.frameSeconds >= options.minSpeech else { return nil }
        return emit(upTo: clip.count)
    }

    private func processFrame() -> Clip? {
        var sum: Float = 0
        for s in frame { sum += s * s }
        let db = 10 * log10(sum / Float(frame.count) + 1e-12)
        consumed += Int64(frame.count)

        // 소음 바닥: 내려갈 때는 빨리, 올라갈 때는 천천히 (초당 약 0.7dB)
        if db < noiseFloor {
            noiseFloor = max(-80, noiseFloor + (db - noiseFloor) * 0.3)
        } else {
            noiseFloor += 0.02
        }

        let loud = db >= threshold
        if !inSpeech {
            history.append(contentsOf: frame)
            let keep = Int(sampleRate * options.preRoll) + frameLength * 3
            if history.count > keep { history.removeFirst(history.count - keep) }
            loudRun = loud ? loudRun + 1 : 0
            if loudRun >= 3 {
                // 말 시작 (90ms 연속으로 크면) → 여유분부터 조각 시작
                inSpeech = true
                silentRun = 0
                clip = history
                clipStart = consumed - Int64(history.count)
                clipEnergies = []
                history.removeAll(keepingCapacity: true)
            }
            return nil
        }

        clip.append(contentsOf: frame)
        clipEnergies.append(db)
        silentRun = loud ? 0 : silentRun + 1
        let minSilenceFrames = Int((options.minSilence / options.frameSeconds).rounded(.up))
        if silentRun >= minSilenceFrames {
            let speechFrames = clipEnergies.count - silentRun
            if Double(speechFrames) * options.frameSeconds < options.minSpeech {
                reset()
                return nil
            }
            // 쉼에서 끊고 뒤 여유만 남긴다
            let trailing = silentRun * frameLength - Int(sampleRate * options.tail)
            return emit(upTo: max(0, clip.count - max(0, trailing)))
        }
        if Double(clip.count) / sampleRate >= options.maxClip {
            // 너무 길면 뒤쪽 40%에서 가장 조용한 프레임에서 자른다
            let lo = Int(Double(clipEnergies.count) * 0.6)
            var best = lo
            for i in lo..<clipEnergies.count where clipEnergies[i] < clipEnergies[best] { best = i }
            let preRollFrames = (clip.count - clipEnergies.count * frameLength)
            let cut = preRollFrames + (best + 1) * frameLength
            return emit(upTo: min(clip.count, max(frameLength, cut)), continueSpeech: true)
        }
        return nil
    }

    private func emit(upTo count: Int, continueSpeech: Bool = false) -> Clip {
        let samples = Array(clip.prefix(count))
        let start = Double(clipStart) / sampleRate
        let result = Clip(start: start, end: start + Double(samples.count) / sampleRate, samples: samples, sampleRate: sampleRate)
        if continueSpeech {
            // 남은 부분으로 다음 조각을 이어 간다
            let rest = Array(clip.dropFirst(count))
            let restFrames = rest.count / frameLength
            clipStart += Int64(count)
            clip = rest
            clipEnergies = Array(clipEnergies.suffix(restFrames))
            silentRun = 0
        } else {
            reset()
        }
        return result
    }

    private func reset() {
        inSpeech = false
        loudRun = 0
        silentRun = 0
        clip.removeAll(keepingCapacity: true)
        clipEnergies.removeAll(keepingCapacity: true)
        history.removeAll(keepingCapacity: true)
    }
}
