import Foundation
import MeariKit
import Observation

/// 키체인에서 API 키 읽기. 확인 창이 뜰 수 있어서 메인 스레드 밖에서 한다.
enum APIKeys {
    static func read(_ account: KeychainStore.Account) async -> String? {
        let value = await Task.detached(priority: .userInitiated) {
            try? KeychainStore().read(account)
        }.value
        guard let value, !value.isEmpty else { return nil }
        return value
    }
}

/// "메아리에게 묻기" 대화 (M-02 Ask).
@Observable
final class AskModel {
    struct Turn: Identifiable {
        enum State { case thinking, answered, failed }

        let id = UUID()
        var question: String
        var scopeTitle: String?
        var sourceCount: Int
        var state: State = .thinking
        var answer: AskAnswer?
        var error: String?
    }

    private(set) var turns: [Turn] = []
    /// nil이면 전체 강의
    var scopeLectureID: Lecture.ID?
    var draft = ""
    var isBusy: Bool { turns.last?.state == .thinking }

    @ObservationIgnored private let library: LibraryStore
    @ObservationIgnored private let store: SessionStore
    @ObservationIgnored private let limiter = RequestRateLimiter(limit: 20)
    @ObservationIgnored private var models: [String] = []
    /// 답이 오면 (Debug 스냅샷용)
    @ObservationIgnored var onAnswered: ((Turn) -> Void)?

    init(library: LibraryStore, store: SessionStore) {
        self.library = library
        self.store = store
    }

    var scopeTitle: String? {
        library.lecture(id: scopeLectureID).map { $0.note?.title ?? $0.displayTitle }
    }

    func ask(_ raw: String) {
        let question = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !isBusy else { return }
        draft = ""
        let lectures = scopeLectureID.flatMap { id in library.lecture(id: id).map { [$0] } } ?? library.lectures
        let documents = lectures.flatMap(AskEngine.documents(for:))
        let previous = turns.last { $0.state == .answered }?.question
        let sources = AskEngine.retrieve(question: question, previousQuestion: previous, documents: documents)
        let history = turns.compactMap { turn in
            turn.answer.map { AskEngine.Turn(question: turn.question, answer: $0.text) }
        }
        turns.append(Turn(question: question, scopeTitle: scopeTitle, sourceCount: sources.count))
        let turnID = turns[turns.count - 1].id
        let limiter = limiter
        let usage = store.usageLog
        Task {
            guard let key = await APIKeys.read(.nim) else {
                finish(turnID, error: "NVIDIA NIM 키가 없어요. 설정 > AI에서 넣어 주세요.")
                return
            }
            let client = NIMClient(apiKey: key)
            let models = await modelList(client: client)
            do {
                let answer = try await AskEngine.answer(
                    question: question, history: Array(history.suffix(3)), sources: sources,
                    client: client, models: models, limiter: limiter, usage: usage
                )
                finish(turnID, answer: answer)
                trace("Ask 답 \(String(format: "%.1f", answer.latency))초 \(answer.model) 근거 \(sources.count)개 중 \(answer.cited.count)개 인용\(answer.notFound ? " · 기록 없음" : "")\(answer.needsCheck ? " · 숫자 확인 필요" : "")")
            } catch {
                finish(turnID, error: (error as? NIMError)?.description ?? error.localizedDescription)
                trace("Ask 실패: \(error)")
            }
        }
    }

    func retry(_ turn: Turn) {
        turns.removeAll { $0.id == turn.id }
        ask(turn.question)
    }

    func clear() {
        guard !isBusy else { return }
        turns.removeAll()
    }

    private func finish(_ id: UUID, answer: AskAnswer? = nil, error: String? = nil) {
        guard let index = turns.firstIndex(where: { $0.id == id }) else { return }
        turns[index].answer = answer
        turns[index].error = error
        turns[index].state = answer == nil ? .failed : .answered
        onAnswered?(turns[index])
    }

    /// 빠른 모델 먼저, 그다음 정밀 모델 (서버가 멈추면 다음 것으로)
    private func modelList(client: NIMClient) async -> [String] {
        if !models.isEmpty { return models }
        guard let available = try? await client.listModels() else { return AnswerEngine.fastCandidates }
        models = AskEngine.modelOrder(available: available)
        return models
    }

    private func trace(_ message: String) {
        #if DEBUG
        let line = "\(ISO8601DateFormatter().string(from: .now)) \(message)\n"
        FileHandle.standardError.write(Data("[meari] \(message)\n".utf8))
        let url = store.root.deletingLastPathComponent().appendingPathComponent("debug.log")
        if let handle = try? FileHandle(forWritingTo: url) {
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
            try? handle.close()
        }
        #endif
    }
}
