import Foundation

/// 화면에 쓰는 시각·날짜 표기. 시각은 고정폭 숫자로 그린다(5.6).
public enum MeariFormat {
    /// 근거 칩·타이머용: 10:53, 1:02:03
    public static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    /// 목록용 길이: "74분", 1분 미만은 "1분 미만"
    public static func minutes(_ seconds: TimeInterval) -> String {
        let m = Int((seconds / 60).rounded())
        return m < 1 ? "1분 미만" : "\(m)분"
    }

    /// "11월 18일 (수)"
    public static func longDate(_ date: Date, calendar: Calendar = .current) -> String {
        formatter("M월 d일 (E)", calendar: calendar).string(from: date)
    }

    /// "11/18 (수)"
    public static func shortDate(_ date: Date, calendar: Calendar = .current) -> String {
        formatter("M/d (E)", calendar: calendar).string(from: date)
    }

    /// "11/18"
    public static func monthDay(_ date: Date, calendar: Calendar = .current) -> String {
        formatter("M/d", calendar: calendar).string(from: date)
    }

    /// "10:30"
    public static func timeOfDay(_ date: Date, calendar: Calendar = .current) -> String {
        formatter("HH:mm", calendar: calendar).string(from: date)
    }

    private static func formatter(_ format: String, calendar: Calendar) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ko_KR")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = format
        return f
    }
}
