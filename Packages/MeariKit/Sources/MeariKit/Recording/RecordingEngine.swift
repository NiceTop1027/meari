import AVFoundation
import Foundation
import OSLog

/// 녹음 세션 하나 (6.4 Recording/Paused/Stopping).
/// 캡처 콜백 → 링버퍼 → (50ms마다) 채널별 30초 CAF 청크. 모든 상태는 `queue`에서만 바꾼다.
public final class RecordingEngine: @unchecked Sendable {
    public struct Configuration: Sendable {
        public var mode: RecordingMode
        public var title: String
        public var captureMicrophone: Bool
        public var captureSystemAudio: Bool
        public var chunkSeconds: Double
        /// 녹음 중 실시간 전사용 조각을 만든다 (T-01)
        public var liveTranscription: Bool

        public init(mode: RecordingMode, title: String, captureMicrophone: Bool = true, captureSystemAudio: Bool, chunkSeconds: Double = 30, liveTranscription: Bool = false) {
            self.mode = mode
            self.title = title
            self.captureMicrophone = captureMicrophone
            self.captureSystemAudio = captureSystemAudio
            self.chunkSeconds = chunkSeconds
            self.liveTranscription = liveTranscription
        }
    }

    /// 0...1 레벨 (RMS를 -60dBFS~0dBFS로 펼친 값)과 피크 dBFS.
    public struct Levels: Sendable, Equatable {
        public var microphone: Float = 0
        public var system: Float = 0
        /// 지금 누군가 말하는 중 (실시간 전사 VAD 기준)
        public var speaking = false
    }

    public enum Event: Sendable {
        case deviceChanged
        case warning(String)
    }

    public let id: String
    public let store: SessionStore
    public var onLevels: (@Sendable (Levels) -> Void)?
    public var onEvent: (@Sendable (Event) -> Void)?
    /// 실시간 전사 조각: (트랙, 세션 시작→트랙 첫 샘플 초, 조각). `setLiveClipHandler`로 정한다.
    private var onLiveClip: (@Sendable (String, TimeInterval, LiveChunker.Clip) -> Void)?
    /// 처리기가 정해지기 전에 나온 조각 (시작 직후)
    private var heldClips: [(String, TimeInterval, LiveChunker.Clip)] = []

    private let queue = DispatchQueue(label: "com.me.meari.recording", qos: .userInitiated)
    private let log = Logger(subsystem: "com.me.meari", category: "audio")
    private let configuration: Configuration
    private let startHostTime: UInt64
    private var manifest: SessionManifest
    private var mic: MicCapture?
    private var tap: SystemAudioTap?
    private var lanes: [Lane] = []
    private var timer: DispatchSourceTimer?
    private var isPaused = false
    private var isStopped = false
    private var activity: NSObjectProtocol?
    private var configObserver: NSObjectProtocol?

    /// 트랙 하나의 소비 쪽 상태.
    private final class Lane {
        let name: String
        let ring: AudioRingBuffer
        let sampleRate: Double
        let chunkFrames: Int64
        var writer: CAFChunkWriter?
        var chunker: LiveChunker?
        var chunkIndex = 0
        var started = false
        let scratch: UnsafeMutablePointer<Float>
        let scratchCapacity = 8192
        var sumSquares: Double = 0
        var sampleCount = 0

        init(name: String, ring: AudioRingBuffer, sampleRate: Double, chunkSeconds: Double) {
            self.name = name
            self.ring = ring
            self.sampleRate = sampleRate
            chunkFrames = Int64(sampleRate * chunkSeconds)
            scratch = .allocate(capacity: scratchCapacity)
        }

        deinit { scratch.deallocate() }

        var chunkPath: String { String(format: "chunks/%@/%04d.caf", name, chunkIndex) }
    }

    // MARK: - 시작

