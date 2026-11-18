import AVFoundation
import Foundation
import MeariKit
import OSLog

/// 녹음 시작·종료, 녹음 중 실시간 자막·질문 도우미, 사후 처리(마무리 → 전사 → 노트)를 맡는다 (6.4 · 6.5).
final class RecordingController {
    private let model: AppModel
    private let store: SessionStore
    private var engine: RecordingEngine?
    /// Groq whisper 20 RPM → 18
    private let limiter = RequestRateLimiter()
    /// NIM 계정 전체 약 40 RPM → 예산 36 (8.3 v0: L4만)
    private let nimLimiter = RequestRateLimiter(limit: 36)
    private var cachedNoteModel: String?
    private var unusableModels: Set<String> = []
    private var processing: Set<String> = []
    private let log = Logger(subsystem: "com.me.meari", category: "pipeline")

    private lazy var assistant = LiveAssistant(
        model: model, store: store, groqLimiter: limiter, nimLimiter: nimLimiter
    ) { [weak self] message in self?.trace(message) }

    init(model: AppModel, store: SessionStore = .app) {
        self.model = model
        self.store = store
    }

    /// ⌥⌘A 방금 질문 답해줘
    func answerRecentQuestion() { assistant.answerRecentQuestion() }
    func dismissQuestion(_ id: String) { assistant.dismiss(id) }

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
    private var suggestedTitle = ""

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
        // 실시간 자막은 Groq 키가 있을 때만 (없으면 녹음만 하고, 키를 넣으면 나중에 전사)
        let groqKey = await Self.key(.groq)
        let nimKey = await Self.key(.nim)
        let now = Date()
        let title = model.library.suggestedTitle(for: model.mode, at: now)
        let configuration = RecordingEngine.Configuration(
            mode: model.mode,
            title: title,
            captureSystemAudio: model.capturesSystemAudio,
            liveTranscription: groqKey != nil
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
                    if model?.isSpeaking != levels.speaking { model?.isSpeaking = levels.speaking }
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
            suggestedTitle = title
            model.didStartRecording(title: title, tracks: tracks, now: now)
            model.library.reloadSessions()
            trace("녹음 시작 \(engine.id) tracks=\(tracks.sorted())")
            if let groqKey {
                assistant.begin(engine: engine, mode: configuration.mode, groqKey: groqKey, nimKey: nimKey)
            }
            if model.showsHUDWhileRecording { model.hudVisible = true }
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
        if !title.isEmpty, title != suggestedTitle { engine.setTitle(title, edited: true) }
        let manifest = engine.stop()
        trace("녹음 종료 \(manifest.id) \(String(format: "%.1f", manifest.duration))s")
        self.engine = nil
        model.didStopRecording()
        model.hudVisible = false
        model.library.reloadSessions()
        guard assistant.isActive else {
            process(manifest)
            return
        }
        // 마지막 조각까지 받아 적은 뒤 사후 처리 → 다시 전사하지 않고 실시간 결과를 쓴다
        model.library.setDetail("마지막 조각 받아 적는 중", for: manifest.id)
        let store = store
        Task {
            _ = await assistant.end()
            var updated = (try? store.loadManifest(id: manifest.id)) ?? manifest
            updated.liveTranscription = true
            try? store.save(updated)
            process(updated)
        }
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
        let line = "\(ISO8601DateFormatter().string(from: .now)) \(message)\n"
        FileHandle.standardError.write(Data("[meari] \(message)\n".utf8))
        // 수업 뒤 처리 시간 확인용 기록 (ID·개수·시간만, 스크립트 내용 없음)
        let url = store.root.deletingLastPathComponent().appendingPathComponent("debug.log")
        if let handle = try? FileHandle(forWritingTo: url) {
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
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
            for manifest in store.allManifests()
            where manifest.state == .finalized || manifest.state == .transcribing
                || (manifest.state == .transcribed && !store.hasNote(id: manifest.id)) {
                process(manifest)
            }
        }
    }

