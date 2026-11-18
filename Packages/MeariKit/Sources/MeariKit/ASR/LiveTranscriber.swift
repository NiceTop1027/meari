import AVFoundation
import Foundation
import OSLog

/// 녹음 중 준실시간 전사 (T-01, 8.4). 조각이 들어오는 대로 Groq에 보내고,
/// 결과를 `live-clips.json`에 바로 남긴다. 녹음이 끝나면 이 결과를 그대로 스크립트로 쓴다(다시 전사하지 않음, T-02).
public actor LiveTranscriber {
    public struct Snapshot: Sendable {
        /// 세션 시각 기준으로 맞춘 줄 (시간순)
        public var segments: [TranscriptSegment]
        /// 보내는 중인 조각 수 ("… 받아 적는 중")
        public var pending: Int
        /// 이번에 새로 확정된 줄
        public var newSegments: [TranscriptSegment]
    }

    struct Saved: Codable {
        var results: [TranscriptionPipeline.ClipResult]
        var failed: [FailedClip]
    }

    struct FailedClip: Codable, Sendable {
        var track: String
        var clip: SpeechClip
    }

    static let fileName = "live-clips.json"

    private let sessionID: String
    private let store: SessionStore
    private let client: GroqClient
    private let limiter: RequestRateLimiter
    private let language: String?
    private let usage: UsageLog?
    private let onUpdate: @Sendable (Snapshot) -> Void
    private let log = Logger(subsystem: "com.me.meari", category: "asr")

    private var results: [TranscriptionPipeline.ClipResult] = []
    private var failed: [FailedClip] = []
    private var trackOffsets: [String: TimeInterval] = [:]
    private var inFlight: [UUID: Task<Void, Never>] = [:]
    private var lastText: [String: String] = [:]
    private var knownKeys: Set<String> = []

    public init(
        sessionID: String,
        store: SessionStore,
        client: GroqClient,
        limiter: RequestRateLimiter,
        language: String? = "ko",
        usage: UsageLog? = nil,
        onUpdate: @escaping @Sendable (Snapshot) -> Void
    ) {
        self.sessionID = sessionID
        self.store = store
        self.client = client
        self.limiter = limiter
        self.language = language
        self.usage = usage
        self.onUpdate = onUpdate
    }

    /// 조각 하나 보내기. `trackOffset`은 세션 시작부터 그 트랙 첫 샘플까지 (초).
    public func submit(track: String, trackOffset: TimeInterval, clip: LiveChunker.Clip) {
        trackOffsets[track] = trackOffset
        let id = UUID()
        let prompt = lastText[track].map { String($0.suffix(120)) }
        let speechClip = SpeechClip(start: clip.start, end: clip.end)
        let client = client
        let limiter = limiter
        let language = language
        let usage = usage
        let task = Task {
            let started = Date()
            do {
                let samples = try AudioTranscoder.resample(samples: clip.samples, from: clip.sampleRate, to: 16_000)
                let wav = AudioTranscoder.wavData(samples: samples)
                let response = try await TranscriptionPipeline.transcribeWithRetry(
                    client: client, limiter: limiter, wav: wav, language: language, prompt: prompt
                )
                usage?.append(.init(at: .now, provider: "groq", lane: "asr-live", model: client.model, status: "200",
                                    latencyMs: Int(Date().timeIntervalSince(started) * 1000), audioSeconds: speechClip.duration))
                self.finished(id: id, result: .init(track: track, clip: speechClip, response: response))
            } catch {
                self.failedClip(id: id, track: track, clip: speechClip, error: error)
            }
        }
        inFlight[id] = task
        publish(new: [])
    }

    /// 보내는 중인 조각을 모두 기다린다 (녹음 종료 뒤). 최대 `timeout`초.
    public func finish(timeout: TimeInterval = 60) async -> (completed: Int, failed: Int) {
        let deadline = Date().addingTimeInterval(timeout)
        while !inFlight.isEmpty, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(200))
        }
        for (id, task) in inFlight {
            task.cancel()
            inFlight[id] = nil
        }
        save()
        return (results.count, failed.count)
    }

    public var snapshot: Snapshot {
        Snapshot(segments: assembled(), pending: inFlight.count, newSegments: [])
    }

    // MARK: -

    private func finished(id: UUID, result: TranscriptionPipeline.ClipResult) {
        inFlight[id] = nil
        results.append(result)
        lastText[result.track] = result.response.text
        save()
        let all = assembled()
        let new = all.filter { !knownKeys.contains(Self.key($0)) }
        new.forEach { knownKeys.insert(Self.key($0)) }
        onUpdate(Snapshot(segments: all, pending: inFlight.count, newSegments: new))
    }

    private func failedClip(id: UUID, track: String, clip: SpeechClip, error: Error) {
        inFlight[id] = nil
        failed.append(.init(track: track, clip: clip))
        save()
        log.error("실시간 조각 전사 실패: \(String(describing: error), privacy: .public)")
        publish(new: [])
    }

    private func publish(new: [TranscriptSegment]) {
        onUpdate(Snapshot(segments: assembled(), pending: inFlight.count, newSegments: new))
    }

    private func assembled() -> [TranscriptSegment] {
        let tracks = results.map { result in
            (SessionManifest.Track(name: result.track, device: nil, sampleRate: 0, chunks: [],
                                   startOffset: trackOffsets[result.track] ?? 0, frames: 0, droppedFrames: 0), result)
        }
        return TranscriptionPipeline.assemble(tracks.sorted { $0.1.clip.start < $1.1.clip.start })
    }

    private func save() {
        try? store.writeJSON(Saved(results: results, failed: failed), to: store.url(Self.fileName, in: sessionID))
    }

    static func key(_ segment: TranscriptSegment) -> String {
        "\(segment.track):\(Int(segment.start * 10))"
    }
}

