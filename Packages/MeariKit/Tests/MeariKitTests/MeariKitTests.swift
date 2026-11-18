import Foundation
import Testing
@testable import MeariKit

@Suite("RecordingClock")
struct RecordingClockTests {
    let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000)

    @Test func elapsedExcludesPausedTime() {
        var clock = RecordingClock()
        clock.start(at: t0)
        clock.pause(at: t0 + 60)
        #expect(clock.elapsed(at: t0 + 600) == 60)
        clock.resume(at: t0 + 600)
        #expect(clock.elapsed(at: t0 + 630) == 90)
    }

    @Test func stopReturnsTotalAndResets() {
        var clock = RecordingClock()
        clock.start(at: t0)
        let total = clock.stop(at: t0 + 125)
        #expect(total == 125)
        #expect(clock.elapsed(at: t0 + 500) == 0)
        #expect(!clock.isRunning)
    }

    @Test func doubleResumeKeepsOriginalStart() {
        var clock = RecordingClock()
        clock.start(at: t0)
        clock.resume(at: t0 + 30)
        #expect(clock.elapsed(at: t0 + 40) == 40)
    }
}

@Suite("MeariFormat")
struct FormatTests {
    @Test func clock() {
        #expect(MeariFormat.clock(0) == "00:00")
        #expect(MeariFormat.clock(653.9) == "10:53")
        #expect(MeariFormat.clock(3723) == "1:02:03")
        #expect(MeariFormat.clock(-5) == "00:00")
    }

    @Test func minutes() {
        #expect(MeariFormat.minutes(74 * 60) == "74분")
        #expect(MeariFormat.minutes(20) == "1분 미만")
    }

    @Test func koreanDates() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        let date = calendar.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 10, minute: 30))!
        #expect(MeariFormat.longDate(date, calendar: calendar) == "11월 18일 (수)")
        #expect(MeariFormat.shortDate(date, calendar: calendar) == "11/18 (수)")
        #expect(MeariFormat.timeOfDay(date, calendar: calendar) == "10:30")
    }

    @Test func lectureTitleUsesWeek() {
        let lecture = Lecture(week: 7, topic: "프로세스 스케줄링", startedAt: .now, duration: 0)
        #expect(lecture.displayTitle == "7주차 · 프로세스 스케줄링")
        let memo = Lecture(topic: "음성 메모", startedAt: .now, duration: 0)
        #expect(memo.displayTitle == "음성 메모")
    }
}
