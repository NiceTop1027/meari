import Foundation

public enum NIMError: Error, CustomStringConvertible, Sendable {
    case missingKey
    case unauthorized
    case rateLimited(retryAfter: Double)
    case modelNotFound(String)
    case badRequest(String)
    case http(status: Int, message: String)
    case invalidResponse(String)
    case network(String)
    /// 스트리밍 중 서버가 응답하지 않음 (첫 글자 없음 · 중간에 멈춤 · 전체 시간 초과) → 다음 모델로 넘어간다
    case stalled(String)
    case noUsableModel(available: [String])

    public var description: String {
        switch self {
        case .missingKey: "NVIDIA NIM 키가 없어요. 설정 > AI에서 넣어 주세요."
        case .unauthorized: "NIM 키가 맞지 않아요 (401). 설정 > AI에서 다시 넣어 주세요."
        case .rateLimited(let wait): "NIM 한도에 걸렸어요. \(Int(wait))초 뒤 다시 시도해요."
        case .modelNotFound(let model): "NIM에 \(model) 모델이 없어요."
        case .badRequest(let message): "NIM 요청 오류: \(message)"
        case .http(let status, let message): "NIM 오류 \(status): \(message)"
        case .invalidResponse(let detail): "NIM 응답을 읽지 못했어요: \(detail)"
        case .network(let detail): "네트워크 오류: \(detail)"
        case .stalled(let detail): "NIM 서버가 응답하지 않아요 (\(detail))"
        case .noUsableModel(let available): "쓸 수 있는 노트 모델이 없어요 (목록 \(available.count)개)."
        }
    }

    var isRetryable: Bool {
        switch self {
        case .rateLimited, .network: true
        case .http(let status, _): status >= 500
        default: false
        }
    }
}

public struct ChatMessage: Codable, Sendable {
    public var role: String
    public var content: String

    public init(role: String, content: String) {
        self.role = role
        self.content = content
    }

    public static func system(_ content: String) -> ChatMessage { .init(role: "system", content: content) }
    public static func user(_ content: String) -> ChatMessage { .init(role: "user", content: content) }
    public static func assistant(_ content: String) -> ChatMessage { .init(role: "assistant", content: content) }
}

public struct ChatResult: Sendable {
    public var content: String
    /// 생각 단계 출력 길이 (글자 수, 없으면 0)
    public var reasoningCharacters: Int
    public var model: String
    public var promptTokens: Int?
    public var completionTokens: Int?
    public var latency: TimeInterval
}

/// NVIDIA NIM 무료 엔드포인트 (OpenAI 호환, 8.1).
public struct NIMClient: Sendable {
    public static let defaultBaseURL = URL(string: "https://integrate.api.nvidia.com/v1")!

    private let apiKey: String
    private let baseURL: URL
    private let session: URLSession

    public init(apiKey: String, baseURL: URL = NIMClient.defaultBaseURL, session: URLSession = .shared) {
        self.apiKey = apiKey
        self.baseURL = baseURL
        self.session = session
    }

    /// 쓸 수 있는 모델 ID 목록 (`GET /v1/models`).
    public func listModels() async throws -> [String] {
        var request = URLRequest(url: baseURL.appendingPathComponent("models"))
        request.timeoutInterval = 20
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        let (data, http) = try await send(request)
        try Self.check(http, data: data, model: "")
        struct List: Decodable { struct Item: Decodable { var id: String }; var data: [Item] }
        do {
            return try JSONDecoder().decode(List.self, from: data).data.map(\.id)
        } catch {
            throw NIMError.invalidResponse(error.localizedDescription)
        }
    }

