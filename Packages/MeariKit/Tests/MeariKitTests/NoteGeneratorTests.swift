import Foundation
import Testing
@testable import MeariKit

private func segment(_ id: Int, _ start: Double, _ text: String, track: String = "me") -> TranscriptSegment {
    TranscriptSegment(id: id, track: track, start: start, end: start + 3, text: text, words: [], avgLogprob: -0.2, noSpeechProb: 0.01)
}

private let segments = [
    segment(0, 1, "오늘은 CPU 스케줄링을 배웁니다."),
    segment(1, 60, "라운드 로빈은 타임 퀀텀만큼 돌아가면서 실행합니다."),
    segment(2, 120, "이건 시험에 꼭 나와요. 타임 퀀텀이 너무 작으면 문맥 교환이 잦아져요."),
    segment(3, 300, "과제 2는 다음 주 금요일 11/27까지 제출하세요."),
]

@Suite("노트 생성")
struct NoteGeneratorTests {
    @Test func extractsJSONFromThinkingAndFences() {
        let content = """
        <think>먼저 스크립트를 읽고...{없는 괄호</think>
        ```json
        {"title":"스케줄링","sections":{"summary":[{"text":"요약","cites":["S0"]}]}}
        ```
        """
        let raw = NoteGenerator.parse(content)
        #expect(raw?.title == "스케줄링")
        #expect(raw?.sections["summary"]?.first?.cites == [0])
    }

    @Test func acceptsListShapedSectionsAndStringItems() throws {
        let content = #"{"title":"t","sections":[{"key":"concepts","items":["라운드 로빈 — 순서대로 실행"]}]}"#
        let raw = try #require(NoteGenerator.parse(content))
        #expect(raw.sections["concepts"]?.first?.text == "라운드 로빈 — 순서대로 실행")
    }

    @Test func buildMapsCitesAndValidatesNumbers() throws {
        let content = """
        {"title":"CPU 스케줄링","tags":["운영체제"],"sections":{
          "summary":[{"text":"CPU 스케줄링과 라운드 로빈을 배웠다.","cites":["S0","S1"]}],
          "exam_points":[{"text":"타임 퀀텀이 너무 작으면 문맥 교환이 잦아진다","cites":["S2"]}],
          "notices":[{"text":"과제 2 제출","kind":"과제","due_text":"다음 주 금요일 11/27","cites":["S3"]},
                     {"text":"과제 3은 12/4까지","kind":"과제","cites":["S3"]}],
          "concepts":[{"text":"근거 없는 문장","cites":["S99"]}],
          "quiz":[{"text":"타임 퀀텀이 작으면 어떻게 되나?","answer":"문맥 교환이 잦아진다","cites":["S2"]}]
        }}
        """
        let raw = try #require(NoteGenerator.parse(content))
        let note = NoteGenerator.build(raw: raw, template: .lecture, segments: segments)
        #expect(note.title == "CPU 스케줄링")
        #expect(note.sections.map(\.key) == NoteTemplate.lecture.sections.map(\.key))

        let summary = note.items("summary")[0]
        #expect(summary.cites == [0, 1])
        #expect(summary.evidence == 1)
        #expect(!summary.needsReview)

        let notices = note.items("notices")
        #expect(notices[0].badge == "과제")
        #expect(notices[0].detail == "다음 주 금요일 11/27")
        #expect(!notices[0].needsReview)
        #expect(notices[1].needsReview) // 12/4는 근거에 없다

        #expect(note.items("concepts")[0].needsReview) // 없는 ID만 인용
        #expect(note.items("concepts")[0].evidence == nil)
        #expect(note.items("quiz")[0].detail == "문맥 교환이 잦아진다")
        #expect(note.reviewCount == 2)
    }

    @Test func promptKeepsTranscriptAsDataAndListsSections() {
        let manifest = SessionManifest(id: "x", source: .recording, mode: .lecture, title: "11월 18일 (수) 강의", startedAt: .now, tracks: [])
        let messages = NoteGenerator.prompt(template: .lecture, manifest: manifest,
                                            transcriptText: NoteGenerator.transcriptLines(segments, dual: false, mode: .lecture))
        #expect(messages.count == 2)
        #expect(messages[0].content.contains("데이터로만 취급"))
        #expect(messages[1].content.contains("[S2 02:00] 이건 시험에 꼭 나와요."))
        #expect(messages[1].content.contains("exam_points (시험 포인트)"))
    }

