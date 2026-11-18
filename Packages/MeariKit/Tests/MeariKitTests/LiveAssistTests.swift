import Foundation
import Testing
@testable import MeariKit

@Suite("실시간 조각")
struct LiveChunkerTests {
    /// 소음(-70dB) 1초 → 말(사인파) 2초 → 소음 1초 → 말 1.5초 → 소음 1초
    func signal(rate: Double = 16_000) -> [Float] {
        func noise(_ s: Double) -> [Float] { (0..<Int(s * rate)).map { _ in Float.random(in: -0.0003...0.0003) } }
        func tone(_ s: Double) -> [Float] { (0..<Int(s * rate)).map { 0.3 * Float(sin(2 * .pi * 220 * Double($0) / rate)) } }
        return noise(1) + tone(2) + noise(1) + tone(1.5) + noise(1)
    }

    @Test func cutsAtSilenceWithPreRoll() {
        let chunker = LiveChunker(sampleRate: 16_000)
        let samples = signal()
        var clips: [LiveChunker.Clip] = []
        samples.withUnsafeBufferPointer { buffer in
            // 50ms씩 나눠 넣기 (소비 큐처럼)
            var offset = 0
            while offset < buffer.count {
                let n = min(800, buffer.count - offset)
                clips += chunker.append(buffer.baseAddress! + offset, count: n)
                offset += n
            }
        }
        #expect(clips.count == 2)
        #expect(abs(clips[0].start - 0.7) < 0.15)       // 1초 - 여유 0.3초
        #expect(abs(clips[0].end - 3.2) < 0.2)          // 3초 + 꼬리 0.2초
        #expect(abs(clips[1].start - 3.7) < 0.15)
        #expect(clips.allSatisfy { abs(Double($0.samples.count) - ($0.end - $0.start) * 16_000) <= 1 })
        #expect(chunker.flush() == nil)
    }

    @Test func longSpeechIsSplitUnderMax() {
        var options = LiveChunker.Options()
        options.maxClip = 4
        let chunker = LiveChunker(sampleRate: 16_000, options: options)
        let rate = 16_000.0
        let tone = (0..<Int(11 * rate)).map { 0.3 * Float(sin(2 * .pi * 220 * Double($0) / rate)) }
        var clips: [LiveChunker.Clip] = []
        tone.withUnsafeBufferPointer { clips += chunker.append($0.baseAddress!, count: $0.count) }
        if let last = chunker.flush() { clips.append(last) }
        #expect(clips.count >= 3)
        #expect(clips.allSatisfy { $0.end - $0.start <= 4.05 })
        // 이어 붙이면 빈틈이 없다
        for (a, b) in zip(clips, clips.dropFirst()) { #expect(abs(a.end - b.start) < 0.001) }
    }
}

@Suite("질문 감지")
struct QuestionDetectorTests {
    @Test func detectsProfessorQuestion() {
        let s = QuestionDetector.score("여러분, 타임 퀀텀을 너무 작게 잡으면 어떻게 될까요?")
        #expect(s.isCandidate)
        #expect(s.value >= 0.8)
    }

    @Test func picksQuestionSentenceInsideLongLine() {
        let s = QuestionDetector.score("라운드 로빈은 순서대로 돌아갑니다. 그럼 타임 퀀텀은 언제 정하나요? 다음 장에서 봅시다.")
        #expect(s.isCandidate)
        #expect(s.sentence.contains("언제 정하나요"))
    }

    @Test func ignoresStatementsAndShortTags() {
        #expect(!QuestionDetector.score("왜냐하면 문맥 교환 비용이 크기 때문입니다.").isCandidate)
        #expect(!QuestionDetector.score("그쵸?").isCandidate)
        #expect(!QuestionDetector.score("오늘은 CPU 스케줄링을 배웁니다.").isCandidate)
        #expect(!QuestionDetector.score("그러니까").isCandidate)
    }

    @Test func nameCallAddsAndMarksAddressed() {
        let s = QuestionDetector.score("길동님 생각은 어떠세요?", myNames: ["길동"])
        #expect(s.addressedToMe)
        #expect(s.value >= 0.8)
    }
}

@Suite("근거 검색 · 에코")
struct EvidenceTests {
    @Test func bigramSearchFindsRelatedLine() {
        let docs = [
            EvidenceDocument(id: "1", text: "라운드 로빈은 타임 퀀텀만큼 돌아가며 실행합니다", label: "a", source: .currentRecording, sessionID: "s", time: 10),
            EvidenceDocument(id: "2", text: "오늘 점심은 학식에서 먹습니다", label: "b", source: .currentRecording, sessionID: "s", time: 20),
            EvidenceDocument(id: "3", text: "타임 퀀텀이 너무 작으면 문맥 교환이 잦아집니다", label: "c", source: .pastNote, sessionID: "t", time: nil),
        ]
        let hits = BigramIndex(docs).search("타임 퀀텀을 너무 작게 잡으면 어떻게 될까요?", limit: 3)
        #expect(hits.first?.document.id == "3")
        #expect(!hits.contains { $0.document.id == "2" })
    }

