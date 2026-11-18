import Foundation
import MeariKit
import Observation

/// 과목·강의 목록. 지금은 메모리에만 있고, GRDB 스키마 v1이 붙으면 DB를 읽는 저장소로 바뀐다.
@Observable
final class LibraryStore {
    private(set) var courses: [Course]
    private(set) var lectures: [Lecture]

    init(courses: [Course] = [], lectures: [Lecture] = []) {
        self.courses = courses
        self.lectures = lectures
    }

    func course(id: Course.ID?) -> Course? {
        guard let id else { return nil }
        return courses.first { $0.id == id }
    }

    func lecture(id: Lecture.ID?) -> Lecture? {
        guard let id else { return nil }
        return lectures.first { $0.id == id }
    }

    /// 최근 순.
    var recentLectures: [Lecture] {
        lectures.sorted { $0.startedAt > $1.startedAt }
    }

    func lectures(in courseID: Course.ID) -> [Lecture] {
        recentLectures.filter { $0.courseID == courseID }
    }

    func lectureCount(in courseID: Course.ID) -> Int {
        lectures.lazy.filter { $0.courseID == courseID }.count
    }

    /// 녹음 시작 때 붙이는 임시 제목. 과목·주차 자동 이름(S-03)은 시간표가 생기면 여기서 정한다.
    func suggestedTitle(for mode: RecordingMode, at date: Date) -> String {
        "\(MeariFormat.longDate(date)) \(mode.title)"
    }
}
