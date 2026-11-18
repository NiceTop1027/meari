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

        let week7Note = LectureNote(
            summary: [
                NoteLine(text: "CPU 스케줄링의 목표를 정리하고 FCFS, SJF, 라운드 로빈을 비교했다.", evidence: 60),
            ],
            examPoints: [
                NoteLine(text: "타임 퀀텀이 너무 작으면 문맥 교환이 잦아져 처리량이 떨어진다", evidence: 23 * 60),
                NoteLine(text: "SJF는 평균 대기 시간이 최소지만 기아가 생길 수 있다", evidence: 14 * 60),
            ],
            concepts: [
                NoteLine(text: "선점 / 비선점 스케줄링", evidence: 6 * 60),
                NoteLine(text: "라운드 로빈과 타임 퀀텀", evidence: 17 * 60),
                NoteLine(text: "문맥 교환 오버헤드", evidence: 21 * 60),
            ],
            notices: [
                NoteLine(text: "과제 2 · 다음 주 금요일(11/27)까지 제출", evidence: 24 * 60, badge: "과제"),
            ],
            questions: [
                NoteLine(text: "타임 퀀텀을 너무 작게 잡으면 어떻게 될까요? (교수 질문)", evidence: 22 * 60),
            ]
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
