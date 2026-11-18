import Foundation

/// Groq Whisper 응답 (`response_format=verbose_json`).
public struct GroqTranscription: Codable, Sendable {
    public struct Segment: Codable, Sendable {
        public var start: Double
        public var end: Double
        public var text: String
        public var avg_logprob: Double?
        public var no_speech_prob: Double?
        public var compression_ratio: Double?
    }

    public struct Word: Codable, Sendable {
        public var word: String
        public var start: Double
        public var end: Double
    }

    public var text: String
    public var language: String?
    public var duration: Double?
    public var segments: [Segment]?
    public var words: [Word]?
}

public enum GroqError: Error, CustomStringConvertible, Sendable {
    case missingKey
    case unauthorized
    case rateLimited(retryAfter: Double)
    case http(status: Int, message: String)
    case invalidResponse(String)
    case network(String)

    public var description: String {
        switch self {
        case .missingKey: "Groq 키가 없어요. 설정 > AI에서 넣어 주세요."
        case .unauthorized: "Groq 키가 맞지 않아요 (401). 설정 > AI에서 다시 넣어 주세요."
        case .rateLimited(let wait): "Groq 한도에 걸렸어요. \(Int(wait))초 뒤 다시 시도해요."
        case .http(let status, let message): "Groq 오류 \(status): \(message)"
        case .invalidResponse(let detail): "Groq 응답을 읽지 못했어요: \(detail)"
        case .network(let detail): "네트워크 오류: \(detail)"
        }
    }

    /// 다시 보내 볼 만한 오류인지.
    var isRetryable: Bool {
        switch self {
        case .rateLimited, .network: true
        case .http(let status, _): status >= 500
        default: false
        }
    }
}

/// Groq 음성 인식 (OpenAI 호환 REST, 8.4).
public struct GroqClient: Sendable {
    public static let defaultBaseURL = URL(string: "https://api.groq.com/openai/v1")!

    public let model: String
    private let apiKey: String
    private let baseURL: URL
    private let session: URLSession

    public init(apiKey: String, model: String = "whisper-large-v3", baseURL: URL = GroqClient.defaultBaseURL, session: URLSession = .shared) {
        self.apiKey = apiKey
        self.model = model
        self.baseURL = baseURL
        self.session = session
    }

    public func transcribe(wav: Data, language: String? = "ko", prompt: String? = nil) async throws -> GroqTranscription {
        let boundary = "meari-\(UUID().uuidString)"
        var request = URLRequest(url: baseURL.appendingPathComponent("audio/transcriptions"))
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        var fields: [(String, String)] = [
            ("model", model),
            ("response_format", "verbose_json"),
            ("temperature", "0"),
            ("timestamp_granularities[]", "segment"),
            ("timestamp_granularities[]", "word"),
        ]
        if let language { fields.append(("language", language)) }
        if let prompt, !prompt.isEmpty { fields.append(("prompt", prompt)) }
        request.httpBody = Self.multipartBody(fields: fields, fileName: "clip.wav", mimeType: "audio/wav", file: wav, boundary: boundary)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw GroqError.network(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw GroqError.invalidResponse("HTTP 응답 아님") }
        switch http.statusCode {
        case 200:
            do {
                return try JSONDecoder().decode(GroqTranscription.self, from: data)
            } catch {
                throw GroqError.invalidResponse(error.localizedDescription)
            }
        case 401, 403:
            throw GroqError.unauthorized
        case 429:
            let wait = http.value(forHTTPHeaderField: "retry-after").flatMap(Double.init) ?? 10
            throw GroqError.rateLimited(retryAfter: wait)
        default:
            throw GroqError.http(status: http.statusCode, message: Self.errorMessage(from: data))
        }
    }

    static func errorMessage(from data: Data) -> String {
        struct Envelope: Decodable { struct Inner: Decodable { var message: String? }; var error: Inner? }
        if let envelope = try? JSONDecoder().decode(Envelope.self, from: data), let message = envelope.error?.message {
            return message
        }
        return String(data: data.prefix(300), encoding: .utf8) ?? ""
    }

    static func multipartBody(fields: [(String, String)], fileName: String, mimeType: String, file: Data, boundary: String) -> Data {
        var body = Data()
        func line(_ string: String) { body.append(Data((string + "\r\n").utf8)) }
        for (name, value) in fields {
            line("--\(boundary)")
            line("Content-Disposition: form-data; name=\"\(name)\"")
            line("")
            line(value)
        }
        line("--\(boundary)")
        line("Content-Disposition: form-data; name=\"file\"; filename=\"\(fileName)\"")
        line("Content-Type: \(mimeType)")
        line("")
        body.append(file)
        line("")
        line("--\(boundary)--")
        return body
    }
}

/// 분당 요청 수 제한 (Groq whisper 무료: 20 RPM → 여유를 두고 18).
public actor RequestRateLimiter {
    private let limit: Int
    private let window: TimeInterval
    private var sent: [Date] = []

    public init(limit: Int = 18, per window: TimeInterval = 60) {
        self.limit = limit
        self.window = window
    }

    public func acquire() async {
        while true {
            let now = Date()
            sent.removeAll { now.timeIntervalSince($0) >= window }
            if sent.count < limit {
                sent.append(now)
                return
            }
            let wait = window - now.timeIntervalSince(sent[0]) + 0.05
            try? await Task.sleep(for: .seconds(max(0.05, wait)))
        }
    }
}
