import CoreAudio
import Foundation
import Synchronization

/// 단일 생산자·단일 소비자 링버퍼 (PLAN 6.3).
/// 생산자(오디오 콜백)는 메모리 할당·락 없이 복사만 하고, 소비자가 50ms마다 비운다.
public final class AudioRingBuffer: @unchecked Sendable {
    private let storage: UnsafeMutablePointer<Float>
    public let capacity: Int
    /// 지금까지 쓴/읽은 총 프레임 수 (단조 증가). 차이가 버퍼에 남은 양이다.
    private let written = Atomic<Int>(0)
    private let consumed = Atomic<Int>(0)
    private let droppedCount = Atomic<Int>(0)
    /// 첫 버퍼의 호스트 시각 (트랙 시작 정렬용, 7.6). 0이면 아직 없음.
    private let firstHostTimeValue = Atomic<UInt64>(0)

    public init(capacity: Int) {
        precondition(capacity > 0)
        self.capacity = capacity
        storage = .allocate(capacity: capacity)
        storage.initialize(repeating: 0, count: capacity)
    }

    deinit {
        storage.deallocate()
    }

    // MARK: 생산자

    public func write(_ source: UnsafePointer<Float>, count: Int, hostTime: UInt64 = 0) {
        guard count > 0 else { return }
        if hostTime != 0 {
            _ = firstHostTimeValue.compareExchange(expected: 0, desired: hostTime, ordering: .relaxed)
        }
        let w = written.load(ordering: .relaxed)
        let r = consumed.load(ordering: .acquiring)
        let free = capacity - (w - r)
        let n = min(count, free)
        if n < count {
            droppedCount.add(count - n, ordering: .relaxed)
        }
        guard n > 0 else { return }
        let start = w % capacity
        let first = min(n, capacity - start)
        (storage + start).update(from: source, count: first)
        if n > first {
            storage.update(from: source + first, count: n - first)
        }
        written.store(w + n, ordering: .releasing)
    }

    // MARK: 소비자

    /// 최대 `maxCount` 프레임을 꺼낸다. 꺼낸 수를 돌려준다.
    public func read(into destination: UnsafeMutablePointer<Float>, maxCount: Int) -> Int {
        let r = consumed.load(ordering: .relaxed)
        let w = written.load(ordering: .acquiring)
        let n = min(maxCount, w - r)
        guard n > 0 else { return 0 }
        let start = r % capacity
        let first = min(n, capacity - start)
        destination.update(from: storage + start, count: first)
        if n > first {
            (destination + first).update(from: storage, count: n - first)
        }
        consumed.store(r + n, ordering: .releasing)
        return n
    }

    public var availableFrames: Int {
        written.load(ordering: .acquiring) - consumed.load(ordering: .relaxed)
    }

    /// 소비자가 늦어서 버린 프레임 수 (manifest에 기록한다).
    public var droppedFrames: Int { droppedCount.load(ordering: .relaxed) }

    public var firstHostTime: UInt64? {
        let value = firstHostTimeValue.load(ordering: .relaxed)
        return value == 0 ? nil : value
    }
}

/// 여러 채널 버퍼를 모노로 섞어 링버퍼에 넣는다. 섞을 자리는 미리 잡아 둔다(콜백에서 할당 금지).
final class MonoDownmixer: @unchecked Sendable {
    private let scratch: UnsafeMutablePointer<Float>
    private let scratchCapacity: Int

    init(maxFrames: Int = 16_384) {
        scratchCapacity = maxFrames
        scratch = .allocate(capacity: maxFrames)
        scratch.initialize(repeating: 0, count: maxFrames)
    }

    deinit {
        scratch.deallocate()
    }

    /// 비인터리브 채널 포인터 배열 (AVAudioPCMBuffer.floatChannelData).
    func write(channels: UnsafePointer<UnsafeMutablePointer<Float>>, channelCount: Int, frames: Int, hostTime: UInt64, to ring: AudioRingBuffer) {
        guard channelCount > 0, frames > 0 else { return }
        if channelCount == 1 {
            ring.write(channels[0], count: frames, hostTime: hostTime)
            return
        }
        var offset = 0
        while offset < frames {
            let n = min(scratchCapacity, frames - offset)
            let gain = 1 / Float(channelCount)
            for i in 0..<n {
                var sum: Float = 0
                for c in 0..<channelCount { sum += channels[c][offset + i] }
                scratch[i] = sum * gain
            }
            ring.write(scratch, count: n, hostTime: offset == 0 ? hostTime : 0)
            offset += n
        }
    }

    /// Core Audio IOProc의 AudioBufferList (인터리브·비인터리브 모두).
    func write(bufferList: UnsafePointer<AudioBufferList>, hostTime: UInt64, to ring: AudioRingBuffer) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: bufferList))
        guard let firstBuffer = buffers.first, let firstData = firstBuffer.mData else { return }
        let interleavedChannels = Int(firstBuffer.mNumberChannels)
        if buffers.count == 1 {
            let channels = max(1, interleavedChannels)
            let frames = Int(firstBuffer.mDataByteSize) / (MemoryLayout<Float>.size * channels)
            let samples = firstData.assumingMemoryBound(to: Float.self)
            if channels == 1 {
                ring.write(samples, count: frames, hostTime: hostTime)
                return
            }
            var offset = 0
            let gain = 1 / Float(channels)
            while offset < frames {
                let n = min(scratchCapacity, frames - offset)
                for i in 0..<n {
                    var sum: Float = 0
                    let base = (offset + i) * channels
                    for c in 0..<channels { sum += samples[base + c] }
                    scratch[i] = sum * gain
                }
                ring.write(scratch, count: n, hostTime: offset == 0 ? hostTime : 0)
                offset += n
            }
            return
        }
        // 비인터리브: 버퍼마다 한 채널
        let channelCount = buffers.count
        let frames = Int(firstBuffer.mDataByteSize) / MemoryLayout<Float>.size
        var offset = 0
        let gain = 1 / Float(channelCount)
        while offset < frames {
            let n = min(scratchCapacity, frames - offset)
            for i in 0..<n {
                var sum: Float = 0
                for c in 0..<channelCount {
                    if let data = buffers[c].mData {
                        sum += data.assumingMemoryBound(to: Float.self)[offset + i]
                    }
                }
                scratch[i] = sum * gain
            }
            ring.write(scratch, count: n, hostTime: offset == 0 ? hostTime : 0)
            offset += n
        }
    }
}
