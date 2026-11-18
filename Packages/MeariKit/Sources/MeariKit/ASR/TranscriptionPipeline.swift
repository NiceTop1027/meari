import AVFoundation
import Foundation
import OSLog

/// 녹음 후 전사 (6.5 vad → asr): 트랙마다 VAD 조각 → Groq → 세션 시각으로 맞춘 스크립트.
/// 조각 결과는 `asr-clips.json`에 바로바로 저장해서, 중간에 앱이 꺼져도 이어서 한다.
public enum TranscriptionPipeline {
    public struct Progress: Sendable {
        public var completed: Int
        public var total: Int
    }

    struct ClipResult: Codable, Sendable {
        var track: String
        var clip: SpeechClip
        var response: GroqTranscription
    }

    private static let log = Logger(subsystem: "com.me.meari", category: "asr")
    static let clipsFile = "asr-clips.json"

    public static func run(
        manifest: SessionManifest,
        store: SessionStore,
        client: GroqClient,
        limiter: RequestRateLimiter,
        language: String? = "ko",
        maxConcurrent: Int = 2,
        usage: UsageLog? = nil,
        progress: @escaping @Sendable (Progress) -> Void
    ) async throws -> Transcript {
        var cache = loadCache(store: store, id: manifest.id)

        // 1) 트랙별 조각 계획
        var plan: [(track: SessionManifest.Track, clip: SpeechClip)] = []
        for track in manifest.tracks {
            guard let audioFile = track.audioFile else { continue }
            let (energies, _) = try AudioTranscoder.frameEnergies(of: store.url(audioFile, in: manifest.id))
            // 녹음 후 전사(Phase 1)는 반응 속도보다 요청 수가 병목이라 조각을 길게 묶는다.
            // Whisper 기본 창이 30초라 28초까지는 정확도 손해가 없다. 실시간 전사(Phase 2)는 더 짧게.
            var options = SpeechClipPlanner.Options()
            options.maxClip = 28
            let clips = SpeechClipPlanner.clips(energies: energies, options: options)
            plan += clips.map { (track, $0) }
            log.info("\(manifest.id, privacy: .public)/\(track.name, privacy: .public) 조각 \(clips.count)개")
        }
        let total = plan.count
        func cacheKey(_ track: String, _ clip: SpeechClip) -> String { "\(track):\(clip.key)" }
        var completed = plan.filter { cache[cacheKey($0.track.name, $0.clip)] != nil }.count
        progress(.init(completed: completed, total: total))

        // 2) 남은 조각 전송 (동시에 최대 2개, 6.3)
        var files: [String: AVAudioFile] = [:]
        var failed = 0
        var fatal: Error?
        try await withThrowingTaskGroup(of: (String, ClipResult?, Error?).self) { group in
            var inFlight = 0
            var previousText: [String: String] = [:]
            for item in plan {
                let key = cacheKey(item.track.name, item.clip)
                if let cached = cache[key] {
                    previousText[item.track.name] = cached.response.text
                    continue
                }
                if fatal != nil { break }
                if inFlight >= maxConcurrent, let finished = try await group.next() {
                    inFlight -= 1
                    handle(finished, cache: &cache, completed: &completed, failed: &failed, fatal: &fatal, store: store, id: manifest.id)
                    progress(.init(completed: completed, total: total))
                }
                guard let audioFile = item.track.audioFile else { continue }
                let file = try files[item.track.name] ?? AVAudioFile(forReading: store.url(audioFile, in: manifest.id), commonFormat: .pcmFormatFloat32, interleaved: false)
                files[item.track.name] = file
                let samples = try AudioTranscoder.readClip(from: file, start: item.clip.start, end: item.clip.end)
                let wav = AudioTranscoder.wavData(samples: samples)
                let prompt = previousText[item.track.name].map { String($0.suffix(120)) }
                let trackName = item.track.name
                let clip = item.clip
                group.addTask {
                    do {
                        let started = Date()
                        let response = try await transcribeWithRetry(client: client, limiter: limiter, wav: wav, language: language, prompt: prompt)
                        usage?.append(.init(at: .now, provider: "groq", lane: "asr", model: client.model, status: "200",
                                            latencyMs: Int(Date().timeIntervalSince(started) * 1000), audioSeconds: clip.duration))
                        return (key, ClipResult(track: trackName, clip: clip, response: response), nil)
                    } catch {
                        return (key, nil, error)
                    }
                }
                inFlight += 1
            }
            while let finished = try await group.next() {
                handle(finished, cache: &cache, completed: &completed, failed: &failed, fatal: &fatal, store: store, id: manifest.id)
                progress(.init(completed: completed, total: total))
            }
        }
        if let fatal { throw fatal }

        // 3) 조각 결과 → 세션 시각 스크립트
        let results = plan.compactMap { item -> (SessionManifest.Track, ClipResult)? in
            cache[cacheKey(item.track.name, item.clip)].map { (item.track, $0) }
        }
        let segments = assemble(results)
        return Transcript(
            engine: "groq/\(client.model)",
            language: language,
            createdAt: .now,
            segments: segments,
            failedClips: total - results.count,
            totalClips: total
        )
    }

    private static func handle(
        _ finished: (String, ClipResult?, Error?),
        cache: inout [String: ClipResult],
        completed: inout Int,
        failed: inout Int,
        fatal: inout Error?,
        store: SessionStore,
        id: String
    ) {
        let (key, result, error) = finished
        if let result {
            cache[key] = result
            completed += 1
            saveCache(cache, store: store, id: id)
        } else if let error {
            failed += 1
            if case GroqError.unauthorized = error { fatal = error }
            if case GroqError.missingKey = error { fatal = error }
            log.error("조각 전사 실패 \(key, privacy: .public): \(String(describing: error), privacy: .public)")
        }
    }

