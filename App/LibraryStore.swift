import Foundation
import MeariKit
import Observation

/// 과목·강의 목록. 녹음 세션은 디스크(`Sessions/`)에서 읽는다. 검색 색인(GRDB FTS)은 다음 단계에서 붙인다.
@Observable
final class LibraryStore {
    private(set) var courses: [Course]
    private(set) var lectures: [Lecture]
    /// Debug 표본 (실제 기록 아님)
    private let fixtureLectures: [Lecture]
    private let sessionStore: SessionStore?
    /// 세션별 진행 상황 문구 ("전사 중 12/40")
    private var details: [Lecture.ID: String] = [:]
    /// 키가 없어서 멈춘 세션 (전사는 Groq, 노트는 NIM)
    private var waiting: [Lecture.ID: KeychainStore.Account] = [:]

    init(courses: [Course] = [], lectures: [Lecture] = [], sessionStore: SessionStore? = nil) {
        self.courses = courses
        fixtureLectures = lectures
        self.lectures = lectures
        self.sessionStore = sessionStore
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

    /// 처리 중이거나 키를 기다리는 강의 (패널 "처리 중" 줄).
    var pendingLectures: [Lecture] {
        recentLectures.filter { $0.status == .processing || $0.status == .waitingForKey || $0.status == .failed }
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

    // MARK: - 세션

    func reloadSessions() {
        guard let sessionStore else { return }
        let sessionLectures = sessionStore.allManifests().map { manifest in
            Lecture(
                manifest: manifest,
                transcript: manifest.state == .transcribed ? sessionStore.loadTranscript(id: manifest.id) : nil,
                note: manifest.state == .transcribed ? sessionStore.loadNote(id: manifest.id) : nil,
                store: sessionStore,
                detail: details[manifest.id],
                waitingFor: waiting[manifest.id]
            )
        }
        lectures = fixtureLectures + sessionLectures
    }

    func setDetail(_ detail: String?, for id: Lecture.ID) {
        details[id] = detail
        if let index = lectures.firstIndex(where: { $0.id == id }) {
            lectures[index].statusDetail = detail
        }
    }

    func setWaiting(_ account: KeychainStore.Account?, for id: Lecture.ID) {
        waiting[id] = account
    }
}

private extension Lecture {
    init(manifest: SessionManifest, transcript: Transcript?, note: Note?, store: SessionStore, detail: String?, waitingFor: KeychainStore.Account?) {
        var status: LectureStatus
        var statusDetail = detail
        switch manifest.state {
        case .recording: status = .recording
        case .stopped, .transcribing: status = .processing
        case .finalized: status = .processing
        case .transcribed: status = note == nil ? .processing : .ready
        case .failed: status = .failed
        }
        if let waitingFor {
            status = .waitingForKey
            statusDetail = waitingFor == .groq ? "Groq 키를 넣으면 전사해요" : "NIM 키를 넣으면 노트를 만들어요"
        } else if manifest.state == .failed {
            statusDetail = manifest.lastError
        } else if status == .processing, statusDetail == nil, let error = manifest.lastError {
            // 지난 시도가 실패하고 지금은 돌고 있지 않음
            status = .failed
            statusDetail = error
        }
        if status == .ready, let transcript, transcript.failedClips > 0 {
            statusDetail = "조각 \(transcript.failedClips)개 전사 못 함 · 다음 실행 때 다시 시도"
        }
        self.init(
            id: manifest.id,
            topic: manifest.title,
            startedAt: manifest.startedAt,
            duration: manifest.duration,
            mode: manifest.mode,
            status: status,
            note: note,
            transcript: transcript?.segments ?? [],
            audio: manifest.tracks.compactMap { track in
                track.audioFile.map { LectureAudio(track: track.name, url: store.url($0, in: manifest.id), startOffset: track.startOffset) }
            },
            statusDetail: statusDetail
        )
    }
}
