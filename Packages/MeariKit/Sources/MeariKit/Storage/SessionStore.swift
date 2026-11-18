import Foundation

/// `~/Library/Application Support/Meari/Sessions/<id>/` 아래 세션 폴더를 다룬다 (9.1).
/// 폴더 구성: manifest.json · chunks/<track>/NNNN.caf · <track>.m4a · transcript.json · asr-clips.json
public struct SessionStore: Sendable {
    public let root: URL

    public init(root: URL = SessionStore.defaultRoot) {
        self.root = root
    }

    public static var defaultRoot: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Meari", isDirectory: true).appendingPathComponent("Sessions", isDirectory: true)
    }

    public func directory(for id: String) -> URL {
        root.appendingPathComponent(id, isDirectory: true)
    }

    public func url(_ relativePath: String, in id: String) -> URL {
        directory(for: id).appendingPathComponent(relativePath)
    }

    public func createDirectory(for id: String) throws -> URL {
        let dir = directory(for: id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: manifest

    public func save(_ manifest: SessionManifest) throws {
        try writeJSON(manifest, to: url("manifest.json", in: manifest.id))
    }

    public func loadManifest(id: String) throws -> SessionManifest {
        try readJSON(SessionManifest.self, from: url("manifest.json", in: id))
    }

    /// 모든 세션 (시작 시각 순). 읽을 수 없는 폴더는 건너뛴다.
    public func allManifests() -> [SessionManifest] {
        guard let ids = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return [] }
        return ids.compactMap { try? loadManifest(id: $0) }.sorted { $0.startedAt < $1.startedAt }
    }

    // MARK: transcript

    public func save(_ transcript: Transcript, for id: String) throws {
        try writeJSON(transcript, to: url("transcript.json", in: id))
    }

    public func loadTranscript(id: String) -> Transcript? {
        try? readJSON(Transcript.self, from: url("transcript.json", in: id))
    }

    // MARK: note

    public func save(_ note: Note, for id: String) throws {
        try writeJSON(note, to: url("note.json", in: id))
    }

    public func loadNote(id: String) -> Note? {
        try? readJSON(Note.self, from: url("note.json", in: id))
    }

    public func hasNote(id: String) -> Bool {
        FileManager.default.fileExists(atPath: url("note.json", in: id).path)
    }

    // MARK: questions (Q-06 질문 기록)

    public func save(questions: [QuestionCard], for id: String) throws {
        try writeJSON(questions, to: url("questions.json", in: id))
    }

    public func loadQuestions(id: String) -> [QuestionCard] {
        (try? readJSON([QuestionCard].self, from: url("questions.json", in: id))) ?? []
    }

    /// 녹음 중 전사 결과가 있는지 (live-clips.json)
    public func hasLiveTranscript(id: String) -> Bool {
        FileManager.default.fileExists(atPath: url("live-clips.json", in: id).path)
    }

    /// 호출 기록 (Sessions 폴더 옆)
    public var usageLog: UsageLog {
        UsageLog(directory: root.deletingLastPathComponent())
    }

    // MARK: JSON

    func writeJSON<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(value)
        // 임시 파일에 쓰고 바꿔치기 + fsync → 중간에 죽어도 이전 manifest가 남는다.
        try data.write(to: url, options: [.atomic])
        if let handle = try? FileHandle(forUpdating: url) {
            try? handle.synchronize()
            try? handle.close()
        }
    }

    func readJSON<T: Decodable>(_ type: T.Type, from url: URL) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: Data(contentsOf: url))
    }
}