extension AudioTranscoder {
    /// 모노 샘플 배열 리샘플 (실시간 조각용)
    public static func resample(samples: [Float], from sourceRate: Double, to targetRate: Double) throws -> [Float] {
        guard sourceRate != targetRate else { return samples }
        let format = monoFormat(sourceRate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let data = buffer.floatChannelData else { return [] }
        samples.withUnsafeBufferPointer { data[0].update(from: $0.baseAddress!, count: samples.count) }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        return try resample(buffer, to: targetRate)
    }
}

extension TranscriptionPipeline {
    /// 녹음 중 전사 결과로 스크립트를 만든다. 실패한 조각만 m4a에서 다시 보낸다.
    /// 실시간 결과가 없으면 nil (전체 전사로 넘어간다).
    public static func completeFromLive(
        manifest: SessionManifest,
        store: SessionStore,
        client: GroqClient,
        limiter: RequestRateLimiter,
        language: String? = "ko",
        usage: UsageLog? = nil,
        progress: @escaping @Sendable (Progress) -> Void
    ) async throws -> Transcript? {
        guard var saved = try? store.readJSON(LiveTranscriber.Saved.self, from: store.url(LiveTranscriber.fileName, in: manifest.id)) else {
            return nil
        }
        let total = saved.results.count + saved.failed.count
        var done = saved.results.count
        progress(.init(completed: done, total: total))
        var stillFailed: [LiveTranscriber.FailedClip] = []
        for item in saved.failed {
            guard let track = manifest.tracks.first(where: { $0.name == item.track }), let audioFile = track.audioFile else { continue }
            do {
                let file = try AVAudioFile(forReading: store.url(audioFile, in: manifest.id), commonFormat: .pcmFormatFloat32, interleaved: false)
                let samples = try AudioTranscoder.readClip(from: file, start: item.clip.start, end: item.clip.end)
                let response = try await transcribeWithRetry(client: client, limiter: limiter, wav: AudioTranscoder.wavData(samples: samples), language: language, prompt: nil)
                saved.results.append(.init(track: item.track, clip: item.clip, response: response))
                usage?.append(.init(at: .now, provider: "groq", lane: "asr-fill", model: client.model, status: "200", audioSeconds: item.clip.duration))
                done += 1
                progress(.init(completed: done, total: total))
            } catch {
                if case GroqError.unauthorized = error { throw error }
                stillFailed.append(item)
            }
        }
        saved.failed = stillFailed
        try? store.writeJSON(saved, to: store.url(LiveTranscriber.fileName, in: manifest.id))

        let ordered = saved.results.sorted { $0.clip.start < $1.clip.start }.compactMap { result -> (SessionManifest.Track, ClipResult)? in
            manifest.tracks.first { $0.name == result.track }.map { ($0, result) }
        }
        return Transcript(
            engine: "groq/\(client.model) (live)",
            language: language,
            createdAt: .now,
            segments: assemble(ordered),
            failedClips: stillFailed.count,
            totalClips: total
        )
    }
}
