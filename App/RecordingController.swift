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
    private var cachedNoteModels: [String] = []
    private var cachedFastModels: [String] = []
    /// 응답이 없었던 모델은 잠시 건너뛴다 (막힌 서버를 노트마다 30초씩 기다리지 않게)
    private var stalledUntil: [String: Date] = [:]

    private func preferResponsive(_ models: [String]) -> [String] {
        let ready = models.filter { (stalledUntil[$0] ?? .distantPast) <= .now }
        return ready.isEmpty ? models : ready
    }

    private func noteStall(_ error: Error, model: String) {
        guard case NIMError.stalled = error else { return }
        stalledUntil[model] = Date().addingTimeInterval(15 * 60)
        trace("\(model) 15분 동안 건너뜀 (응답 없음)")
    }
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
                || (manifest.state == .transcribed && needsNoteWork(manifest.id)) {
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

    /// 노트가 없거나 빠른 노트만 있으면 할 일이 남아 있다.
    private func needsNoteWork(_ id: String) -> Bool {
        guard let note = store.loadNote(id: id) else { return true }
        return note.isQuick
    }

    /// 2단계 노트 (N-05):
    /// 1) 빠른 모델(질문 답변과 같은 lightning)로 먼저 만들어 바로 보여 준다.
    /// 2) 정밀 모델(kimi)로 다시 만들어 바꿔치기한다. 느리거나 실패해도 빠른 노트는 남는다.
    /// 2026-11-19: kimi 무료 서버가 72초 녹음에 95초, 다시 만들기는 끝나지 않는 일이 있었다.
    private func generateNoteIfNeeded(_ current: inout SessionManifest) async {
        let id = current.id
        guard current.state == .transcribed, needsNoteWork(id), let transcript = store.loadTranscript(id: id) else { return }
        guard let key = await Self.key(.nim) else {
            trace("NIM 키 없음 → 노트 대기 \(id)")
            model.library.setWaiting(.nim, for: id)
            return
        }
        model.library.setWaiting(nil, for: id)
        let client = NIMClient(apiKey: key)
        let noteStarted = Date()

        // 1단계: 빠른 노트 (아직 아무 노트도 없을 때만). 첫 글자가 15초 안에 안 오면 다음 빠른 모델로.
        if store.loadNote(id: id) == nil {
            model.library.setDetail("빠른 노트 만드는 중", for: id)
            for fast in preferResponsive(await fastModels(client: client)).prefix(2) {
                do {
                    trace("빠른 노트 시작 \(id) model=\(fast) 줄 \(transcript.segments.count)")
                    let quick = try await NoteGenerator.generate(
                        transcript: transcript, manifest: current, client: client, model: fast,
                        limiter: nimLimiter, usage: store.usageLog,
                        stage: Note.quickStage, timeout: 90, firstTokenTimeout: 15, maxRetries: 0
                    )
                    try store.save(quick, for: id)
                    applyTitle(from: quick, to: &current)
                    trace("빠른 노트 완료 \(id) \(seconds(since: noteStarted))초 \(fast) 항목 \(quick.allLines.count) 검증필요 \(quick.reviewCount)\(quick.skippedReason.map { " (\($0))" } ?? "")")
                    if quick.skippedReason != nil { return }  // 너무 짧은 녹음 → 정밀본도 필요 없다
                    model.library.reloadSessions()
                    break
                } catch NIMError.unauthorized {
                    model.library.setWaiting(.nim, for: id)
                    return
                } catch {
                    noteStall(error, model: fast)
                    trace("빠른 노트 \(fast) 실패 \(seconds(since: noteStarted))초: \(error) → 다음 모델")
                }
            }
        }

        // 2단계: 정밀 노트
        model.library.setDetail(store.loadNote(id: id) == nil ? "노트 만드는 중" : "정밀 노트 만드는 중", for: id)
        let finalStarted = Date()
        do {
            var note: Note?
            var lastError: Error = NIMError.noUsableModel(available: [])
            // 막히면 같은 모델을 다시 기다리지 않고 다음 후보로 (kimi 무료 서버가 180초씩 응답 없던 일이 있었다)
            for modelID in preferResponsive(try await noteModels(client: client)).prefix(2) {
                do {
                    trace("정밀 노트 시작 \(id) model=\(modelID) 줄 \(transcript.segments.count)")
                    note = try await NoteGenerator.generate(
                        transcript: transcript, manifest: current, client: client, model: modelID,
                        limiter: nimLimiter, usage: store.usageLog,
                        stage: Note.finalStage, timeout: 300, firstTokenTimeout: 30, maxRetries: 0
                    )
                    break
                } catch NIMError.unauthorized {
                    throw NIMError.unauthorized
                } catch {
                    if case NIMError.modelNotFound = error { unusableModels.insert(modelID) }
                    noteStall(error, model: modelID)
                    trace("정밀 노트 \(modelID) 실패: \(error) → 다음 모델")
                    lastError = error
                }
            }
            guard let note else { throw lastError }
            try store.save(note, for: id)
            applyTitle(from: note, to: &current)
            current.lastError = nil
            try? store.save(current)
            trace("정밀 노트 완료 \(id) \(seconds(since: finalStarted))초 (전체 \(seconds(since: noteStarted))초) 섹션 \(note.sections.filter { !$0.items.isEmpty }.count) 항목 \(note.allLines.count) 검증필요 \(note.reviewCount)\(note.skippedReason.map { " (\($0))" } ?? "")")
        } catch {
            let hasQuick = store.loadNote(id: id)?.isQuick == true
            trace("정밀 노트 실패 \(id) \(seconds(since: finalStarted))초: \(error)\(hasQuick ? " → 빠른 노트 유지" : "")")
            log.error("노트 실패 \(id, privacy: .public): \(String(describing: error), privacy: .public)")
            if case NIMError.unauthorized = error { model.library.setWaiting(.nim, for: id) }
            if !hasQuick {
                current.lastError = "노트 생성 실패: \(error)"
                try? store.save(current)
                model.recordingIssue = .failed("노트를 만들지 못했어요. \(error)")
            }
        }
    }

    private func applyTitle(from note: Note, to manifest: inout SessionManifest) {
        guard manifest.titleEdited != true, let title = note.title, !title.isEmpty, title != manifest.title else { return }
        manifest.title = title
        try? store.save(manifest)
    }

    private func seconds(since date: Date) -> String {
        String(format: "%.0f", Date().timeIntervalSince(date))
    }

    /// 빠른 노트 모델 후보 (질문 답변과 같은 계열, 8.2 lightning → flash 계열)
    private func fastModels(client: NIMClient) async -> [String] {
        if cachedFastModels.isEmpty, let available = try? await client.listModels() {
            cachedFastModels = AnswerEngine.rankedFastModels(from: available)
            trace("빠른 노트 모델 후보: \(cachedFastModels.joined(separator: ", "))")
        }
        return cachedFastModels.filter { !unusableModels.contains($0) }
    }

    /// 정밀 노트 모델 후보 (선호 순서). 앱이 켜져 있는 동안 한 번만 목록을 확인한다 (8.2).
    private func noteModels(client: NIMClient) async throws -> [String] {
        if cachedNoteModels.isEmpty {
            let available = try await client.listModels()
            cachedNoteModels = NIMModelPicker.ranked(from: available)
            trace("노트 모델 후보: \(cachedNoteModels.joined(separator: ", ")) (목록 \(available.count)개)")
        }
        let usable = cachedNoteModels.filter { !unusableModels.contains($0) }
        guard !usable.isEmpty else { throw NIMError.noUsableModel(available: cachedNoteModels) }
        return usable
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
        for manifest in store.allManifests() where manifest.state == .finalized || (manifest.state == .transcribed && needsNoteWork(manifest.id)) {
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
