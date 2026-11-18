import Foundation
import MeariKit
import OSLog

/// 녹음 중 실시간 자막(T-01)과 질문 도우미(4.4, 강의는 S-12 교수 질문 힌트).
final class LiveAssistant {
    private let model: AppModel
    private let store: SessionStore
    private let groqLimiter: RequestRateLimiter
    private let nimLimiter: RequestRateLimiter
    private let log = Logger(subsystem: "com.me.meari", category: "assist")
    private let trace: (String) -> Void

    private var transcriber: LiveTranscriber?
    private var sessionID: String?
    private var mode: RecordingMode = .lecture
    private var nimClient: NIMClient?
    private var fastModel: String?
    /// 지난 세션 근거 (녹음 시작 때 한 번 만든다)
    private var pastDocuments: [EvidenceDocument] = []

    init(model: AppModel, store: SessionStore, groqLimiter: RequestRateLimiter, nimLimiter: RequestRateLimiter, trace: @escaping (String) -> Void) {
        self.model = model
        self.store = store
        self.groqLimiter = groqLimiter
        self.nimLimiter = nimLimiter
        self.trace = trace
    }

    var isActive: Bool { transcriber != nil }

    /// 녹음 엔진이 시작된 직후 부른다.
    func begin(engine: RecordingEngine, mode: RecordingMode, groqKey: String, nimKey: String?) {
        let id = engine.id
        sessionID = id
        self.mode = mode
        let transcriber = LiveTranscriber(
            sessionID: id, store: store, client: GroqClient(apiKey: groqKey),
            limiter: groqLimiter, usage: store.usageLog
        ) { [weak self] snapshot in
            Task { @MainActor in self?.apply(snapshot) }
        }
        self.transcriber = transcriber
        engine.setLiveClipHandler { track, offset, clip in
            Task { await transcriber.submit(track: track, trackOffset: offset, clip: clip) }
        }
        model.liveActive = true
        nimClient = (model.assistantEnabled && mode != .memo) ? nimKey.map { NIMClient(apiKey: $0) } : nil
        pastDocuments = Self.pastDocuments(from: model.library.lectures, excluding: id)
        trace("실시간 자막 시작 \(id) 질문 도우미 \(nimClient == nil ? "꺼짐" : "켜짐") 지난 근거 \(pastDocuments.count)개")
    }

    /// 녹음 종료 뒤: 보내는 중인 조각을 기다리고 질문 기록을 저장한다.
    func end() async -> Bool {
        guard let transcriber, let sessionID else { return false }
        let counts = await transcriber.finish()
        let final = await transcriber.snapshot
        model.liveSegments = final.segments
        model.livePending = 0
        try? store.save(questions: model.questionCards, for: sessionID)
        trace("실시간 자막 끝 \(sessionID) 조각 \(counts.completed)개 성공, \(counts.failed)개 실패, 질문 카드 \(model.visibleCards.count)개")
        self.transcriber = nil
        self.sessionID = nil
        nimClient = nil
        return true
    }

    // MARK: - 자막

    private func apply(_ snapshot: LiveTranscriber.Snapshot) {
        guard transcriber != nil else { return }
        model.liveSegments = snapshot.segments
        model.livePending = snapshot.pending
        for segment in snapshot.newSegments {
            considerQuestion(segment)
        }
    }

    // MARK: - 질문 (4.4.2 → 4.4.5)

    private func considerQuestion(_ segment: TranscriptSegment) {
        guard nimClient != nil else { return }
        // 두 채널이면 상대·수업 채널의 질문만 (내가 한 질문은 답하지 않는다, 4.4.13)
        if model.recordingTracks.count > 1, segment.track == "me" { return }
        let score = QuestionDetector.score(segment.text, myNames: model.nameList)
        guard score.isCandidate else { return }
        // 30초 안에 비슷한 질문이면 새 카드를 만들지 않는다
        let grams = Set(score.sentence)
        if model.questionCards.contains(where: { abs($0.askedAt - segment.start) < 30 && Self.similarity(grams, Set($0.question)) > 0.8 }) { return }
        let card = QuestionCard(
            id: "\(segment.track):\(Int(segment.start * 10))",
            askedAt: segment.start, track: segment.track, question: score.sentence,
            score: score.value, addressedToMe: score.addressedToMe
        )
        trace("질문 후보 \(String(format: "%.2f", score.value)) \(score.reasons.joined(separator: "+"))")
        start(card)
    }

