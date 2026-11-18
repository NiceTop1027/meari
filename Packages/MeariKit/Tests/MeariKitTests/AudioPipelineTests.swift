import AVFoundation
import Foundation
import Testing
@testable import MeariKit

private func tempDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("meari-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func sine(seconds: Double, rate: Double = 48_000, frequency: Double = 440, amplitude: Float = 0.5) -> [Float] {
    (0..<Int(seconds * rate)).map { amplitude * Float(sin(2 * .pi * frequency * Double($0) / rate)) }
}

/// 테스트용 합성 녹음: 무음 1초 · 소리 3초 · 무음 1초 · 소리 3초 · 무음 0.5초 (16kHz WAV, 8.5초).
/// 외부 음성 파일 없이 가져오기·VAD·전사 흐름을 시험한다.
private func syntheticRecording(in dir: URL) throws -> URL {
    let rate = 16_000.0
    func silence(_ s: Double) -> [Float] { [Float](repeating: 0, count: Int(s * rate)) }
    func voice(_ s: Double) -> [Float] {
        (0..<Int(s * rate)).map { i in
            let t = Double(i) / rate
            return Float(0.3 * sin(2 * .pi * 180 * t) + 0.15 * sin(2 * .pi * 360 * t)) * Float(0.6 + 0.4 * sin(2 * .pi * 3 * t))
        }
    }
    let samples = silence(1) + voice(3) + silence(1) + voice(3) + silence(0.5)
    let url = dir.appendingPathComponent("synthetic-lecture.wav")
    try AudioTranscoder.wavData(samples: samples, sampleRate: Int(rate)).write(to: url)
    return url
}

@Suite("CAF 청크")
struct CAFChunkTests {
    @Test func closedChunkReadsBack() throws {
        let dir = try tempDirectory()
        let url = dir.appendingPathComponent("0000.caf")
        let samples = sine(seconds: 1.5)
        let writer = try CAFChunkWriter(url: url, sampleRate: 48_000)
        try samples.withUnsafeBufferPointer { try writer.append($0.baseAddress!, count: $0.count) }
        try writer.close()

        let file = try AVAudioFile(forReading: url)
        #expect(file.length == 72_000)
        #expect(file.fileFormat.sampleRate == 48_000)
        #expect(file.fileFormat.channelCount == 1)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1000)!
        try file.read(into: buffer)
        let first = buffer.floatChannelData![0][100]
        #expect(abs(first - samples[100]) < 0.001)
    }

    /// kill -9 흉내: 닫기 전(데이터 크기 -1) 파일도 쓴 데까지 읽혀야 한다 (C-04).
    @Test func unclosedChunkIsReadable() throws {
        let dir = try tempDirectory()
        let url = dir.appendingPathComponent("live.caf")
        let copy = dir.appendingPathComponent("crashed.caf")
        let writer = try CAFChunkWriter(url: url, sampleRate: 48_000)
        let samples = sine(seconds: 2)
        try samples.withUnsafeBufferPointer { try writer.append($0.baseAddress!, count: $0.count) }
        try FileManager.default.copyItem(at: url, to: copy) // 아직 close 안 함
        let file = try AVAudioFile(forReading: copy)
        #expect(file.length == 96_000)
        try writer.close()
    }
}

@Suite("링버퍼")
struct RingBufferTests {
    @Test func wrapsAroundAndCountsDrops() {
        let ring = AudioRingBuffer(capacity: 8)
        var input: [Float] = [1, 2, 3, 4, 5, 6]
        var output = [Float](repeating: 0, count: 8)
        ring.write(&input, count: 6)
        #expect(output.withUnsafeMutableBufferPointer { ring.read(into: $0.baseAddress!, maxCount: 4) } == 4)
        #expect(Array(output.prefix(4)) == [1, 2, 3, 4])
        var more: [Float] = [7, 8, 9, 10, 11, 12, 13]
        ring.write(&more, count: 7) // 남은 2 + 7 = 9 > 8 → 1개 버림
        #expect(ring.droppedFrames == 1)
        let n = output.withUnsafeMutableBufferPointer { ring.read(into: $0.baseAddress!, maxCount: 8) }
        #expect(n == 8)
        #expect(output == [5, 6, 7, 8, 9, 10, 11, 12])
    }
}

@Suite("VAD 조각")
struct ClipPlannerTests {
    func energies(_ parts: [(Double, Float)]) -> [Float] {
        parts.flatMap { seconds, db in [Float](repeating: db, count: Int(seconds / 0.03)) }
    }

    @Test func dropsSilenceAndMergesShortGaps() {
        let e = energies([(1, -70), (3, -20), (1, -70), (2, -20), (5, -70)])
        let clips = SpeechClipPlanner.clips(energies: e)
        #expect(clips.count == 1)
        #expect(abs(clips[0].start - 0.8) < 0.1)
        #expect(abs(clips[0].end - 7.2) < 0.1)
    }

    @Test func longGapSplitsClips() {
        let e = energies([(3, -20), (4, -70), (3, -20)])
        #expect(SpeechClipPlanner.clips(energies: e).count == 2)
    }

    @Test func longSpeechIsCutUnderMax() {
        let e = energies([(50, -20)])
        let clips = SpeechClipPlanner.clips(energies: e)
        #expect(clips.count >= 3)
        #expect(clips.allSatisfy { $0.duration <= 20.01 })
        #expect(abs(clips.last!.end - 50) < 0.3)
    }

    @Test func silenceOnlyProducesNothing() {
        #expect(SpeechClipPlanner.clips(energies: energies([(10, -70)])).isEmpty)
    }
}