    public func chat(
        model: String,
        messages: [ChatMessage],
        temperature: Double = 0.2,
        maxTokens: Int = 8_192,
        jsonMode: Bool = true,
        disableThinking: Bool = false,
        timeout: TimeInterval = 300
    ) async throws -> ChatResult {
        struct Body: Encodable {
            struct ResponseFormat: Encodable { var type: String }
            struct TemplateArgs: Encodable { var thinking: Bool; var enable_thinking: Bool }
            var model: String
            var messages: [ChatMessage]
            var temperature: Double
            var max_tokens: Int
            var stream: Bool
            var response_format: ResponseFormat?
            /// 생각 단계 끄기 (지원하는 모델만, 이름은 모델마다 달라서 둘 다 보낸다)
            var chat_template_kwargs: TemplateArgs?
        }
        var request = URLRequest(url: baseURL.appendingPathComponent("chat/completions"))
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(Body(
            model: model, messages: messages, temperature: temperature, max_tokens: maxTokens, stream: false,
            response_format: jsonMode ? .init(type: "json_object") : nil,
            chat_template_kwargs: disableThinking ? .init(thinking: false, enable_thinking: false) : nil
        ))
        let started = Date()
        let (data, http) = try await send(request)
        try Self.check(http, data: data, model: model)

        struct Response: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable { var content: String?; var reasoning_content: String? }
                var message: Message
                var finish_reason: String?
            }
            struct Usage: Decodable { var prompt_tokens: Int?; var completion_tokens: Int? }
            var model: String?
            var choices: [Choice]
            var usage: Usage?
        }
        let response: Response
        do {
            response = try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw NIMError.invalidResponse(error.localizedDescription)
        }
        guard let content = response.choices.first?.message.content, !content.isEmpty else {
            throw NIMError.invalidResponse("빈 응답")
        }
        if response.choices.first?.finish_reason == "length" {
            // max_tokens에 걸려 잘렸다 → JSON이 깨졌을 가능성이 높다
            throw NIMError.invalidResponse("출력이 최대 길이(\(maxTokens)토큰)에서 잘렸어요")
        }
        return ChatResult(
            content: content,
            reasoningCharacters: response.choices.first?.message.reasoning_content?.count ?? 0,
            model: response.model ?? model,
            promptTokens: response.usage?.prompt_tokens,
            completionTokens: response.usage?.completion_tokens,
            latency: Date().timeIntervalSince(started)
        )
    }

    /// 스트리밍(SSE)으로 받는다. 글자가 오고 있으면 끝까지 기다리고, 서버가 멈추면 빨리 포기한다.
    /// - firstTokenTimeout: 첫 글자가 이 시간 안에 안 오면 포기
    /// - idleTimeout: 글자가 오다가 이 시간 동안 멈추면 포기
    /// - totalTimeout: 전체 상한
    public func chatStream(
        model: String,
        messages: [ChatMessage],
        temperature: Double = 0.2,
        maxTokens: Int = 8_192,
        jsonMode: Bool = true,
        disableThinking: Bool = false,
        firstTokenTimeout: TimeInterval = 20,
        idleTimeout: TimeInterval = 30,
        totalTimeout: TimeInterval = 300
    ) async throws -> ChatResult {
        struct Body: Encodable {
            struct ResponseFormat: Encodable { var type: String }
            struct TemplateArgs: Encodable { var thinking: Bool; var enable_thinking: Bool }
            var model: String
            var messages: [ChatMessage]
            var temperature: Double
            var max_tokens: Int
            var stream: Bool
            var response_format: ResponseFormat?
            var chat_template_kwargs: TemplateArgs?
        }
        var request = URLRequest(url: baseURL.appendingPathComponent("chat/completions"))
        request.httpMethod = "POST"
        request.timeoutInterval = totalTimeout + 5
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(Body(
            model: model, messages: messages, temperature: temperature, max_tokens: maxTokens, stream: true,
            response_format: jsonMode ? .init(type: "json_object") : nil,
            chat_template_kwargs: disableThinking ? .init(thinking: false, enable_thinking: false) : nil
        ))

        let started = Date()
        let state = StreamWatch()
        let session = session
        let reader = Task { () throws -> StreamOutcome in
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else { throw NIMError.invalidResponse("HTTP 응답 아님") }
            if !(200..<300).contains(http.statusCode) {
                var data = Data()
                for try await byte in bytes {
                    data.append(byte)
                    if data.count > 64_000 { break }
                }
                try Self.check(http, data: data, model: model)
            }
            var outcome = StreamOutcome()
            for try await line in bytes.lines {
                state.touch()
                guard line.hasPrefix("data:") else { continue }
                let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                if payload == "[DONE]" { break }
                guard let data = payload.data(using: .utf8),
                      let chunk = try? JSONDecoder().decode(StreamChunk.self, from: data) else { continue }
                outcome.model = chunk.model ?? outcome.model
                if let usage = chunk.usage {
                    outcome.promptTokens = usage.prompt_tokens
                    outcome.completionTokens = usage.completion_tokens
                }
                guard let choice = chunk.choices?.first else { continue }
                if let text = choice.delta?.content, !text.isEmpty {
                    outcome.content += text
                    state.gotToken()
                }
                if let reasoning = choice.delta?.reasoning_content, !reasoning.isEmpty {
                    outcome.reasoningCharacters += reasoning.count
                    state.gotToken()
                }
                if let finish = choice.finish_reason { outcome.finishReason = finish }
            }
            return outcome
        }
        let watchdog = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                let snapshot = state.snapshot()
                let now = Date()
                var reason: String?
                if !snapshot.gotToken, now.timeIntervalSince(started) > firstTokenTimeout {
                    reason = "첫 글자가 \(Int(firstTokenTimeout))초 동안 없음"
                } else if snapshot.gotToken, now.timeIntervalSince(snapshot.lastActivity) > idleTimeout {
                    reason = "\(Int(idleTimeout))초 동안 멈춤"
                } else if now.timeIntervalSince(started) > totalTimeout {
                    reason = "전체 \(Int(totalTimeout))초 초과"
                }
                if let reason {
                    state.fail(reason)
                    reader.cancel()
                    return
                }
            }
        }
        defer { watchdog.cancel() }

        let outcome: StreamOutcome
        do {
            outcome = try await reader.value
        } catch {
            if let reason = state.snapshot().failure { throw NIMError.stalled(reason) }
            if let error = error as? NIMError { throw error }
            throw NIMError.network(error.localizedDescription)
        }
        if let reason = state.snapshot().failure { throw NIMError.stalled(reason) }
        guard !outcome.content.isEmpty else { throw NIMError.invalidResponse("빈 응답") }
        if outcome.finishReason == "length" {
            throw NIMError.invalidResponse("출력이 최대 길이(\(maxTokens)토큰)에서 잘렸어요")
        }
        return ChatResult(
            content: outcome.content,
            reasoningCharacters: outcome.reasoningCharacters,
            model: outcome.model ?? model,
            promptTokens: outcome.promptTokens,
            completionTokens: outcome.completionTokens,
            latency: Date().timeIntervalSince(started)
        )
    }

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw NIMError.invalidResponse("HTTP 응답 아님") }
            return (data, http)
        } catch let error as NIMError {
            throw error
        } catch {
            throw NIMError.network(error.localizedDescription)
        }
    }

    static func check(_ http: HTTPURLResponse, data: Data, model: String) throws {
        switch http.statusCode {
        case 200..<300:
            return
        case 401, 403:
            throw NIMError.unauthorized
        case 404:
            throw NIMError.modelNotFound(model)
        case 429:
            let wait = http.value(forHTTPHeaderField: "retry-after").flatMap(Double.init) ?? 20
            throw NIMError.rateLimited(retryAfter: wait)
        case 400, 422:
            throw NIMError.badRequest(errorMessage(from: data))
        default:
            throw NIMError.http(status: http.statusCode, message: errorMessage(from: data))
        }
    }

    static func errorMessage(from data: Data) -> String {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let error = object["error"] as? [String: Any], let message = error["message"] as? String { return message }
            if let message = object["detail"] as? String { return message }
            if let message = object["message"] as? String { return message }
        }
        return String(data: data.prefix(300), encoding: .utf8) ?? ""
    }
}