    /// 장치를 열고 녹음을 시작한다. 마이크 권한은 부르기 전에 확인해야 한다.
    public init(configuration: Configuration, store: SessionStore = SessionStore(), now: Date = .now) throws {
        self.configuration = configuration
        self.store = store
        id = SessionManifest.makeID(at: now)
        startHostTime = mach_absolute_time()
        manifest = SessionManifest(id: id, source: .recording, mode: configuration.mode, title: configuration.title, startedAt: now, tracks: [])

        _ = try store.createDirectory(for: id)
        do {
            if configuration.captureMicrophone {
                let mic = try MicCapture()
                self.mic = mic
                addLane(name: "me", ring: mic.ring, sampleRate: mic.sampleRate, device: mic.deviceName)
            }
            if configuration.captureSystemAudio {
                let tap = try SystemAudioTap()
                self.tap = tap
                addLane(name: "others", ring: tap.ring, sampleRate: tap.sampleRate, device: "시스템 소리")
            }
            try store.save(manifest)
            // 소비 타이머를 장치보다 먼저 돌린다. 시스템 오디오 권한 창이 떠 있는 동안 tap 시작이 막혀도
            // 마이크 링버퍼는 계속 비워진다 (2026-11-18: 타이머가 늦게 돌아 9.5초를 버린 적이 있다).
            startTimer()
            try mic?.start()
            try tap?.start()
        } catch {
            timer?.cancel()
            timer = nil
            mic?.stop()
            tap?.stop()
            manifest.state = .failed
            manifest.lastError = "\(error)"
            try? store.save(manifest)
            throw error
        }

        // 잠자기 방지 (C-17)
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: "메아리 녹음 중"
        )
        if let engine = mic?.engineObject {
            configObserver = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
            ) { [weak self] _ in
                guard let engine = self else { return }
                engine.queue.async { engine.handleConfigurationChange() }
            }
        }
        log.info("녹음 시작 \(self.id, privacy: .public) tracks=\(self.lanes.map(\.name), privacy: .public)")
    }

    private func addLane(name: String, ring: AudioRingBuffer, sampleRate: Double, device: String?) {
        let lane = Lane(name: name, ring: ring, sampleRate: sampleRate, chunkSeconds: configuration.chunkSeconds)
        if configuration.liveTranscription {
            // 상대·수업 소리는 빨리 (3~10초), 내 마이크는 묶어서 (8.4)
            var options = LiveChunker.Options()
            options.maxClip = name == "others" || !configuration.captureSystemAudio ? 10 : 16
            lane.chunker = LiveChunker(sampleRate: sampleRate, options: options)
        }
        lanes.append(lane)
        manifest.tracks.append(.init(name: name, device: device, sampleRate: sampleRate, chunks: [], startOffset: 0, frames: 0, droppedFrames: 0))
    }

    private func startTimer() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .milliseconds(50), repeating: .milliseconds(50), leeway: .milliseconds(10))
        timer.setEventHandler { [weak self] in self?.drain() }
        timer.resume()
        self.timer = timer
    }

    // MARK: - 제어

    /// 실시간 전사 조각을 받을 곳. 녹음 큐에서 바꾸므로 시작 직후에 불러도 안전하고, 그 전 조각도 넘겨준다.
    public func setLiveClipHandler(_ handler: @escaping @Sendable (String, TimeInterval, LiveChunker.Clip) -> Void) {
        queue.async {
            self.onLiveClip = handler
            for (track, offset, clip) in self.heldClips { handler(track, offset, clip) }
            self.heldClips.removeAll()
        }
    }

    private func deliver(_ track: String, _ offset: TimeInterval, _ clip: LiveChunker.Clip) {
        if let onLiveClip {
            onLiveClip(track, offset, clip)
        } else {
            heldClips.append((track, offset, clip))
        }
    }

    public func setTitle(_ title: String, edited: Bool = false) {
        queue.async {
            self.manifest.title = title
            if edited { self.manifest.titleEdited = true }
            try? self.store.save(self.manifest)
        }
    }

    public func pause() { queue.async { self.isPaused = true } }
    public func resume() { queue.async { self.isPaused = false } }

    /// 남은 버퍼를 쓰고 청크를 닫는다. 돌려받은 manifest 상태는 `.stopped`.
    @discardableResult
    public func stop(now: Date = .now) -> SessionManifest {
        mic?.stop()
        tap?.stop()
        return queue.sync {
            guard !isStopped else { return manifest }
            isStopped = true
            timer?.cancel()
            timer = nil
            drain()
            for (index, lane) in lanes.enumerated() {
                if let clip = lane.chunker?.flush() {
                    deliver(lane.name, manifest.tracks[index].startOffset, clip)
                }
                do {
                    try lane.writer?.close()
                } catch {
                    log.error("청크 닫기 실패: \(error.localizedDescription, privacy: .public)")
                }
                lane.writer = nil
                manifest.tracks[index].droppedFrames = lane.ring.droppedFrames
            }
            manifest.endedAt = now
            manifest.state = .stopped
            try? store.save(manifest)
            if let activity { ProcessInfo.processInfo.endActivity(activity) }
            activity = nil
            if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
            log.info("녹음 종료 \(self.id, privacy: .public) \(self.manifest.duration, format: .fixed(precision: 1))s")
            return manifest
        }
    }

    // MARK: - 소비 (queue)

    private func drain() {
        var levels = Levels()
        for (index, lane) in lanes.enumerated() {
            while true {
                let n = lane.ring.read(into: lane.scratch, maxCount: lane.scratchCapacity)
                if n == 0 { break }
                if isPaused { continue } // 일시정지 중 소리는 버린다
                write(lane: lane, index: index, samples: lane.scratch, count: n)
            }
            let rms = lane.sampleCount > 0 ? sqrt(lane.sumSquares / Double(lane.sampleCount)) : 0
            lane.sumSquares = 0
            lane.sampleCount = 0
            let level = Self.normalizedLevel(rms: Float(rms))
            if lane.name == "me" { levels.microphone = level } else { levels.system = level }
            if lane.chunker?.isSpeaking == true { levels.speaking = true }
        }
        if !isStopped { onLevels?(isPaused ? Levels() : levels) }
    }

    private func write(lane: Lane, index: Int, samples: UnsafeMutablePointer<Float>, count: Int) {
        if !lane.started {
            lane.started = true
            manifest.tracks[index].startOffset = trackOffset(for: lane.ring)
        }
        for i in 0..<count {
            let s = Double(samples[i])
            lane.sumSquares += s * s
        }
        lane.sampleCount += count

        var offset = 0
        while offset < count {
            do {
                let writer = try currentWriter(lane: lane, index: index)
                let room = Int(lane.chunkFrames - writer.frameCount)
                let n = min(room, count - offset)
                try writer.append(samples + offset, count: n)
                manifest.tracks[index].frames += Int64(n)
                if let chunker = lane.chunker {
                    for clip in chunker.append(samples + offset, count: n) {
                        deliver(lane.name, manifest.tracks[index].startOffset, clip)
                    }
                }
                offset += n
                if writer.frameCount >= lane.chunkFrames {
                    try writer.close()
                    lane.writer = nil
                    lane.chunkIndex += 1
                    manifest.tracks[index].droppedFrames = lane.ring.droppedFrames
                    try store.save(manifest)
                }
            } catch {
                log.error("청크 쓰기 실패: \(error.localizedDescription, privacy: .public)")
                onEvent?(.warning("녹음 파일을 쓰지 못했어요: \(error.localizedDescription)"))
                return
            }
        }
    }

    private func currentWriter(lane: Lane, index: Int) throws -> CAFChunkWriter {
        if let writer = lane.writer { return writer }
        let path = lane.chunkPath
        let writer = try CAFChunkWriter(url: store.url(path, in: id), sampleRate: lane.sampleRate)
        lane.writer = writer
        // 열린 청크도 목록에 먼저 넣는다 → 크래시 후 복구 대상이 된다.
        manifest.tracks[index].chunks.append(path)
        try store.save(manifest)
        return writer
    }

    private func trackOffset(for ring: AudioRingBuffer) -> TimeInterval {
        guard let host = ring.firstHostTime, host > startHostTime else { return 0 }
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        let nanos = Double(host - startHostTime) * Double(info.numer) / Double(info.denom)
        return nanos / 1_000_000_000
    }

    /// 입력 장치가 바뀌면 엔진이 멈춘다 → 다시 시작하고 gap을 남긴다 (C-16).
    private func handleConfigurationChange() {
        guard !isStopped, let mic, let index = lanes.firstIndex(where: { $0.name == "me" }) else { return }
        let at = manifest.tracks[index].startOffset + manifest.tracks[index].duration
        do {
            try mic.restart()
            manifest.gaps.append(.init(track: "me", from: at, to: at, reason: "device_change"))
            try? store.save(manifest)
            onEvent?(.deviceChanged)
        } catch {
            onEvent?(.warning("입력 장치가 바뀐 뒤 마이크를 다시 열지 못했어요: \(error)"))
        }
    }

    static func normalizedLevel(rms: Float) -> Float {
        guard rms > 0 else { return 0 }
        let db = 20 * log10(rms)
        return max(0, min(1, (db + 60) / 60))
    }
}