@Suite("마무리 · 가져오기")
struct FinalizeTests {
    @Test func chunksBecomeOneM4AAndAreDeleted() throws {
        let store = SessionStore(root: try tempDirectory())
        let id = "test-session"
        _ = try store.createDirectory(for: id)
        var paths: [String] = []
        for i in 0..<2 {
            let path = String(format: "chunks/me/%04d.caf", i)
            let writer = try CAFChunkWriter(url: store.url(path, in: id), sampleRate: 48_000)
            let samples = sine(seconds: 1)
            try samples.withUnsafeBufferPointer { try writer.append($0.baseAddress!, count: $0.count) }
            try writer.close()
            paths.append(path)
        }
        var manifest = SessionManifest(id: id, source: .recording, mode: .lecture, title: "t", startedAt: .now, tracks: [
            .init(name: "me", device: nil, sampleRate: 48_000, chunks: paths, startOffset: 0, frames: 0, droppedFrames: 0),
        ])
        manifest.state = .recording
        try store.save(manifest)

        let recovered = SessionFinalizer.recoverUnfinished(store: store)
        #expect(recovered.count == 1)
        let result = try #require(recovered.first)
        #expect(result.state == .finalized)
        #expect(result.tracks[0].audioFile == "me.m4a")
        #expect(result.tracks[0].frames == 96_000)
        #expect(!FileManager.default.fileExists(atPath: store.url("chunks", in: id).path))
        let m4a = try AVAudioFile(forReading: store.url("me.m4a", in: id))
        #expect(abs(Double(m4a.length) / 48_000 - 2) < 0.1)
    }

    @Test func importsAudioFile() throws {
        let sample = try syntheticRecording(in: try tempDirectory())
        let store = SessionStore(root: try tempDirectory())
        let manifest = try AudioImporter.importFile(sample, store: store)
        #expect(manifest.state == .finalized)
        #expect(manifest.source == .imported)
        #expect(abs(manifest.duration - 8.5) < 0.1)
        #expect(FileManager.default.fileExists(atPath: store.url("me.m4a", in: manifest.id).path))
    }
}

@Suite("WAV · Groq")
struct GroqTests {
    @Test func wavHeader() {
        let data = AudioTranscoder.wavData(samples: [0, 0.5, -0.5])
        #expect(data.count == 44 + 6)
        #expect(String(data: data.prefix(4), encoding: .ascii) == "RIFF")
        #expect(String(data: data[8..<12], encoding: .ascii) == "WAVE")
    }

    @Test func assembleOffsetsAndFilters() throws {
        let json = """
        {"text":"안녕하세요 시청해 주셔서 감사합니다","language":"korean","segments":[
          {"start":0.0,"end":1.5,"text":" 안녕하세요","avg_logprob":-0.2,"no_speech_prob":0.01,"compression_ratio":0.8},
          {"start":1.5,"end":3.0,"text":" 시청해 주셔서 감사합니다","avg_logprob":-1.2,"no_speech_prob":0.7,"compression_ratio":0.9}],
         "words":[{"word":"안녕하세요","start":0.1,"end":1.2}]}
        """
        let response = try JSONDecoder().decode(GroqTranscription.self, from: Data(json.utf8))
        let track = SessionManifest.Track(name: "me", device: nil, sampleRate: 48_000, chunks: [], startOffset: 0.5, frames: 0, droppedFrames: 0)
        let result = TranscriptionPipeline.ClipResult(track: "me", clip: .init(start: 10, end: 13), response: response)
        let segments = TranscriptionPipeline.assemble([(track, result)])
        #expect(segments.count == 1)
        #expect(segments[0].text == "안녕하세요")
        #expect(abs(segments[0].start - 10.5) < 0.001)
        #expect(segments[0].words.count == 1)
        #expect(abs(segments[0].words[0].start - 10.6) < 0.001)
    }

    /// 가져온 녹음 → VAD 조각 → (가짜) Groq → 스크립트까지 한 번에.
    @Test func pipelineRunsAgainstMockedGroq() async throws {
        let sample = try syntheticRecording(in: try tempDirectory())
        let store = SessionStore(root: try tempDirectory())
        let manifest = try AudioImporter.importFile(sample, store: store)

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockGroqProtocol.self]
        let client = GroqClient(apiKey: "test-key", session: URLSession(configuration: configuration))
        let transcript = try await TranscriptionPipeline.run(
            manifest: manifest, store: store, client: client,
            limiter: RequestRateLimiter(limit: 100), progress: { _ in }
        )
        #expect(transcript.totalClips >= 1)
        #expect(transcript.failedClips == 0)
        #expect(transcript.segments.first?.text == "테스트 문장")
        #expect(MockGroqProtocol.lastRequestHadWav)
        // 캐시가 남아서 다시 돌리면 요청 없이 끝난다
        let again = try await TranscriptionPipeline.run(
            manifest: manifest, store: store, client: client,
            limiter: RequestRateLimiter(limit: 100), progress: { _ in }
        )
        #expect(again.segments.count == transcript.segments.count)
    }
}

final class MockGroqProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var lastRequestHadWav = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buffer, maxLength: buffer.count)
                if n <= 0 { break }
                body.append(buffer, count: n)
            }
            stream.close()
        }
        Self.lastRequestHadWav = body.range(of: Data("RIFF".utf8)) != nil
            && request.value(forHTTPHeaderField: "Authorization") == "Bearer test-key"
        let json = #"{"text":"테스트 문장","segments":[{"start":0.0,"end":2.0,"text":" 테스트 문장","avg_logprob":-0.1,"no_speech_prob":0.01,"compression_ratio":1.0}],"words":[]}"#
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
