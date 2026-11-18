import AVFoundation
import Foundation

public enum CaptureError: Error, CustomStringConvertible, Sendable {
    case noInputDevice
    case coreAudio(String, OSStatus)
    case unsupportedFormat(String)

    public var description: String {
        switch self {
        case .noInputDevice: "입력 장치(마이크)를 찾을 수 없어요."
        case .coreAudio(let step, let status): "오디오 오류(\(step), \(status))"
        case .unsupportedFormat(let detail): "지원하지 않는 오디오 형식: \(detail)"
        }
    }
}

/// 마이크 입력 (7.3). 탭 콜백은 모노로 섞어 링버퍼에 넣기만 한다.
public final class MicCapture: @unchecked Sendable {
    public let ring: AudioRingBuffer
    public let sampleRate: Double
    public let deviceName: String?

    private let engine = AVAudioEngine()
    private let mixer = MonoDownmixer()

    public init(ringSeconds: Double = 10) throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw CaptureError.noInputDevice }
        guard format.commonFormat == .pcmFormatFloat32, !format.isInterleaved else {
            throw CaptureError.unsupportedFormat("\(format)")
        }
        sampleRate = format.sampleRate
        deviceName = AudioDevices.defaultInputName()
        ring = AudioRingBuffer(capacity: Int(format.sampleRate * ringSeconds))
        installTap(format: format)
    }

    private func installTap(format: AVAudioFormat) {
        let ring = ring
        let mixer = mixer
        engine.inputNode.installTap(onBus: 0, bufferSize: 4800, format: format) { buffer, time in
            guard let channels = buffer.floatChannelData else { return }
            mixer.write(
                channels: UnsafePointer(channels),
                channelCount: Int(buffer.format.channelCount),
                frames: Int(buffer.frameLength),
                hostTime: time.isHostTimeValid ? time.hostTime : 0,
                to: ring
            )
        }
    }

    public func start() throws {
        engine.prepare()
        try engine.start()
    }

    /// 장치가 바뀐 뒤 다시 연다. 샘플레이트가 달라졌으면 같은 트랙에 이어 쓸 수 없어서 실패로 알린다.
    func restart() throws {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate == sampleRate, format.channelCount > 0 else {
            throw CaptureError.unsupportedFormat("새 입력 장치 \(Int(format.sampleRate))Hz (기존 \(Int(sampleRate))Hz)")
        }
        installTap(format: format)
        try start()
    }

    public func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    /// 장치 변경 알림 대상 (AVAudioEngineConfigurationChange).
    public var engineObject: AVAudioEngine { engine }
}