/// 작업별 모델 고르기 (8.2). 목록에 있는 첫 후보를 쓰고, 없으면 이름으로 쓸 만한 큰 범용 모델을 찾는다.
public enum NIMModelPicker {
    /// 노트 생성·정밀 교정 (L4)
    public static let qualityCandidates = [
        "moonshotai/kimi-k3.1-pro",
        "nvidia/nemotron-3.5-super-vl-120b-a12b",
        "mistralai/mistral-large-4-1t-a52b",
        "google/gemma-4-31b-it",
    ]

    /// 쓸 수 있는 정밀 모델을 선호 순서대로 (막히면 다음 것으로 넘어갈 때 쓴다).
    public static func ranked(from available: [String], candidates: [String] = qualityCandidates) -> [String] {
        let set = Set(available)
        var result = candidates.filter(set.contains)
        if let fallback = pick(from: available.filter { !result.contains($0) }, candidates: []), !result.contains(fallback) {
            result.append(fallback)
        }
        return result
    }

    public static func pick(from available: [String], candidates: [String] = qualityCandidates) -> String? {
        let set = Set(available)
        if let exact = candidates.first(where: set.contains) { return exact }
        // 목록이 바뀌었을 때: 이름으로 큰 범용 채팅 모델을 고른다 (코딩·가드·임베딩·음성 모델 제외).
        let excluded = ["embed", "rerank", "guard", "safety", "coder", "code", "starcoder", "reward", "parakeet", "whisper", "asr", "tts", "translate", "vision-only", "clip", "nemoretriever", "detector", "ocr"]
        let preferred = ["kimi", "deepseek", "qwen3", "llama-4", "llama-3.3-70b", "mistral-large", "nemotron-super", "nemotron-3.5-super", "gemma"]
        let usable = available.filter { id in !excluded.contains { id.lowercased().contains($0) } }
        for hint in preferred {
            if let match = usable.first(where: { $0.lowercased().contains(hint) }) { return match }
        }
        return nil
    }
}

