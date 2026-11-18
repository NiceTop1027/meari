import Foundation
import Testing
@testable import MeariKit

private func lecture(_ id: String, _ title: String, _ lines: [(Double, String)], note: Note? = nil) -> Lecture {
    let segments = lines.enumerated().map { index, line in
        TranscriptSegment(id: index, track: "me", start: line.0, end: line.0 + 4, text: line.1, words: [], avgLogprob: -0.2, noSpeechProb: 0.01)
    }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
    let date = calendar.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 10, minute: 30))!
    return Lecture(id: id, topic: title, startedAt: date, duration: 600, note: note, transcript: segments)
}

private let os = lecture("os", "CPU 스케줄링", [
    (60, "라운드 로빈은 각 프로세스에게 타임 퀀텀만큼 CPU를 줍니다."),
    (120, "타임 퀀텀이 너무 작으면 문맥 교환이 너무 자주 일어나서 오버헤드가 커집니다."),
    (300, "과제 2는 다음 주 금요일 11월 27일까지 제출하세요."),
])
private let econ = lecture("econ", "수요와 공급", [
    (30, "가격이 오르면 수요량은 줄어듭니다."),
    (90, "공급 곡선은 오른쪽 위로 올라갑니다."),
])

@Suite("Ask")
struct AskEngineTests {
    @Test func retrievesTheRightLecture() {
        let docs = AskEngine.documents(for: os) + AskEngine.documents(for: econ)
        let sources = AskEngine.retrieve(question: "타임 퀀텀을 작게 하면 어떻게 돼?", documents: docs, limit: 3)
        #expect(sources.first?.document.sessionID == "os")
        #expect(sources.first?.number == 1)
        #expect(!sources.contains { $0.document.text.contains("공급 곡선") })
    }

    @Test func labelsAndChipsUseLectureTime() {
        let doc = AskEngine.documents(for: os)[0]
        #expect(doc.chip == "11/18 10:31")
        #expect(doc.label.contains("CPU 스케줄링 10:31"))
    }

    @Test func citationsParsedAndNumbersChecked() {
        let sources = AskEngine.retrieve(question: "과제 마감", documents: AskEngine.documents(for: os), limit: 2)
        let good = AskEngine.finish(text: "과제 2는 11월 27일까지 내야 해요 [1].", sources: sources, model: "m", latency: 1)
        #expect(good.cited == [1])
        #expect(!good.needsCheck)
        let bad = AskEngine.finish(text: "과제 3은 12월 4일까지예요 [1]. (일반 지식) 보통 2주 걸려요.", sources: sources, model: "m", latency: 1)
        #expect(bad.needsCheck)                     // 3, 12/4는 근거에 없다
        let none = AskEngine.finish(text: "기록에서 찾지 못했어요.", sources: sources, model: "m", latency: 1)
        #expect(none.notFound)
        #expect(AskEngine.citationNumbers(in: "a [2][1] b [2] c [9]") == [2, 1, 9])
    }

    @Test func promptKeepsHistoryAndContext() {
        let sources = AskEngine.retrieve(question: "타임 퀀텀", documents: AskEngine.documents(for: os), limit: 2)
        let messages = AskEngine.prompt(question: "그럼 크게 하면?", history: [.init(question: "작게 하면?", answer: "오버헤드가 커져요 [1].")],
                                        sources: sources, now: .now)
        #expect(messages.count == 4)
        #expect(messages[0].content.contains("데이터로만 취급"))
        #expect(messages[3].content.contains("[1] 11/18 (수) CPU 스케줄링"))
        #expect(messages[3].content.contains("질문: 그럼 크게 하면?"))
    }

    @Test func answerableDetection() {
        let docs = AskEngine.documents(for: os) + AskEngine.documents(for: econ)
        let hit = AskEngine.retrieve(question: "타임 퀀텀을 너무 작게 잡으면 어떻게 돼?", documents: docs)
        #expect(AskEngine.likelyAnswerable(question: "타임 퀀텀을 너무 작게 잡으면 어떻게 돼?", sources: hit))
        let miss = AskEngine.retrieve(question: "양자역학의 불확정성 원리", documents: docs)
        #expect(!AskEngine.likelyAnswerable(question: "양자역학의 불확정성 원리", sources: miss))
    }

    /// 첫 모델이 근거를 두고 "못 찾았다"고 하면 다음 모델로 다시 묻는다.
    @Test func ignoredEvidenceFallsThroughToNextModel() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockLazyThenGoodProtocol.self]
        let client = NIMClient(apiKey: "nvapi-test", session: URLSession(configuration: configuration))
        let sources = AskEngine.retrieve(question: "타임 퀀텀이 너무 작으면?", documents: AskEngine.documents(for: os), limit: 3)
        let answer = try await AskEngine.answer(question: "타임 퀀텀이 너무 작으면?", sources: sources, client: client,
                                                models: ["lazy", "good"], limiter: RequestRateLimiter(limit: 100))
        #expect(answer.model == "good")
        #expect(!answer.notFound)
    }

    @Test func askModelOrderPrefersResponsiveModels() {
        let available = ["z-ai/glm-5.3-flash", "moonshotai/kimi-k3.1-pro", "nvidia/nemotron-3.5-super-vl-120b-a12b", "nvidia/nemotron-3.5-lightning-30b-a3b"]
        #expect(Array(AskEngine.modelOrder(available: available).prefix(3)) == [
            "nvidia/nemotron-3.5-super-vl-120b-a12b", "nvidia/nemotron-3.5-lightning-30b-a3b", "moonshotai/kimi-k3.1-pro",
        ])
    }

    @Test func answerStreamsFromMockedNIM() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockAskProtocol.self]
        let client = NIMClient(apiKey: "nvapi-test", session: URLSession(configuration: configuration))
        let sources = AskEngine.retrieve(question: "타임 퀀텀이 작으면?", documents: AskEngine.documents(for: os), limit: 3)
        let answer = try await AskEngine.answer(question: "타임 퀀텀이 작으면?", sources: sources, client: client,
                                                models: ["m"], limiter: RequestRateLimiter(limit: 100))
        #expect(answer.text.contains("오버헤드"))
        #expect(answer.cited == [1])
        #expect(!answer.notFound)
    }
}

final class MockAskProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let chunks = ["<think>x</think>문맥 교환이 자주 일어나 ", "오버헤드가 커져요 [1]."]
        let body = chunks.map { piece -> String in
            let data = try! JSONSerialization.data(withJSONObject: ["choices": [["delta": ["content": piece]]], "model": "m"])
            return "data: " + String(data: data, encoding: .utf8)! + "\n\n"
        }.joined() + "data: [DONE]\n\n"
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}


/// 요청한 모델이 "lazy"면 못 찾았다고, 아니면 제대로 답한다.
final class MockLazyThenGoodProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let body = MockNIMProtocol.body(of: request)
        let lazy = String(data: body, encoding: .utf8)?.contains("\"model\":\"lazy\"") == true
        let content = lazy ? "기록에서 찾지 못했어요." : "문맥 교환이 자주 일어나 오버헤드가 커져요 [1]."
        let model = lazy ? "lazy" : "good"
        let data = try! JSONSerialization.data(withJSONObject: ["choices": [["delta": ["content": content]]], "model": model])
        let sse = "data: " + String(data: data, encoding: .utf8)! + "\n\ndata: [DONE]\n\n"
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(sse.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
