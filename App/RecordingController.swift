import AVFoundation
import Foundation
import MeariKit
import OSLog

/// 녹음 시작·종료와 사후 처리(마무리 → 전사)를 맡는다 (6.4 · 6.5).
/// 노트 생성(NIM)은 다음 단계에서 이 흐름 끝에 붙는다.
final class RecordingController {
    private let model: AppModel
    private let store: SessionStore
    private var engine: RecordingEngine?
    private let limiter = RequestRateLimiter()
    private var processing: Set<String> = []
    private let log = Logger(subsystem: "com.me.meari", category: "pipeline")

    init(model: AppModel, store: SessionStore = .app) {
        self.model = model
        self.store = store
    }

    var isRecording: Bool { engine != nil }

    // MARK: - 녹음

    func toggle() {
        if isStarting { return }
        if engine != nil {
            stop()
        } else {
            Task { await start() }
        }
    }

    private var isStarting = false

    func start() async {
        guard engine == nil, !isStarting, !model.isRecordingActive else { return }
        isStarting = true
        defer { isStarting = false }
        trace("마이크 권한 상태 \(AVCaptureDevice.authorizationStatus(for: .audio).rawValue) (0 미정 · 1 제한 · 2 거부 · 3 허용)")
        guard await Self.ensureMicrophonePermission() else {
            trace("마이크 권한 없음")
            model.recordingIssue = .microphoneDenied
            return
        }
        trace("마이크 권한 있음 → 엔진 시작")
        let now = Date()
        let title = model.library.suggestedTitle(for: model.mode, at: now)
        let configuration = RecordingEngine.Configuration(
            mode: model.mode,
            title: title,
            captureSystemAudio: model.capturesSystemAudio
        )
        do {
            // 장치 열기는 메인 스레드 밖에서: 시스템 오디오 권한 창이 떠 있는 동안 시작이 멈춰도 화면이 굳지 않는다.
            let store = store
            let engine = try await Task.detached(priority: .userInitiated) {
                try RecordingEngine(configuration: configuration, store: store, now: now)
            }.value
            engine.onLevels = { [weak model] levels in
                Task { @MainActor in
                    model?.micLevel = levels.microphone
                    model?.systemLevel = levels.system
                }
            }
            engine.onEvent = { [weak model] event in
                Task { @MainActor in
                    if case .warning(let message) = event { model?.recordingIssue = .failed(message) }
                }
            }
            self.engine = engine
            var tracks: Set<String> = ["me"]
            if configuration.captureSystemAudio { tracks.insert("others") }
            model.didStartRecording(title: title, tracks: tracks, now: now)
            model.library.reloadSessions()
            trace("녹음 시작 \(engine.id) tracks=\(tracks.sorted())")
        } catch {
            trace("녹음 시작 실패: \(error)")
            log.error("녹음 시작 실패: \(String(describing: error), privacy: .public)")
            model.recordingIssue = .failed(String(describing: error))
            model.library.reloadSessions()
        }
    }

    func togglePause() {
        guard let engine else { return }
        if model.phase == .recording { engine.pause() } else { engine.resume() }
        model.togglePause()
    }

    func stop() {
        guard let engine else { return }
        let title = model.recordingTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { engine.setTitle(title) }
        let manifest = engine.stop()
        trace("녹음 종료 \(manifest.id) \(String(format: "%.1f", manifest.duration))s")
        self.engine = nil
        model.didStopRecording()
        model.library.reloadSessions()
        process(manifest)
    }

    /// 앱 종료 직전: 청크만 닫는다. 마무리·전사는 다음 실행 때 이어서 한다.
    func stopForTermination() {
        guard let engine else { return }
        engine.stop()
        self.engine = nil
    }

    /// 개발 확인용 (Debug 빌드에서만 stderr로). 키·오디오 내용은 쓰지 않는다.
    private func trace(_ message: String) {
        #if DEBUG
        FileHandle.standardError.write(Data("[meari] \(message)\n".utf8))
        #endif
        log.info("\(message, privacy: .public)")
    }

    static func ensureMicrophonePermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    // MARK: - 가져오기 (C-05)