/// 호출 기록 (8.3 `api_usage`의 간단판). 키·내용은 남기지 않는다.
public struct UsageLog: Sendable {
    public let url: URL

    public init(directory: URL) {
        url = directory.appendingPathComponent("usage.jsonl")
    }

    public struct Entry: Codable, Sendable {
        public var at: Date
        public var provider: String
        public var lane: String
        public var model: String
        public var status: String
        public var latencyMs: Int?
        public var promptTokens: Int?
        public var completionTokens: Int?
        public var audioSeconds: Double?
        public var reasoningCharacters: Int?
        public var thinkingDisabled: Bool?
    }

    public func append(_ entry: Entry) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard var line = try? encoder.encode(entry) else { return }
        line.append(0x0A)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let handle = try? FileHandle(forWritingTo: url) {
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: line)
            try? handle.close()
        } else {
            try? line.write(to: url)
        }
    }
}


/// SSE 조각 (`chat.completion.chunk`)
struct StreamChunk: Decodable {
    struct Choice: Decodable {
        struct Delta: Decodable { var content: String?; var reasoning_content: String? }
        var delta: Delta?
        var finish_reason: String?
    }
    struct Usage: Decodable { var prompt_tokens: Int?; var completion_tokens: Int? }
    var model: String?
    var choices: [Choice]?
    var usage: Usage?
}

struct StreamOutcome: Sendable {
    var content = ""
    var reasoningCharacters = 0
    var model: String?
    var finishReason: String?
    var promptTokens: Int?
    var completionTokens: Int?
}

/// 스트리밍 감시 상태 (읽는 쪽과 감시하는 쪽이 같이 쓴다)
final class StreamWatch: @unchecked Sendable {
    struct Snapshot { var gotToken: Bool; var lastActivity: Date; var failure: String? }
    private let lock = NSLock()
    private var value = Snapshot(gotToken: false, lastActivity: .now, failure: nil)

    func touch() { lock.withLock { value.lastActivity = .now } }
    func gotToken() { lock.withLock { value.gotToken = true; value.lastActivity = .now } }
    func fail(_ reason: String) { lock.withLock { if value.failure == nil { value.failure = reason } } }
    func snapshot() -> Snapshot { lock.withLock { value } }
}
