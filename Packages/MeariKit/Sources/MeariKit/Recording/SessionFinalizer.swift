import AVFoundation
import Foundation
import OSLog

/// 녹음이 끝난(또는 크래시로 멈춘) 세션의 청크를 채널별 m4a로 만든다 (6.5 finalize, C-04).
public enum SessionFinalizer {
    private static let log = Logger(subsystem: "com.me.meari", category: "pipeline")

    /// m4a 길이를 확인한 뒤에만 청크를 지운다. 실패하면 청크를 그대로 두고 오류를 던진다.
    public static func finalize(_ manifest: SessionManifest, store: SessionStore) throws -> SessionManifest {
        var result = manifest
        for index in result.tracks.indices {
            let track = result.tracks[index]
            guard track.audioFile == nil else { continue }
            let chunks = track.chunks
                .map { store.url($0, in: result.id) }
                .filter { FileManager.default.fileExists(atPath: $0.path) }
            guard !chunks.isEmpty else { continue }

            let fileName = "\(track.name).m4a"
            let destination = store.url(fileName, in: result.id)
            let (frames, sampleRate) = try AudioTranscoder.concatenateToAAC(chunks, destination: destination)

            let check = try AVAudioFile(forReading: destination)
            let tolerance = Int64(sampleRate * 0.5)
            guard check.length + tolerance >= frames else {
                throw CaptureError.unsupportedFormat("m4a 길이 확인 실패 (\(check.length) < \(frames))")
            }
            result.tracks[index].frames = frames
            result.tracks[index].audioFile = fileName
            for url in chunks { try? FileManager.default.removeItem(at: url) }
            try? FileManager.default.removeItem(at: store.url("chunks/\(track.name)", in: result.id))
            log.info("마무리 \(result.id, privacy: .public)/\(track.name, privacy: .public) \(Double(frames) / sampleRate, format: .fixed(precision: 1))s")
        }
        try? FileManager.default.removeItem(at: store.url("chunks", in: result.id))
        if result.endedAt == nil {
            result.endedAt = result.startedAt.addingTimeInterval(result.duration)
        }
        result.state = .finalized
        result.lastError = nil
        try store.save(result)
        return result
    }

    /// 끝나지 않은 세션(앱이 죽은 녹음, 마무리 못 한 녹음)을 찾아 마무리한다. 복구한 세션을 돌려준다.
    public static func recoverUnfinished(store: SessionStore) -> [SessionManifest] {
        var recovered: [SessionManifest] = []
        for manifest in store.allManifests() where manifest.state == .recording || manifest.state == .stopped {
            do {
                var fixed = manifest
                // 앱이 죽었으면 manifest의 프레임 수가 마지막 청크를 반영하지 못한다 → 마무리에서 다시 센다.
                if fixed.state == .recording {
                    log.info("끝나지 않은 녹음 복구: \(manifest.id, privacy: .public)")
                }
                fixed = try finalize(fixed, store: store)
                recovered.append(fixed)
            } catch {
                var failed = manifest
                failed.state = .failed
                failed.lastError = "복구 실패: \(error)"
                try? store.save(failed)
                log.error("복구 실패 \(manifest.id, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
        return recovered
    }
}

/// 오디오 파일 가져오기 (C-05).
public enum AudioImporter {
    public static let supportedExtensions: Set<String> = ["m4a", "mp3", "wav", "aac", "aiff", "aif", "caf", "flac", "mp4", "mov"]

    public static func importFile(_ source: URL, mode: RecordingMode = .lecture, store: SessionStore = SessionStore()) throws -> SessionManifest {
        let values = try? source.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        let startedAt = values?.creationDate ?? values?.contentModificationDate ?? .now
        let id = SessionManifest.makeID(at: .now)
        _ = try store.createDirectory(for: id)
        let fileName = "me.m4a"
        do {
            let (frames, sampleRate) = try AudioTranscoder.convertToMonoAAC(source: source, destination: store.url(fileName, in: id))
            var manifest = SessionManifest(
                id: id,
                source: .imported,
                mode: mode,
                title: source.deletingPathExtension().lastPathComponent,
                startedAt: startedAt,
                tracks: [.init(name: "me", device: nil, sampleRate: sampleRate, chunks: [], startOffset: 0, frames: frames, droppedFrames: 0, audioFile: fileName)]
            )
            manifest.originalFileName = source.lastPathComponent
            manifest.endedAt = startedAt.addingTimeInterval(manifest.duration)
            manifest.state = .finalized
            try store.save(manifest)
            return manifest
        } catch {
            try? FileManager.default.removeItem(at: store.directory(for: id))
            throw error
        }
    }
}