    func importFiles(_ urls: [URL]) {
        for url in urls {
            let store = store
            let mode = model.mode
            Task {
                do {
                    let manifest = try await Task.detached(priority: .userInitiated) {
                        try AudioImporter.importFile(url, mode: mode, store: store)
                    }.value
                    model.library.reloadSessions()
                    process(manifest)
                } catch {
                    log.error("가져오기 실패 \(url.lastPathComponent, privacy: .public): \(String(describing: error), privacy: .public)")
                    model.recordingIssue = .failed("‘\(url.lastPathComponent)’을 가져오지 못했어요: \(error)")
                }
            }
        }
    }

    // MARK: - 사후 처리

    /// 앱 시작 때: 끝나지 않은 녹음을 복구하고, 전사가 안 끝난 세션을 이어서 처리한다.
    func resumePendingWork() {
        let store = store
        Task {
            let recovered = await Task.detached(priority: .utility) {
                SessionFinalizer.recoverUnfinished(store: store)
            }.value
            if !recovered.isEmpty {
                log.info("복구한 녹음 \(recovered.count)개")
            }
            model.library.reloadSessions()
            for manifest in store.allManifests() where manifest.state == .finalized || manifest.state == .transcribing {
                process(manifest)
            }
        }
    }

    /// 마무리(필요하면) → 전사. 같은 세션을 두 번 돌리지 않는다.
    func process(_ manifest: SessionManifest) {
        guard !processing.contains(manifest.id) else { return }
        processing.insert(manifest.id)
        let store = store
        let limiter = limiter
        let id = manifest.id
        Task {
            defer {
                processing.remove(id)
                model.library.setDetail(nil, for: id)
                model.library.reloadSessions()
            }
            var current = manifest
            if current.state == .stopped || current.state == .recording {
                model.library.setDetail("오디오 정리 중", for: id)
                let unfinished = current
                do {
                    current = try await Task.detached(priority: .utility) {
                        try SessionFinalizer.finalize(unfinished, store: store)
                    }.value
                } catch {
                    current.state = .failed
                    current.lastError = "오디오 정리 실패: \(error)"
                    try? store.save(current)
                    return
                }
            }

            guard let key = await Self.groqKey(), !key.isEmpty else {
                trace("Groq 키 없음 → 전사 대기 \(id)")
                model.library.setWaitingForKey(true, for: id)
                return
            }
            model.library.setWaitingForKey(false, for: id)
            current.state = .transcribing
            try? store.save(current)
            model.library.reloadSessions()
            model.library.setDetail("전사 준비 중", for: id)

            let client = GroqClient(apiKey: key)
            let snapshot = current
            let library = model.library
            do {
                let transcript = try await TranscriptionPipeline.run(
                    manifest: snapshot, store: store, client: client, limiter: limiter
                ) { progress in
                    Task { @MainActor in
                        library.setDetail("전사 중 \(progress.completed)/\(progress.total)", for: id)
                    }
                }
                try store.save(transcript, for: id)
                trace("전사 완료 \(id) 줄 \(transcript.segments.count) 실패 조각 \(transcript.failedClips)/\(transcript.totalClips)")
                current.state = .transcribed
                current.lastError = nil
                try? store.save(current)
                log.info("전사 완료 \(id, privacy: .public) 줄 \(transcript.segments.count) 실패 조각 \(transcript.failedClips)")
            } catch {
                trace("전사 실패 \(id): \(error)")
                log.error("전사 실패 \(id, privacy: .public): \(String(describing: error), privacy: .public)")
                current.state = .finalized
                current.lastError = String(describing: error)
                try? store.save(current)
                if case GroqError.unauthorized = error { model.library.setWaitingForKey(true, for: id) }
                model.recordingIssue = .failed(String(describing: error))
            }
        }
    }

    /// 키를 넣은 뒤 기다리던 세션을 다시 처리한다.
    func retryWaitingSessions() {
        for manifest in store.allManifests() where manifest.state == .finalized {
            model.library.setWaitingForKey(false, for: manifest.id)
            process(manifest)
        }
    }

    /// Keychain 읽기는 확인 창이 뜰 수 있어서 메인 스레드 밖에서 한다.
    private static func groqKey() async -> String? {
        await Task.detached(priority: .userInitiated) {
            try? KeychainStore().read(.groq)
        }.value
    }
}
