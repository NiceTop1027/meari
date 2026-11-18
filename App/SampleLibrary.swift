import Foundation
import MeariKit

extension LibraryStore {
    /// 앱 시작 때 쓸 저장소. 실제 데이터는 GRDB가 붙으면 DB에서 읽는다.
    static func makeInitial() -> LibraryStore {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "MeariSampleData") {
            return .designSample()
        }
        #endif
        return LibraryStore(sessionStore: .app)
    }
}

#if DEBUG
extension LibraryStore {
    /// 화면 확인 전용 표본. 시안 E(canon.html)의 예시 내용을 그대로 옮겼다. 실제 수업 기록이 아니다.
    /// Debug 빌드에서 `-MeariSampleData YES`로 실행할 때만 쓴다.
    static func designSample() -> LibraryStore {
        let os = Course(name: "운영체제")
        let courses = [os, Course(name: "자료구조"), Course(name: "선형대수"), Course(name: "경제학원론")]

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        func day(_ month: Int, _ day: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: 10, minute: 30))!
        }

        func line(_ text: String, _ minute: Double, badge: String? = nil, detail: String? = nil) -> NoteLine {
            NoteLine(text: text, evidence: minute * 60, badge: badge, detail: detail, cites: [0])
        }
        let week7Note = Note(
            title: "프로세스 스케줄링",
            templateID: NoteTemplate.lecture.id,
            sections: [
                .init(key: "summary", title: "요약", style: .paragraph, items: [
                    line("CPU 스케줄링의 목표를 정리하고 FCFS, SJF, 라운드 로빈을 비교했다.", 1),
                ]),
                .init(key: "concepts", title: "핵심 개념", style: .bullets, items: [
                    line("선점 / 비선점 스케줄링", 6),
                    line("라운드 로빈과 타임 퀀텀", 17),
                    line("문맥 교환 오버헤드", 21),
                ]),
                .init(key: "exam_points", title: "시험 포인트", style: .exam, items: [
                    line("타임 퀀텀이 너무 작으면 문맥 교환이 잦아져 처리량이 떨어진다", 23),
                    line("SJF는 평균 대기 시간이 최소지만 기아가 생길 수 있다", 14),
                ]),
                .init(key: "professor_questions", title: "교수 질문", style: .bullets, items: [
                    line("타임 퀀텀을 너무 작게 잡으면 어떻게 될까요?", 22, detail: "문맥 교환이 잦아져서 오히려 처리량이 떨어진다"),
                ]),
                .init(key: "notices", title: "공지", style: .notices, items: [
                    line("과제 2 제출", 24, badge: "과제", detail: "다음 주 금요일(11/27)"),
                ]),
                .init(key: "quiz", title: "복습 퀴즈", style: .quiz, items: [
                    line("SJF의 단점은?", 14, detail: "긴 작업이 계속 밀리는 기아가 생길 수 있다"),
                ]),
            ],
            tags: ["운영체제", "스케줄링"]
        )

        let lectures = [
            Lecture(courseID: os.id, week: 7, topic: "프로세스 스케줄링", startedAt: day(11, 18), duration: 74 * 60,
                    location: "공학관 301", note: week7Note, markers: [14 * 60, 23 * 60]),
            Lecture(courseID: os.id, week: 6, topic: "스레드와 동기화", startedAt: day(11, 11), duration: 74 * 60, location: "공학관 301"),
            Lecture(courseID: os.id, week: 5, topic: "프로세스 개념", startedAt: day(11, 4), duration: 71 * 60, location: "공학관 301"),
            Lecture(courseID: os.id, week: 4, topic: "시스템 콜", startedAt: day(10, 28), duration: 75 * 60, location: "공학관 301"),
            Lecture(courseID: os.id, week: 3, topic: "운영체제 구조", startedAt: day(10, 21), duration: 68 * 60, location: "공학관 301"),
        ]
        return LibraryStore(courses: courses, lectures: lectures, sessionStore: .app)
    }
}
#endif

extension SessionStore {
    /// 앱이 쓰는 세션 폴더. Debug에서는 `-MeariDataRoot <폴더>`로 바꿔 테스트가 실제 기록과 섞이지 않게 한다.
    static var app: SessionStore {
        #if DEBUG
        if let path = UserDefaults.standard.string(forKey: "MeariDataRoot") {
            return SessionStore(root: URL(fileURLWithPath: path, isDirectory: true))
        }
        #endif
        return SessionStore()
    }
}

#if DEBUG
extension AppModel {
    /// 스냅샷 확인용 자막·질문 카드 (시안 E 예시 문구, 실제 기록 아님)
    func debugFillLiveSample() {
        func seg(_ id: Int, _ start: Double, _ text: String) -> TranscriptSegment {
            TranscriptSegment(id: id, track: "me", start: start, end: start + 3, text: text, words: [], avgLogprob: -0.2, noSpeechProb: 0.01)
        }
        liveSegments = [
            seg(0, 1260, "그래서 퀀텀을 작게 하면 응답성은 좋아지는데…"),
            seg(1, 1320, "타임 퀀텀을 너무 작게 잡으면 어떻게 될까요?"),
            seg(2, 1380, "이 부분은 중간고사에 꼭 나옵니다."),
        ]
        var card = QuestionCard(id: "sample", askedAt: 1320, track: "me", question: "타임 퀀텀을 너무 작게 잡으면 어떻게 될까요?", score: 0.85, addressedToMe: false)
        card.state = .answered
        card.kind = "hint"
        card.say = "문맥 교환이 잦아져서 오히려 처리량이 떨어집니다."
        card.points = ["퀀텀이 너무 크면 FCFS와 비슷해진다"]
        card.sources = [.init(tag: "C1", label: "지금 녹음 10:41", text: "문맥 교환 오버헤드", sessionID: "", time: 660, isCurrentRecording: true)]
        card.confidence = "high"
        questionCards = [card]
    }
}
#endif