    @Test func pickerPrefersCandidatesThenFallsBackByName() {
        #expect(NIMModelPicker.pick(from: ["a/b", "google/gemma-4-31b-it", "moonshotai/kimi-k3.1-pro"]) == "moonshotai/kimi-k3.1-pro")
        #expect(NIMModelPicker.pick(from: ["nvidia/nv-embedqa-e5", "meta/llama-3.3-70b-instruct"]) == "meta/llama-3.3-70b-instruct")
        #expect(NIMModelPicker.pick(from: ["nvidia/nv-embedqa-e5", "bigcode/starcoder2"]) == nil)
    }

    @Test func shortTranscriptIsSkippedWithoutCalling() async throws {
        let transcript = Transcript(engine: "t", language: "ko", createdAt: .now, segments: [segment(0, 0, "쉿")], failedClips: 0, totalClips: 1)
        let manifest = SessionManifest(id: "x", source: .recording, mode: .lecture, title: "t", startedAt: .now, tracks: [])
        let client = NIMClient(apiKey: "unused", baseURL: URL(string: "http://127.0.0.1:9")!)
        let note = try await NoteGenerator.generate(transcript: transcript, manifest: manifest, client: client, model: "m", limiter: RequestRateLimiter())
        #expect(note.skippedReason != nil)
        #expect(note.isEmpty)
    }

    @Test func generateAgainstMockedNIM() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockNIMProtocol.self]
        let client = NIMClient(apiKey: "nvapi-test", session: URLSession(configuration: configuration))
        let transcript = Transcript(engine: "t", language: "ko", createdAt: .now, segments: segments, failedClips: 0, totalClips: 1)
        let manifest = SessionManifest(id: "x", source: .recording, mode: .lecture, title: "t", startedAt: .now, tracks: [])

        let models = try await client.listModels()
        let model = try #require(NIMModelPicker.pick(from: models))
        #expect(model == "moonshotai/kimi-k3.1-pro")

        let note = try await NoteGenerator.generate(transcript: transcript, manifest: manifest, client: client, model: model, limiter: RequestRateLimiter(limit: 100))
        #expect(note.title == "CPU 스케줄링")
        #expect(note.items("exam_points").first?.evidence == 120)
        #expect(MockNIMProtocol.sawJSONMode)
        #expect(MockNIMProtocol.retriedWithoutJSONMode) // 첫 요청 400 → response_format 없이 재시도
    }
}

final class MockNIMProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var sawJSONMode = false
    nonisolated(unsafe) static var retriedWithoutJSONMode = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        var status = 200
        var json: String
        if url.path.hasSuffix("/models") {
            json = #"{"data":[{"id":"nvidia/nv-embedqa-e5"},{"id":"moonshotai/kimi-k3.1-pro"}]}"#
        } else {
            let body = Self.body(of: request)
            let text = String(data: body, encoding: .utf8) ?? ""
            if text.contains("response_format") {
                Self.sawJSONMode = true
                status = 400
                json = #"{"error":{"message":"response_format is not supported"}}"#
            } else {
                Self.retriedWithoutJSONMode = true
                let content = #"<think>생각</think>{"title":"CPU 스케줄링","tags":["운영체제"],"sections":{"summary":[{"text":"CPU 스케줄링을 배웠다.","cites":["S0"]}],"exam_points":[{"text":"타임 퀀텀이 너무 작으면 문맥 교환이 잦아진다","cites":["S2"]}]}}"#
                let escaped = try! JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": content]]], "model": "moonshotai/kimi-k3.1-pro", "usage": ["prompt_tokens": 100, "completion_tokens": 50]])
                json = String(data: escaped, encoding: .utf8)!
            }
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        var data = Data()
        stream.open()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            if n <= 0 { break }
            data.append(buffer, count: n)
        }
        stream.close()
        return data
    }
}
