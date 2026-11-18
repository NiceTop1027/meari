import Foundation

/// 근거 하나 (4.4.4). 지금 녹음 줄, 지난 노트 문장, 지난 스크립트 줄.
public struct EvidenceDocument: Sendable, Identifiable, Hashable {
    public enum Source: String, Sendable {
        case currentRecording
        case pastNote
        case pastTranscript
    }

    public var id: String
    public var text: String
    /// "지금 녹음 12:34", "11/18 운영체제 노트" 같은 표시
    public var label: String
    public var source: Source
    public var sessionID: String
    /// 세션 시작 기준 초 (재생용)
    public var time: TimeInterval?
    /// 0...1, 최근일수록 크다 (현재 녹음의 최근 10분 가중치 등)
    public var boost: Double

    public init(id: String, text: String, label: String, source: Source, sessionID: String, time: TimeInterval?, boost: Double = 0) {
        self.id = id
        self.text = text
        self.label = label
        self.source = source
        self.sessionID = sessionID
        self.time = time
        self.boost = boost
    }
}

/// 한글 바이그램 BM25 (9.3 `meari_bigram`의 메모리 버전). 검색 DB(GRDB FTS5)가 붙으면 그쪽으로 옮긴다.
public struct BigramIndex: Sendable {
    private let documents: [EvidenceDocument]
    private let termFrequencies: [[String: Int]]
    private let lengths: [Int]
    private let documentFrequency: [String: Int]
    private let averageLength: Double

    public init(_ documents: [EvidenceDocument]) {
        self.documents = documents
        var tfs: [[String: Int]] = []
        var lengths: [Int] = []
        var df: [String: Int] = [:]
        for document in documents {
            let tokens = Self.tokens(document.text)
            var tf: [String: Int] = [:]
            for token in tokens { tf[token, default: 0] += 1 }
            for token in tf.keys { df[token, default: 0] += 1 }
            tfs.append(tf)
            lengths.append(tokens.count)
        }
        termFrequencies = tfs
        self.lengths = lengths
        documentFrequency = df
        averageLength = lengths.isEmpty ? 1 : Double(lengths.reduce(0, +)) / Double(lengths.count)
    }

    public var count: Int { documents.count }

    public func search(_ query: String, limit: Int = 6) -> [(document: EvidenceDocument, score: Double)] {
        let queryTokens = Set(Self.tokens(Self.stripQuestionWords(query)))
        guard !queryTokens.isEmpty, !documents.isEmpty else { return [] }
        let n = Double(documents.count)
        let k1 = 1.2, b = 0.75
        var scored: [(Int, Double)] = []
        for (i, tf) in termFrequencies.enumerated() {
            var score = 0.0
            for token in queryTokens {
                guard let f = tf[token] else { continue }
                let df = Double(documentFrequency[token] ?? 0)
                let idf = log(1 + (n - df + 0.5) / (df + 0.5))
                let freq = Double(f)
                score += idf * freq * (k1 + 1) / (freq + k1 * (1 - b + b * Double(lengths[i]) / averageLength))
            }
            if score > 0 { scored.append((i, score * (1 + documents[i].boost))) }
        }
        return scored.sorted { $0.1 > $1.1 }.prefix(limit).map { (documents[$0.0], $0.1) }
    }

    /// 글자 바이그램 (공백 무시) + 영문·숫자 단어.
    static func tokens(_ text: String) -> [String] {
        let lowered = text.lowercased()
        var result: [String] = []
        var word = ""
        var hangul: [Character] = []
        func flushHangul() {
            if hangul.count == 1 { result.append(String(hangul)) }
            if hangul.count >= 2 {
                for i in 0..<(hangul.count - 1) { result.append(String(hangul[i...i + 1])) }
            }
            hangul.removeAll()
        }
        func flushWord() {
            if !word.isEmpty { result.append(word) }
            word = ""
        }
        for ch in lowered {
            if let scalar = ch.unicodeScalars.first, (0xAC00...0xD7A3).contains(scalar.value) {
                flushWord()
                hangul.append(ch)
            } else if ch.isLetter || ch.isNumber {
                flushHangul()
                word.append(ch)
            } else {
                flushHangul()
                flushWord()
            }
        }
        flushHangul()
        flushWord()
        return result
    }

    /// 검색어에서 질문 어미·의문사를 뺀다 ("타임 퀀텀을 너무 작게 잡으면 어떻게 될까요?" → 내용어만).
    static func stripQuestionWords(_ text: String) -> String {
        var t = text
        for w in ["어떻게", "무엇", "무슨", "언제", "어디", "누가", "누구", "얼마", "어느", "왜", "뭐", "뭘", "여러분", "그럼", "그러면"] {
            t = t.replacingOccurrences(of: w, with: " ")
        }
        for ending in ["될까요", "할까요", "일까요", "까요", "나요", "가요", "습니까", "ㅂ니까", "죠", "지요", "인가요", "였죠", "었죠"] {
            t = t.replacingOccurrences(of: ending + "?", with: " ").replacingOccurrences(of: ending, with: " ")
        }
        return t
    }
}