    static func transcribeWithRetry(client: GroqClient, limiter: RequestRateLimiter, wav: Data, language: String?, prompt: String?) async throws -> GroqTranscription {
        var attempt = 0
        while true {
            await limiter.acquire()
            do {
                return try await client.transcribe(wav: wav, language: language, prompt: prompt)
            } catch let error as GroqError where error.isRetryable && attempt < 4 {
                attempt += 1
                let wait: Double
                if case .rateLimited(let retryAfter) = error { wait = min(retryAfter, 60) } else { wait = [2.0, 5, 10, 20][attempt - 1] }
                try await Task.sleep(for: .seconds(wait))
            }
        }
    }

    // MARK: - 조립

    static func assemble(_ results: [(SessionManifest.Track, ClipResult)]) -> [TranscriptSegment] {
        var segments: [TranscriptSegment] = []
        for (track, result) in results {
            let base = track.startOffset + result.clip.start
            let words = (result.response.words ?? []).map {
                TranscriptWord(word: $0.word, start: base + $0.start, end: base + $0.end)
            }
            for segment in result.response.segments ?? [] where !isLikelyHallucination(segment) {
                let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
                let start = base + segment.start
                let end = base + segment.end
                // 같은 줄이 조각 경계에서 반복되면 하나만 남긴다 (T-02)
                if let last = segments.last, last.track == track.name, last.text == text, start - last.end < 3 { continue }
                let segmentWords = words.filter { $0.start >= start - 0.05 && $0.start < end }
                segments.append(TranscriptSegment(
                    id: 0, track: track.name, start: start, end: end, text: text,
                    words: segmentWords, avgLogprob: segment.avg_logprob, noSpeechProb: segment.no_speech_prob
                ))
            }
        }
        segments = removeEcho(removeRepeats(segments.sorted { $0.start < $1.start }))
        for i in segments.indices { segments[i].id = i }
        return segments
    }

    /// 에코 중복 제거 (C-15 3단계): 스피커 소리가 마이크로 다시 들어가 "나" 채널에 같은 말이 적히면 숨긴다.
    /// 마이크 조각은 상대 줄보다 길어서 여러 줄을 한꺼번에 담는다. 그래서 앞뒤 1.5초 안의 상대 줄을 모두 이어 붙인 글에
    /// "나" 줄의 글자 3-gram이 60% 넘게 들어 있으면 에코로 본다 (2026-11-19: 줄 하나씩 비교하면 4줄을 놓쳤다).
    static func removeEcho(_ segments: [TranscriptSegment]) -> [TranscriptSegment] {
        let others = segments.filter { $0.track == "others" }
        guard !others.isEmpty else { return segments }
        return segments.filter { segment in
            guard segment.track == "me" else { return true }
            let grams = trigrams(segment.text)
            guard !grams.isEmpty else { return true }
            let nearby = others.filter { $0.end >= segment.start - 1.5 && $0.start <= segment.end + 1.5 }
            guard !nearby.isEmpty else { return true }
            let otherGrams = trigrams(nearby.map(\.text).joined(separator: " "))
            let contained = Double(grams.intersection(otherGrams).count) / Double(grams.count)
            return contained <= 0.6
        }
    }

    static func trigrams(_ text: String) -> Set<String> {
        let chars = Array(text.filter { $0.isLetter || $0.isNumber })
        guard chars.count >= 3 else { return chars.isEmpty ? [] : [String(chars)] }
        return Set((0...(chars.count - 3)).map { String(chars[$0..<$0 + 3]) })
    }



    /// Whisper 환각 대책 (T-02): 무음 확률이 높고 신뢰도가 낮은 줄, 반복이 심한 줄, 흔한 환각 문구.
    static func isLikelyHallucination(_ segment: GroqTranscription.Segment) -> Bool {
        let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return true }
        if let noSpeech = segment.no_speech_prob, let logprob = segment.avg_logprob, noSpeech > 0.6, logprob < -1.0 { return true }
        if let ratio = segment.compression_ratio, ratio > 2.4 { return true }
        let phrases = ["시청해 주셔서 감사합니다", "시청해주셔서 감사합니다", "구독과 좋아요", "자막 제공", "다음 영상에서 만나요"]
        if phrases.contains(where: text.contains), (segment.no_speech_prob ?? 0) > 0.2 || text.count <= 20 { return true }
        return false
    }

    /// 같은 문구가 3번 이상 연달아 나오면 하나만 남긴다.
    static func removeRepeats(_ segments: [TranscriptSegment]) -> [TranscriptSegment] {
        var result: [TranscriptSegment] = []
        var run = 0
        for segment in segments {
            if let last = result.last, last.text == segment.text, last.track == segment.track {
                run += 1
                if run >= 2 { continue }
            } else {
                run = 0
            }
            result.append(segment)
        }
        return result
    }

    // MARK: - 캐시

    static func loadCache(store: SessionStore, id: String) -> [String: ClipResult] {
        (try? store.readJSON([String: ClipResult].self, from: store.url(clipsFile, in: id))) ?? [:]
    }

    static func saveCache(_ cache: [String: ClipResult], store: SessionStore, id: String) {
        try? store.writeJSON(cache, to: store.url(clipsFile, in: id))
    }
}