    /// ⌥⌘A: 최근 30초에서 가장 질문다운 문장에 답한다 (Q-05).
    func answerRecentQuestion() {
        guard nimClient != nil else {
            model.recordingIssue = .failed("질문 도우미를 쓰려면 녹음 중이어야 하고 NIM 키가 있어야 해요.")
            return
        }
        let now = model.liveSegments.last?.end ?? 0
        let recent = model.liveSegments.filter { $0.start >= now - 30 }
        guard !recent.isEmpty else { return }
        let best = recent.map { ($0, QuestionDetector.score($0.text, myNames: model.nameList)) }.max { $0.1.value < $1.1.value }!
        // 질문이 없으면 마지막 두 줄을 "최근 얘기"로 넘겨서 말할 거리를 받는다 (질문처럼 보여 주지 않는다)
        let question = best.1.isCandidate ? best.1.sentence : recent.suffix(2).map(\.text).joined(separator: " ")
        let card = QuestionCard(
            id: "manual:\(Int(Date().timeIntervalSince1970))", askedAt: best.1.isCandidate ? best.0.start : (recent.last?.start ?? best.0.start),
            track: best.0.track, question: question, score: best.1.value,
            addressedToMe: best.1.addressedToMe, manual: true
        )
        start(card)
    }

    func dismiss(_ id: String) {
        guard let index = model.questionCards.firstIndex(where: { $0.id == id }) else { return }
        model.questionCards[index].state = .dismissed
    }

    private func start(_ card: QuestionCard) {
        guard let client = nimClient else { return }
        model.questionCards.insert(card, at: 0)
        let speaker = model.speakerName(for: card.track).isEmpty ? "상대" : model.speakerName(for: card.track)
        let recent = model.liveSegments
            .filter { $0.start >= card.askedAt - 60 && $0.start <= card.askedAt + 3 }
            .map { AnswerEngine.Line(time: $0.start, speaker: model.speakerName(for: $0.track), text: $0.text) }
        let evidence = evidence(for: card)
        let mode = mode
        let limiter = nimLimiter
        let usage = store.usageLog
        Task {
            guard let modelID = await fastModelID(client: client) else {
                update(card.id) { $0.state = .failed; $0.error = "쓸 수 있는 빠른 모델이 없어요" }
                return
            }
            let result = await AnswerEngine.answer(
                card: card, speaker: speaker, recent: recent, evidence: evidence, mode: mode,
                client: client, model: modelID, limiter: limiter, usage: usage
            )
            update(card.id) { $0 = result }
            trace("질문 카드 \(result.state.rawValue) \(String(format: "%.1f", result.latency ?? 0))초 근거 \(result.sources.count)개 \(result.needsCheck ? "확인 필요" : "")")
            if let sessionID { try? store.save(questions: model.questionCards, for: sessionID) }
        }
    }

    private func update(_ id: String, _ change: (inout QuestionCard) -> Void) {
        guard let index = model.questionCards.firstIndex(where: { $0.id == id }) else { return }
        change(&model.questionCards[index])
    }

    private func fastModelID(client: NIMClient) async -> String? {
        if let fastModel { return fastModel }
        guard let models = try? await client.listModels(), let picked = AnswerEngine.pickFastModel(from: models) else { return nil }
        trace("질문 답변 모델 선택: \(picked)")
        fastModel = picked
        return picked
    }

    // MARK: - 근거 (4.4.4)

    private func evidence(for card: QuestionCard) -> [EvidenceDocument] {
        let started = model.recordingStartedAt ?? .now
        let current = model.liveSegments
            .filter { $0.end <= card.askedAt + 0.5 && !$0.text.contains(card.question) }
            .map { segment in
                EvidenceDocument(
                    id: "now:\(segment.id)", text: segment.text,
                    label: "지금 녹음 \(MeariFormat.timeOfDay(started.addingTimeInterval(segment.start)))",
                    source: .currentRecording, sessionID: sessionID ?? "", time: segment.start,
                    boost: card.askedAt - segment.start < 600 ? 0.3 : 0.1
                )
            }
        let index = BigramIndex(current + pastDocuments)
        return index.search(card.question, limit: 6).map(\.document)
    }

    static func pastDocuments(from lectures: [Lecture], excluding id: String) -> [EvidenceDocument] {
        var documents: [EvidenceDocument] = []
        for lecture in lectures where lecture.id != id {
            let date = MeariFormat.shortDate(lecture.startedAt)
            if let note = lecture.note {
                for line in note.allLines {
                    documents.append(EvidenceDocument(
                        id: "note:\(lecture.id):\(line.id)", text: line.text, label: "\(date) \(lecture.displayTitle) 노트",
                        source: .pastNote, sessionID: lecture.id, time: line.evidence, boost: 0.1
                    ))
                }
            }
            for segment in lecture.transcript {
                documents.append(EvidenceDocument(
                    id: "tx:\(lecture.id):\(segment.id)", text: segment.text,
                    label: "\(date) \(lecture.displayTitle) \(MeariFormat.timeOfDay(lecture.startedAt.addingTimeInterval(segment.start)))",
                    source: .pastTranscript, sessionID: lecture.id, time: segment.start
                ))
            }
        }
        return documents
    }

    static func similarity(_ a: Set<Character>, _ b: Set<Character>) -> Double {
        let union = a.union(b).count
        return union == 0 ? 0 : Double(a.intersection(b).count) / Double(union)
    }
}