    /// 마무리(필요하면) → 전사(Groq) → 노트(NIM). 같은 세션을 두 번 돌리지 않는다.
    /// 단계마다 결과를 세션 폴더에 남기므로, 중간에 멈춰도 다음 실행 때 남은 단계부터 이어서 한다.
    func process(_ manifest: SessionManifest) {
        guard !processing.contains(manifest.id) else { return }
        processing.insert(manifest.id)
        let id = manifest.id
        Task {
            defer {
                processing.remove(id)
                model.library.setDetail(nil, for: id)
                model.library.reloadSessions()
            }
            var current = manifest
            guard await finalizeIfNeeded(&current) else { return }
            guard await transcribeIfNeeded(&current) else { return }
            await generateNoteIfNeeded(&current)
        }
    }

    private func finalizeIfNeeded(_ current: inout SessionManifest) async -> Bool {
        guard current.state == .stopped || current.state == .recording else { return true }
        model.library.setDetail("오디오 정리 중", for: current.id)
        let unfinished = current
        let store = store
        do {
            current = try await Task.detached(priority: .utility) {
                try SessionFinalizer.finalize(unfinished, store: store)
            }.value
            trace("오디오 정리 완료 \(current.id) \(String(format: "%.0f", current.duration))초 분량")
            return true
        } catch {
            current.state = .failed
            current.lastError = "오디오 정리 실패: \(error)"
            try? store.save(current)
            return false
        }
    }

    private func transcribeIfNeeded(_ current: inout SessionManifest) async -> Bool {
        guard current.state == .finalized || current.state == .transcribing else { return current.state == .transcribed }
        let id = current.id
        guard let key = await Self.key(.groq) else {
            trace("Groq 키 없음 → 전사 대기 \(id)")
            model.library.setWaiting(.groq, for: id)
            return false
        }
        model.library.setWaiting(nil, for: id)
        current.state = .transcribing
        try? store.save(current)
        model.library.reloadSessions()
        model.library.setDetail("전사 준비 중", for: id)

        let client = GroqClient(apiKey: key)
        let snapshot = current
        let library = model.library
        let reportProgress: @Sendable (TranscriptionPipeline.Progress) -> Void = { progress in
            Task { @MainActor in
                library.setDetail("전사 중 \(progress.completed)/\(progress.total)", for: id)
            }
        }
        do {
            var transcript: Transcript?
            if snapshot.liveTranscription == true {
                // 녹음 중에 받아 적은 결과를 쓰고, 실패한 조각만 다시 보낸다 (T-02)
                transcript = try await TranscriptionPipeline.completeFromLive(
                    manifest: snapshot, store: store, client: client, limiter: limiter, usage: store.usageLog, progress: reportProgress
                )
                if transcript != nil { trace("실시간 결과로 스크립트 만듦 \(id)") }
            }
            if transcript == nil {
                transcript = try await TranscriptionPipeline.run(
                    manifest: snapshot, store: store, client: client, limiter: limiter, usage: store.usageLog, progress: reportProgress
                )
            }
            guard let transcript else { return false }
            try store.save(transcript, for: id)
            trace("전사 완료 \(id) 줄 \(transcript.segments.count) 실패 조각 \(transcript.failedClips)/\(transcript.totalClips)")
            current.state = .transcribed
            current.lastError = nil
            try? store.save(current)
            model.library.reloadSessions()
            return true
        } catch {
            trace("전사 실패 \(id): \(error)")
            log.error("전사 실패 \(id, privacy: .public): \(String(describing: error), privacy: .public)")
            current.state = .finalized
            current.lastError = String(describing: error)
            try? store.save(current)
            if case GroqError.unauthorized = error { model.library.setWaiting(.groq, for: id) }
            model.recordingIssue = .failed(String(describing: error))
            return false
        }
    }

