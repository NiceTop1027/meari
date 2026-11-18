import Foundation

/// 녹음 세션 단계 (PLAN 6.4 중 셸이 보여 주는 부분).
public enum RecordingPhase: Equatable, Sendable {
    case idle
    case recording
    case paused
}

/// 일시정지를 빼고 실제로 녹음한 시간을 잰다. 벽시계 기준이라 1초 타이머가 밀려도 표시가 틀어지지 않는다.
public struct RecordingClock: Equatable, Sendable {
    public private(set) var accumulated: TimeInterval = 0
    public private(set) var runningSince: Date?

    public init() {}

    public var isRunning: Bool { runningSince != nil }

    public func elapsed(at now: Date) -> TimeInterval {
        guard let runningSince else { return accumulated }
        return accumulated + max(0, now.timeIntervalSince(runningSince))
    }

    public mutating func start(at now: Date) {
        accumulated = 0
        runningSince = now
    }

    public mutating func pause(at now: Date) {
        guard let runningSince else { return }
        accumulated += max(0, now.timeIntervalSince(runningSince))
        self.runningSince = nil
    }

    public mutating func resume(at now: Date) {
        guard runningSince == nil else { return }
        runningSince = now
    }

    /// 멈추고 최종 길이를 돌려준다.
    @discardableResult
    public mutating func stop(at now: Date) -> TimeInterval {
        pause(at: now)
        let total = accumulated
        accumulated = 0
        return total
    }
}
