import Foundation

/// 노트 템플릿 (부록 A). 지금은 코드에 두고, 편집기(N-03)가 생기면 YAML로 옮긴다.
public struct NoteTemplate: Sendable, Identifiable {
    public struct SectionSpec: Sendable {
        public var key: String
        public var title: String
        public var style: Note.Style
        public var instruction: String

        public init(_ key: String, _ title: String, _ style: Note.Style, _ instruction: String) {
            self.key = key
            self.title = title
            self.style = style
            self.instruction = instruction
        }
    }

    public var id: String
    public var name: String
    public var sections: [SectionSpec]
    /// 템플릿 공통 규칙에 더할 내용
    public var extraRules: [String]

    public static func forMode(_ mode: RecordingMode) -> NoteTemplate {
        switch mode {
        case .lecture: .lecture
        case .meeting, .inPerson: .meeting
        case .memo: .memo
        }
    }

    /// 강의 노트 (S-05)
    public static let lecture = NoteTemplate(
        id: "lecture-v1",
        name: "강의 노트",
        sections: [
            .init("summary", "요약", .paragraph, "강의 전체를 3~6문장으로. 무엇을 배웠는지 흐름대로."),
            .init("concepts", "핵심 개념", .bullets, "\"개념 — 한 줄 정의\" 형식. 교수가 설명한 정의를 우선. 최대 15개."),
            .init("examples", "예시", .bullets, "교수가 든 예시·비유·사례. 최대 8개."),
            .init("formulas", "공식", .bullets, "수식이나 계산 규칙만 (예: \"평균 대기 시간 = 대기 시간 합 ÷ 프로세스 수\"). 개념 설명은 넣지 않는다. 없으면 빈 배열."),
            .init("exam_points", "시험 포인트", .exam, "\"시험에 나와요\", \"중요해요\", \"꼭 외우세요\"처럼 교수가 강조한 것. 강조 표현이 없으면 빈 배열. 최대 12개."),
            .init("professor_questions", "교수 질문", .bullets, "교수가 학생들에게 던진 질문. 답이 나왔으면 detail에 답. 최대 8개."),
            .init("notices", "공지", .notices, "과제·시험·휴강·보강·준비물 공지. kind에 종류, due_text에 기한 원문 표현(예: \"다음 주 금요일\")."),
            .init("quiz", "복습 퀴즈", .quiz, "강의 내용으로 복습 문제 5개. text는 질문, answer는 정답. 내용이 짧으면 줄인다."),
            .init("unknown_terms", "모르는 용어", .bullets, "설명 없이 지나간 전문 용어. 다음에 찾아볼 것. 최대 8개."),
        ],
        extraRules: ["녹음은 대학 강의다. 말하는 사람은 대부분 교수다."]
    )

    /// 일반 회의록 (A.1)
    public static let meeting = NoteTemplate(
        id: "meeting-v1",
        name: "일반 회의록",
        sections: [
            .init("summary", "요약", .paragraph, "회의 결론을 2~3문장으로."),
            .init("discussion", "주요 논의", .bullets, "주제별 논의 요지와 결론. 3~7개."),
            .init("decisions", "결정 사항", .bullets, "확정된 것만. 무엇을, 왜, 조건."),
            .init("actions", "할 일", .checklist, "할 일. detail에 담당(나/이름/미정)과 기한 원문."),
            .init("open_questions", "미해결 질문", .bullets, "답이 나오지 않은 질문."),
            .init("numbers", "수치", .bullets, "예산·일정·지표 등 숫자가 나온 항목. \"항목: 값 단위 (말한 사람)\" 형식."),
        ],
        extraRules: ["스크립트의 \"나\"는 이 앱의 사용자, \"상대\"는 화상회의 상대다."]
    )

    /// 음성 메모 (A.2)
    public static let memo = NoteTemplate(
        id: "memo-v1",
        name: "음성 메모",
        sections: [
            .init("summary", "요약", .paragraph, "한두 문장."),
            .init("ideas", "아이디어", .bullets, "떠올린 아이디어."),
            .init("actions", "할 일", .checklist, "해야 할 일. detail에 기한 원문."),
            .init("thoughts", "생각", .bullets, "일기·생각."),
        ],
        extraRules: ["녹음은 혼잣말 메모다."]
    )
}
