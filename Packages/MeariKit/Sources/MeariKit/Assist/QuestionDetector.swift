import Foundation

/// 질문 감지 단계 A: 규칙 점수 (4.4.2, 부록 B). Mac에서 계산하고 모델이 없다.
/// 억양(F0) 신호는 아직 넣지 않았다 → 물음표·어미·의문사·요청형·호명으로만 판단한다.
public enum QuestionDetector {
    public struct Score: Sendable, Equatable {
        public var value: Double
        public var sentence: String
        public var addressedToMe: Bool
        public var reasons: [String]

        public var isCandidate: Bool { value >= QuestionDetector.candidateThreshold }
    }

    public static let candidateThreshold = 0.45

    static let formalEndings = ["ㅂ니까", "습니까", "십니까", "나요", "가요", "까요", "을까요", "실래요", "시겠어요", "시겠습니까", "을래요", "ㄹ래요", "는지요", "은지요", "던가요", "냐고요"]
    static let politeEndings = ["죠", "지요", "래요", "대요", "고요"]
    static let casualEndings = ["니", "냐", "나", "까", "을까", "래", "거야", "건데"]
    static let whWords = ["뭐", "무엇", "뭘", "무슨", "어떤", "어떻게", "어때", "어디", "언제", "왜", "누가", "누구", "몇", "얼마", "어느", "어째서"]
    static let requestPatterns = ["주실 수 있", "해 주시겠", "해주시겠", "가능할까", "가능하세요", "괜찮을까", "괜찮으세요", "어떠세요", "생각하세요", "의견", "알려 주", "알려주", "말씀해 주", "말씀해주", "설명해 주", "설명해주", "확인해 주", "확인해주", "공유해 주", "공유해주"]
    static let nonQuestionPatterns = ["왜냐하면", "왜냐면", "뭐랄까", "어떻게 보면", "누가 알겠", "뭐 어쨌든", "어떻게든", "언제든", "뭐든지", "어디든"]
    static let englishPatterns = ["what", "how", "why", "when", "where", "who", "which", "could you", "can you", "would you", "do you", "did you", "is it", "are we", "should we"]

    /// 한 줄(여러 문장일 수 있음)에서 가장 질문다운 문장의 점수.
    public static func score(_ text: String, myNames: [String] = []) -> Score {
        let sentences = splitSentences(text)
        var best = Score(value: 0, sentence: text, addressedToMe: false, reasons: [])
        for sentence in sentences {
            let s = scoreSentence(sentence, myNames: myNames)
            if s.value > best.value { best = s }
        }
        return best
    }

    static func scoreSentence(_ sentence: String, myNames: [String]) -> Score {
        let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        let core = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "?？.!~… ").union(.whitespaces))
        let lower = trimmed.lowercased()
        var value = 0.0
        var reasons: [String] = []

        if trimmed.hasSuffix("?") || trimmed.hasSuffix("？") {
            value += 0.35; reasons.append("물음표")
        }
        if formalEndings.contains(where: { core.hasSuffix($0) }) || politeEndings.contains(where: { core.hasSuffix($0) }) {
            value += 0.30; reasons.append("의문형 어미")
        } else if casualEndings.contains(where: { core.hasSuffix($0) }) {
            value += 0.15; reasons.append("반말 어미")
        }
        if whWords.contains(where: { containsWord(trimmed, $0) }) {
            value += 0.20; reasons.append("의문사")
        }
        if requestPatterns.contains(where: { trimmed.contains($0) }) {
            value += 0.25; reasons.append("요청")
        }
        if englishPatterns.contains(where: { lower.hasPrefix($0) || lower.contains(" \($0) ") }) {
            value += 0.20; reasons.append("영어 의문")
        }
        var addressed = false
        for name in myNames where !name.isEmpty && trimmed.contains(name) {
            value += 0.30; reasons.append("호명"); addressed = true
            break
        }
        if nonQuestionPatterns.contains(where: { trimmed.contains($0) }) {
            value -= 0.40; reasons.append("비의문 패턴")
        }
        if syllableCount(core) < 4 {
            value -= 0.30; reasons.append("너무 짧음")
        }
        return Score(value: max(0, min(1, value)), sentence: trimmed, addressedToMe: addressed, reasons: reasons)
    }

    static func splitSentences(_ text: String) -> [String] {
        var sentences: [String] = []
        var current = ""
        for ch in text {
            current.append(ch)
            if ch == "?" || ch == "？" || ch == "." || ch == "!" {
                sentences.append(current)
                current = ""
            }
        }
        if !current.trimmingCharacters(in: .whitespaces).isEmpty { sentences.append(current) }
        return sentences.isEmpty ? [text] : sentences
    }

    static func containsWord(_ text: String, _ word: String) -> Bool {
        // "왜냐하면"의 "왜"처럼 다른 단어 일부는 비의문 패턴이 걸러 준다
        text.contains(word)
    }

    static func syllableCount(_ text: String) -> Int {
        text.unicodeScalars.filter { (0xAC00...0xD7A3).contains($0.value) || CharacterSet.alphanumerics.contains($0) }.count
    }
}