    private func generateNoteIfNeeded(_ current: inout SessionManifest) async {
        let id = current.id
        guard current.state == .transcribed, !store.hasNote(id: id), let transcript = store.loadTranscript(id: id) else { return }
        guard let key = await Self.key(.nim) else {
            trace("NIM 키 없음 → 노트 대기 \(id)")
            model.library.setWaiting(.nim, for: id)
            return
        }
        model.library.setWaiting(nil, for: id)
        model.library.setDetail("노트 만드는 중", for: id)
        let client = NIMClient(apiKey: key)
        let noteStarted = Date()
        do {
            var note: Note?
            for _ in 0..<2 {
                let modelID = try await noteModel(client: client)
                do {
                    trace("노트 생성 시작 \(id) model=\(modelID) 줄 \(transcript.segments.count)")
                    note = try await NoteGenerator.generate(
                        transcript: transcript, manifest: current, client: client,
                        model: modelID, limiter: nimLimiter, usage: store.usageLog
                    )
                    break
                } catch NIMError.modelNotFound {
                    // 목록에는 있는데 호출이 안 되는 모델 → 다음 후보로
                    unusableModels.insert(modelID)
                    cachedNoteModel = nil
                }
            }
            guard let note else { throw NIMError.noUsableModel(available: []) }
            try store.save(note, for: id)
            if current.titleEdited != true, let title = note.title, !title.isEmpty {
                current.title = title
                try? store.save(current)
            }
            trace("노트 완료 \(id) \(String(format: "%.0f", Date().timeIntervalSince(noteStarted)))초 섹션 \(note.sections.filter { !$0.items.isEmpty }.count) 항목 \(note.allLines.count) 검증필요 \(note.reviewCount)\(note.skippedReason.map { " (\($0))" } ?? "")")
        } catch {
            trace("노트 실패 \(id): \(error)")
            log.error("노트 실패 \(id, privacy: .public): \(String(describing: error), privacy: .public)")
            current.lastError = "노트 생성 실패: \(error)"
            try? store.save(current)
            if case NIMError.unauthorized = error { model.library.setWaiting(.nim, for: id) }
            model.recordingIssue = .failed("노트를 만들지 못했어요. \(error)")
        }
    }

    /// 노트 모델: 앱이 켜져 있는 동안 한 번만 목록을 확인한다 (8.2).
    private func noteModel(client: NIMClient) async throws -> String {
        if let cachedNoteModel { return cachedNoteModel }
        let available = try await client.listModels().filter { !unusableModels.contains($0) }
        guard let picked = NIMModelPicker.pick(from: available) else {
            trace("NIM 모델 목록 \(available.count)개, 쓸 만한 모델 없음: \(available.prefix(40).joined(separator: ", "))")
            throw NIMError.noUsableModel(available: available)
        }
        trace("노트 모델 선택: \(picked) (목록 \(available.count)개)")
        cachedNoteModel = picked
        return picked
    }

    /// 노트를 지우고 다시 만든다 (⌘⇧R).
    func regenerateNote(for id: String) {
        try? FileManager.default.removeItem(at: store.url("note.json", in: id))
        guard let manifest = try? store.loadManifest(id: id) else { return }
        model.library.reloadSessions()
        process(manifest)
    }

    /// 키를 넣은 뒤 기다리던 세션을 다시 처리한다.
    func retryWaitingSessions() {
        for manifest in store.allManifests() where manifest.state == .finalized || (manifest.state == .transcribed && !store.hasNote(id: manifest.id)) {
            model.library.setWaiting(nil, for: manifest.id)
            process(manifest)
        }
    }

    /// Keychain 읽기는 확인 창이 뜰 수 있어서 메인 스레드 밖에서 한다.
    private static func key(_ account: KeychainStore.Account) async -> String? {
        let value = await Task.detached(priority: .userInitiated) {
            try? KeychainStore().read(account)
        }.value
        guard let value, !value.isEmpty else { return nil }
        return value
    }
}
