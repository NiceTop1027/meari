import AVFoundation
import Foundation

/// 오디오 파일 변환·읽기 도구 (7.4 포맷).
public enum AudioTranscoder {
    /// AAC-LC 모노 보관 설정. 44.1kHz 이상은 64kbps, 그 아래는 인코더 기본값.
    static func aacSettings(sampleRate: Double) -> [String: Any] {
        var settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
        ]
        if sampleRate >= 44_100 { settings[AVEncoderBitRateKey] = 64_000 }
        return settings
    }

    static func monoFormat(_ sampleRate: Double) -> AVAudioFormat {
        AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
    }

    /// 같은 샘플레이트의 모노 파일들(청크)을 이어서 m4a 하나로 만든다. 읽은 프레임 수를 돌려준다.
    static func concatenateToAAC(_ inputs: [URL], destination: URL) throws -> (frames: Int64, sampleRate: Double) {
        guard let firstURL = inputs.first else { throw CaptureError.unsupportedFormat("청크 없음") }
        let first = try AVAudioFile(forReading: firstURL, commonFormat: .pcmFormatFloat32, interleaved: false)
        let sampleRate = first.processingFormat.sampleRate
        try? FileManager.default.removeItem(at: destination)
        let output = try AVAudioFile(
            forWriting: destination,
            settings: aacSettings(sampleRate: sampleRate),
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
        guard let buffer = AVAudioPCMBuffer(pcmFormat: monoFormat(sampleRate), frameCapacity: 32_768) else {
            throw CaptureError.unsupportedFormat("버퍼")
        }
        var total: Int64 = 0
        for url in inputs {
            let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
            guard file.processingFormat.channelCount == 1, file.processingFormat.sampleRate == sampleRate else {
                throw CaptureError.unsupportedFormat("청크 형식이 달라요: \(url.lastPathComponent)")
            }
            while file.framePosition < file.length {
                try file.read(into: buffer)
                if buffer.frameLength == 0 { break }
                try output.write(from: buffer)
                total += Int64(buffer.frameLength)
            }
        }
        output.close()
        return (total, sampleRate)
    }

    /// 아무 오디오 파일이나 모노 m4a로 (가져오기, C-05). 48kHz 넘는 파일은 아직 지원하지 않는다.
    static func convertToMonoAAC(source: URL, destination: URL) throws -> (frames: Int64, sampleRate: Double) {
        let input = try AVAudioFile(forReading: source, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = input.processingFormat
        let sampleRate = format.sampleRate
        guard sampleRate <= 48_000 else {
            throw CaptureError.unsupportedFormat("\(Int(sampleRate))Hz 파일은 아직 가져올 수 없어요")
        }
        try? FileManager.default.removeItem(at: destination)
        let output = try AVAudioFile(
            forWriting: destination,
            settings: aacSettings(sampleRate: sampleRate),
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
        let capacity: AVAudioFrameCount = 32_768
        guard let readBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity),
              let mono = AVAudioPCMBuffer(pcmFormat: monoFormat(sampleRate), frameCapacity: capacity) else {
            throw CaptureError.unsupportedFormat("버퍼")
        }
        var total: Int64 = 0
        while input.framePosition < input.length {
            try input.read(into: readBuffer)
            let frames = Int(readBuffer.frameLength)
            if frames == 0 { break }
            downmix(readBuffer, into: mono)
            try output.write(from: mono)
            total += Int64(frames)
        }
        output.close()
        return (total, sampleRate)
    }

    static func downmix(_ source: AVAudioPCMBuffer, into mono: AVAudioPCMBuffer) {
        let frames = Int(source.frameLength)
        let channels = Int(source.format.channelCount)
        guard let src = source.floatChannelData, let dst = mono.floatChannelData else { return }
        if channels == 1 {
            dst[0].update(from: src[0], count: frames)
        } else {
            let gain = 1 / Float(channels)
            for i in 0..<frames {
                var sum: Float = 0
                for c in 0..<channels { sum += src[c][i] }
                dst[0][i] = sum * gain
            }
        }
        mono.frameLength = AVAudioFrameCount(frames)
    }

    // MARK: - 전사용

    /// 30ms 프레임별 에너지(dBFS). VAD 입력 (7.7, 모델 없음).
    public static func frameEnergies(of url: URL, frameSeconds: Double = 0.03) throws -> (energies: [Float], sampleRate: Double) {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let sampleRate = file.processingFormat.sampleRate
        let frameLength = max(1, Int(sampleRate * frameSeconds))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(frameLength * 100)) else {
            throw CaptureError.unsupportedFormat("버퍼")
        }
        var energies: [Float] = []
        energies.reserveCapacity(Int(Double(file.length) / Double(frameLength)) + 1)
        var accumulator: Double = 0
        var count = 0
        while file.framePosition < file.length {
            try file.read(into: buffer)
            let frames = Int(buffer.frameLength)
            if frames == 0 { break }
            guard let data = buffer.floatChannelData else { break }
            let channels = Int(buffer.format.channelCount)
            for i in 0..<frames {
                var s: Float = 0
                for c in 0..<channels { s += data[c][i] }
                s /= Float(channels)
                accumulator += Double(s * s)
                count += 1
                if count == frameLength {
                    energies.append(Float(10 * log10(accumulator / Double(count) + 1e-12)))
                    accumulator = 0
                    count = 0
                }
            }
        }
        if count > frameLength / 2 {
            energies.append(Float(10 * log10(accumulator / Double(count) + 1e-12)))
        }
        return (energies, sampleRate)
    }

    /// 파일의 한 구간을 16kHz 모노로 읽는다.
    public static func readClip(from file: AVAudioFile, start: TimeInterval, end: TimeInterval, targetRate: Double = 16_000) throws -> [Float] {
        let rate = file.processingFormat.sampleRate
        let startFrame = max(0, min(file.length, AVAudioFramePosition(start * rate)))
        let endFrame = max(startFrame, min(file.length, AVAudioFramePosition(end * rate)))
        let count = AVAudioFrameCount(endFrame - startFrame)
        guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count),
              let mono = AVAudioPCMBuffer(pcmFormat: monoFormat(rate), frameCapacity: count) else { return [] }
        file.framePosition = startFrame
        try file.read(into: buffer, frameCount: count)
        downmix(buffer, into: mono)
        return try resample(mono, to: targetRate)
    }

    static func resample(_ buffer: AVAudioPCMBuffer, to rate: Double) throws -> [Float] {
        let source = buffer.format
        if source.sampleRate == rate, let data = buffer.floatChannelData {
            return Array(UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength)))
        }
        let target = monoFormat(rate)
        guard let converter = AVAudioConverter(from: source, to: target) else {
            throw CaptureError.unsupportedFormat("변환기 \(source) → \(target)")
        }
        converter.sampleRateConverterQuality = AVAudioQuality.high.rawValue
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * rate / source.sampleRate) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return [] }
        let feeder = OneShotFeeder(buffer)
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            feeder.next(inputStatus)
        }
        if status == .error { throw error ?? CaptureError.unsupportedFormat("리샘플 실패") }
        guard let data = output.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: data[0], count: Int(output.frameLength)))
    }

    /// 16bit PCM WAV (업로드용). FLAC보다 크지만 20초 조각이 약 640KB라 Groq 한도(25MB) 안이다.
    public static func wavData(samples: [Float], sampleRate: Int = 16_000) -> Data {
        var data = Data()
        let byteCount = samples.count * 2
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8))
        append(UInt32(36 + byteCount))
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        append(UInt32(16))
        append(UInt16(1))                      // PCM
        append(UInt16(1))                      // mono
        append(UInt32(sampleRate))
        append(UInt32(sampleRate * 2))         // byte rate
        append(UInt16(2))                      // block align
        append(UInt16(16))                     // bits
        data.append(contentsOf: Array("data".utf8))
        append(UInt32(byteCount))
        data.reserveCapacity(data.count + byteCount)
        for sample in samples {
            append(Int16(max(-1, min(1, sample)) * Float(Int16.max)))
        }
        return data
    }
}

/// AVAudioConverter 입력 블록에 버퍼를 한 번만 넘긴다.
private final class OneShotFeeder: @unchecked Sendable {
    private let buffer: AVAudioPCMBuffer
    private var delivered = false

    init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }

    func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
        if delivered {
            status.pointee = .endOfStream
            return nil
        }
        delivered = true
        status.pointee = .haveData
        return buffer
    }
}
