import Foundation

/// 크래시에 강한 CAF 청크 쓰기 (C-04). 16bit 모노 PCM.
/// data 청크 크기를 -1(“파일 끝까지”)로 먼저 써 두므로, 앱이 죽어도 쓴 데까지는 그대로 읽힌다.
/// 정상 종료하면 실제 크기로 고치고 fsync한다.
public final class CAFChunkWriter {
    public let url: URL
    public let sampleRate: Double
    public private(set) var frameCount: Int64 = 0

    private let handle: FileHandle
    private var buffer = Data()
    private var isClosed = false

    /// 헤더 길이: 파일 헤더 8 + desc 청크 44 + data 청크 헤더 12 + edit count 4
    static let audioDataOffset: UInt64 = 68
    static let dataChunkSizeOffset: UInt64 = 56

    public init(url: URL, sampleRate: Double) throws {
        self.url = url
        self.sampleRate = sampleRate
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard FileManager.default.createFile(atPath: url.path, contents: Self.header(sampleRate: sampleRate)) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
        }
        handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
    }

    deinit {
        try? close()
    }

    /// Float(-1...1) 샘플을 16bit로 바꿔 바로 파일에 쓴다 (버퍼링 없이 write 호출 → kill -9에도 남는다).
    public func append(_ samples: UnsafePointer<Float>, count: Int) throws {
        guard count > 0, !isClosed else { return }
        buffer.removeAll(keepingCapacity: true)
        buffer.reserveCapacity(count * 2)
        for i in 0..<count {
            let clamped = max(-1, min(1, samples[i]))
            let value = Int16(clamped * Float(Int16.max)).littleEndian
            withUnsafeBytes(of: value) { buffer.append(contentsOf: $0) }
        }
        try handle.write(contentsOf: buffer)
        frameCount += Int64(count)
    }

    public func close() throws {
        guard !isClosed else { return }
        isClosed = true
        let dataSize = Int64(4) + frameCount * 2
        try handle.seek(toOffset: Self.dataChunkSizeOffset)
        try handle.write(contentsOf: Self.bigEndian(dataSize))
        try handle.synchronize()
        try handle.close()
    }

    public var duration: TimeInterval { Double(frameCount) / sampleRate }

    // MARK: - 헤더

    static func header(sampleRate: Double) -> Data {
        var data = Data()
        data.append(contentsOf: Array("caff".utf8))
        data.append(bigEndian(UInt16(1)))            // version
        data.append(bigEndian(UInt16(0)))            // flags
        // desc 청크 (AudioStreamBasicDescription, 빅엔디언)
        data.append(contentsOf: Array("desc".utf8))
        data.append(bigEndian(Int64(32)))
        data.append(bigEndian(sampleRate.bitPattern))
        data.append(contentsOf: Array("lpcm".utf8))
        data.append(bigEndian(UInt32(2)))            // kCAFLinearPCMFormatFlagIsLittleEndian
        data.append(bigEndian(UInt32(2)))            // bytes per packet
        data.append(bigEndian(UInt32(1)))            // frames per packet
        data.append(bigEndian(UInt32(1)))            // channels
        data.append(bigEndian(UInt32(16)))           // bits per channel
        // data 청크: 크기 -1 = 끝까지
        data.append(contentsOf: Array("data".utf8))
        data.append(bigEndian(Int64(-1)))
        data.append(bigEndian(UInt32(0)))            // edit count
        assert(UInt64(data.count) == audioDataOffset)
        return data
    }

    static func bigEndian<T: FixedWidthInteger>(_ value: T) -> Data {
        withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }
}
