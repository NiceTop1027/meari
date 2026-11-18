import Foundation

/// 노트의 한 항목 (N-04: 문장 끝 근거 칩).
public struct NoteLine: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var text: String
    /// 근거 구간 시작 (세션 시작 기준 초). 첫 번째 인용 줄의 시작 시각.
    public var evidence: TimeInterval?
    /// 공지 종류 같은 짧은 배지 ("과제", "시험" 등)
    public var badge: String?
    /// 보조 내용: 퀴즈 정답, 공지 기한 원문(due_text) 등
    public var detail: String?
    /// 인용한 스크립트 줄 ID (TranscriptSegment.id)
    public var cites: [Int]
    /// 로컬 검증 실패 (인용 없음 · 숫자가 근거에 없음) → 노란 점 "검증 필요"
    public var needsReview: Bool

    public init(
        id: UUID = UUID(),
        text: String,
        evidence: TimeInterval? = nil,
        badge: String? = nil,
        detail: String? = nil,
        cites: [Int] = [],
        needsReview: Bool = false
    ) {
        self.id = id
        self.text = text
        self.evidence = evidence
        self.badge = badge
        self.detail = detail
        self.cites = cites
        self.needsReview = needsReview
    }
}

/// 템플릿 기반 노트 (N-01). 섹션 구성은 템플릿이 정한다.
public struct Note: Hashable, Codable, Sendable {
    public enum Style: String, Codable, Sendable {
        /// 글머리 없는 문단 (요약)
        case paragraph
        /// · 글머리
        case bullets
        /// 주황 점 (시험 포인트)
        case exam
        /// 노란 배지 + 기한 (공지)
        case notices
        /// 질문 + 숨긴 정답 (복습 퀴즈)
        case quiz
        /// □ 할 일
        case checklist
    }

    public struct Section: Hashable, Codable, Sendable, Identifiable {
        public var key: String
        public var title: String
        public var style: Style
        public var items: [NoteLine]

        public var id: String { key }

        public init(key: String, title: String, style: Style, items: [NoteLine]) {
            self.key = key
            self.title = title
            self.style = style
            self.items = items
        }
    }

    public var title: String?
    public var templateID: String
    public var sections: [Section]
    public var tags: [String]
    public var model: String?
    public var generatedAt: Date?
    /// 스크립트가 너무 짧아 만들지 않은 경우 등
    public var skippedReason: String?
    /// 2단계 노트 (N-05): "quick" = 빠른 모델로 먼저 만든 노트, "final" = 정밀 노트. 예전 노트는 nil(정밀로 본다).
    public var stage: String?

    public var isQuick: Bool { stage == Note.quickStage }
    public static let quickStage = "quick"
    public static let finalStage = "final"

    public init(
        title: String? = nil,
        templateID: String,
        sections: [Section],
        tags: [String] = [],
        model: String? = nil,
        generatedAt: Date? = nil,
        skippedReason: String? = nil
    ) {
        self.title = title
        self.templateID = templateID
        self.sections = sections
        self.tags = tags
        self.model = model
        self.generatedAt = generatedAt
        self.skippedReason = skippedReason
    }

    public func section(_ key: String) -> Section? {
        sections.first { $0.key == key }
    }

    public func items(_ key: String) -> [NoteLine] {
        section(key)?.items ?? []
    }

    public var isEmpty: Bool {
        sections.allSatisfy { $0.items.isEmpty }
    }

    public var allLines: [NoteLine] {
        sections.flatMap(\.items)
    }

    public var reviewCount: Int {
        allLines.filter(\.needsReview).count
    }
}

/// 섹션 키 (사이드바 모음·검색에서 쓴다).
public enum NoteKey {
    public static let summary = "summary"
    public static let examPoints = "exam_points"
    public static let questions = "professor_questions"
    public static let openQuestions = "open_questions"
    public static let notices = "notices"
    public static let actions = "actions"
}