    @Test func echoOnMicChannelIsHidden() {
        func seg(_ track: String, _ start: Double, _ text: String) -> TranscriptSegment {
            TranscriptSegment(id: 0, track: track, start: start, end: start + 2, text: text, words: [], avgLogprob: -0.1, noSpeechProb: 0)
        }
        let result = TranscriptionPipeline.removeEcho([
            seg("others", 4.6, "지난번에 정한 출시일 언제였죠?"),
            seg("me", 4.7, "지난번에 정한 출시일 언제였죠"),
            seg("me", 9.0, "12월 9일로 정했습니다"),
        ])
        #expect(result.count == 2)
        #expect(result.map(\.track) == ["others", "me"])
    }

    /// 2026-11-19 시험에서 남았던 모양: 마이크 한 줄(16초)이 상대 줄 여러 개를 담는다.
    @Test func longMicLineSpanningSeveralSystemLinesIsHidden() {
        func seg(_ track: String, _ start: Double, _ end: Double, _ text: String) -> TranscriptSegment {
            TranscriptSegment(id: 0, track: track, start: start, end: end, text: text, words: [], avgLogprob: -0.1, noSpeechProb: 0)
        }
        let result = TranscriptionPipeline.removeEcho([
            seg("others", 19.4, 26.0, "먼저 FCFS 선입 선처리 방식은 먼저 도착한 프로세스부터 차례대로 실행합니다."),
            seg("me", 19.5, 32.8, "먼저 FCFS 선입선 처리 방식은 먼저 도착한 프로세스부터 차례대로 실행합니다. 구현은 쉽지만 긴 작업이 앞에 있으면 뒤에 있는 짧은 작업이 오래 기다리는"),
            seg("others", 26.4, 28.9, "구현은 쉽지만 긴 작업이 앞에 있으면"),
            seg("others", 29.1, 32.9, "뒤에 있는 짧은 작업이 오래 기다리는 호위 효과가 생깁니다."),
            seg("me", 33.0, 35.0, "아 그거 시험에 나온대"),
        ])
        #expect(result.filter { $0.track == "me" }.map(\.text) == ["아 그거 시험에 나온대"])
        #expect(result.filter { $0.track == "others" }.count == 3)
    }
}

@Suite("질문 답변")
struct AnswerEngineTests {
    @Test func answerIsParsedAndNumbersChecked() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockAnswerProtocol.self]
        let client = NIMClient(apiKey: "nvapi-test", session: URLSession(configuration: configuration))
        let evidence = [
            EvidenceDocument(id: "1", text: "타임 퀀텀이 너무 작으면 문맥 교환이 잦아집니다", label: "지금 녹음 10:31", source: .currentRecording, sessionID: "s", time: 60),
        ]
        let card = QuestionCard(id: "q1", askedAt: 61, track: "me", question: "타임 퀀텀을 너무 작게 잡으면 어떻게 될까요?", score: 0.85, addressedToMe: false)
        let answered = await AnswerEngine.answer(card: card, speaker: "교수", recent: [], evidence: evidence, mode: .lecture,
                                                 client: client, model: "m", limiter: RequestRateLimiter(limit: 100))
        #expect(answered.state == .answered)
        #expect(answered.say == "문맥 교환이 잦아져서 처리량이 떨어져요.")
        #expect(answered.sources.first?.isCurrentRecording == true)
        #expect(answered.points.count == 1)
        #expect(answered.needsCheck) // "30%"는 근거에 없다
        #expect(answered.confidence == "low")
    }

    @Test func manualWithoutQuestionAsksForSuggestion() {
        var card = QuestionCard(id: "m", askedAt: 10, track: "me", question: "라운드 로빈은 순서대로 실행합니다.", score: 0, addressedToMe: false, manual: true)
        #expect(card.isSuggestion)
        let messages = AnswerEngine.prompt(question: card.question, speaker: "교수", recent: [], evidence: [], mode: .lecture, suggestion: card.isSuggestion)
        #expect(messages[1].content.contains("최근 대화에 질문이 없다"))
        #expect(!messages[1].content.contains("질문 후보"))
        card.score = 0.85
        #expect(!card.isSuggestion)
    }

    @Test func fastModelPicker() {
        #expect(AnswerEngine.pickFastModel(from: ["moonshotai/kimi-k3.1-pro", "nvidia/nemotron-3.5-lightning-30b-a3b"]) == "nvidia/nemotron-3.5-lightning-30b-a3b")
        #expect(AnswerEngine.pickFastModel(from: ["moonshotai/kimi-k3.1-pro", "meta/llama-3.1-8b-instruct"]) == "meta/llama-3.1-8b-instruct")
    }
}

final class MockAnswerProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let content = #"{"is_question":true,"kind":"hint","say":"문맥 교환이 잦아져서 처리량이 떨어져요.","points":["오버헤드가 30% 넘게 커진다"],"sources":["C1"],"confidence":"high","fallback_say":"잘 모르겠습니다"}"#
        let event = try! JSONSerialization.data(withJSONObject: ["choices": [["delta": ["content": content], "finish_reason": "stop"]], "model": "m"])
        let body = Data(("data: " + String(data: event, encoding: .utf8)! + "\n\ndata: [DONE]\n\n").utf8)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
