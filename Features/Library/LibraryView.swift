import MeariKit
import SwiftUI

enum SidebarItem: Hashable {
    case today
    case allNotes
    case questions
    case tasks
    case exam
    case course(Course.ID)
}

/// 라이브러리 창 3단 (FIRST VIEWPORT): 사이드바 210 · 강의 목록 230 · 노트 본문.
struct LibraryView: View {
    let model: AppModel
    let commands: ShellCommands
    @Bindable var selection: LibrarySelection

    @State private var searchText = ""
    @State private var player = PlayerModel()

    private var library: LibraryStore { model.library }

    var body: some View {
        NavigationSplitView {
            LibrarySidebar(library: library, selection: $selection.sidebar)
                .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 280)
        } content: {
            LectureList(
                lectures: visibleLectures,
                selection: $selection.lectureID,
                emptyTitle: emptyListTitle
            )
            .navigationSplitViewColumnWidth(min: 210, ideal: 230, max: 340)
        } detail: {
            detail
        }
        .navigationTitle(listTitle)
        .navigationSubtitle(listSubtitle)
        .searchable(text: $searchText, placement: .toolbar, prompt: "검색")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                RecordToolbarButton(model: model, action: commands.toggleRecording)
            }
        }
        .frame(minWidth: 860, minHeight: 520)
        .onAppear { player.load(selectedLecture) }
        .onChange(of: selection.lectureID) {
            player.load(selectedLecture)
            applySeekRequest()
        }
        .onChange(of: selection.seekRequest) { applySeekRequest() }
        // 녹음이 막 끝나 오디오 파일이 생기면 다시 불러온다
        .onChange(of: selectedLecture?.audio) { player.load(selectedLecture) }
        .onChange(of: selection.sidebar) {
            // 다른 목록으로 가면 그 목록의 첫 강의를 고른다.
            if let id = selection.lectureID, visibleLectures.contains(where: { $0.id == id }) { return }
            selection.lectureID = visibleLectures.first?.id
        }
    }

    private var selectedLecture: Lecture? {
        library.lecture(id: selection.lectureID)
    }

    /// Ask 근거에서 연 경우 그 시각부터 재생한다.
    private func applySeekRequest() {
        guard let request = selection.seekRequest, request.lectureID == selection.lectureID else { return }
        player.seek(to: request.time, play: player.hasAudio)
        selection.seekRequest = nil
    }

    @ViewBuilder
    private var detail: some View {
        if let lecture = selectedLecture {
            NoteDetailView(
                lecture: lecture,
                courseName: library.course(id: lecture.courseID)?.name,
                player: player,
                onRegenerate: lecture.audio.isEmpty ? nil : { commands.regenerateNote(lecture.id) },
                onAsk: lecture.transcript.isEmpty && lecture.note == nil ? nil : { commands.openAsk(lecture.id) }
            )
            .id(lecture.id)
        } else if library.lectures.isEmpty {
            ContentUnavailableView {
                Label("아직 노트가 없어요", systemImage: "waveform")
            } description: {
                Text("\(Shortcut.record.label)로 첫 녹음을 시작하세요. 수업이 끝나면 근거가 달린 노트가 여기에 생겨요.")
            } actions: {
                Button("녹음 시작", action: commands.toggleRecording)
            }
        } else {
            ContentUnavailableView("강의를 고르세요", systemImage: "doc.text", description: Text("목록에서 강의를 고르면 노트가 보여요."))
        }
    }

    // MARK: - 목록 계산

    private var visibleLectures: [Lecture] {
        let base: [Lecture]
        switch selection.sidebar ?? .allNotes {
        case .today:
            base = library.recentLectures.filter { Calendar.current.isDateInToday($0.startedAt) }
        case .allNotes:
            base = library.recentLectures
        case .questions:
            base = library.recentLectures.filter { $0.note?.hasQuestions == true }
        case .tasks:
            base = library.recentLectures.filter { $0.note?.hasTasks == true }
        case .exam:
            base = library.recentLectures.filter { !($0.note?.items(NoteKey.examPoints).isEmpty ?? true) }
        case .course(let id):
            base = library.lectures(in: id)
        }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return base }
        return base.filter { $0.matches(query) }
    }

    private var listTitle: String {
        switch selection.sidebar ?? .allNotes {
        case .today: "오늘"
        case .allNotes: "모든 노트"
        case .questions: "질문함"
        case .tasks: "할 일 · 공지"
        case .exam: "시험 대비"
        case .course(let id): library.course(id: id)?.name ?? "과목"
        }
    }

    private var listSubtitle: String {
        let count = visibleLectures.count
        return count == 0 ? "" : "\(count)개 강의"
    }

    private var emptyListTitle: String {
        searchText.isEmpty ? "강의가 없어요" : "‘\(searchText)’ 검색 결과가 없어요"
    }
}

private extension Lecture {
    /// 바이그램 FTS가 붙기 전까지 쓰는 단순 검색.
    func matches(_ query: String) -> Bool {
        if displayTitle.localizedStandardContains(query) { return true }
        if transcript.contains(where: { $0.text.localizedStandardContains(query) }) { return true }
        guard let note else { return false }
        let lines = note.allLines
        if lines.contains(where: { $0.text.localizedStandardContains(query) }) { return true }
        return false
    }
}

// MARK: - 사이드바

private struct LibrarySidebar: View {
    let library: LibraryStore
    @Binding var selection: SidebarItem?

    var body: some View {
        List(selection: $selection) {
            Section {
                Label("오늘", systemImage: "calendar")
                    .tag(SidebarItem.today)
                Label("모든 노트", systemImage: "note.text")
                    .tag(SidebarItem.allNotes)
                Label("질문함", systemImage: "questionmark.bubble")
                    .badge(count { $0.hasQuestions })
                    .tag(SidebarItem.questions)
                Label("할 일 · 공지", systemImage: "checklist")
                    .badge(count { $0.hasTasks })
                    .tag(SidebarItem.tasks)
                Label("시험 대비", systemImage: "star")
                    .badge(count { !$0.items(NoteKey.examPoints).isEmpty })
                    .tag(SidebarItem.exam)
            }
            if !library.courses.isEmpty {
                Section("과목") {
                    ForEach(library.courses) { course in
                        Label(course.name, systemImage: "folder")
                            .badge(library.lectureCount(in: course.id))
                            .tag(SidebarItem.course(course.id))
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }

    private func count(_ predicate: (Note) -> Bool) -> Int {
        library.lectures.lazy.compactMap(\.note).filter(predicate).count
    }
}

// MARK: - 강의 목록

private struct LectureList: View {
    let lectures: [Lecture]
    @Binding var selection: Lecture.ID?
    let emptyTitle: String

    var body: some View {
        List(selection: $selection) {
            ForEach(lectures) { lecture in
                LectureRow(lecture: lecture)
                    .tag(lecture.id)
            }
        }
        .overlay {
            if lectures.isEmpty {
                ContentUnavailableView(emptyTitle, systemImage: "tray")
            }
        }
    }
}

private struct LectureRow: View {
    let lecture: Lecture
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(lecture.displayTitle)
                .fontWeight(.semibold)
                .lineLimit(1)
            HStack(spacing: 0) {
                Text(MeariFormat.shortDate(lecture.startedAt))
                Text(" · ")
                status
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var status: some View {
        switch lecture.status {
        case .recording:
            // 선택 행(강조색 채움) 위에서는 빨강 대신 기본 대비색을 쓴다.
            Text("녹음 중")
                .foregroundStyle(prominence == .increased ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color(nsColor: .systemRed)))
        case .processing:
            Text(lecture.statusDetail ?? "정리 중")
        case .waitingForKey:
            Text("전사 대기")
        case .failed:
            Text("처리 실패")
        case .ready:
            Text(MeariFormat.minutes(lecture.duration))
        }
    }
}

// MARK: - 툴바

private struct RecordToolbarButton: View {
    let model: AppModel
    let action: () -> Void

    var body: some View {
        if model.isRecordingActive {
            Button(action: action) {
                Label {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text("녹음 중 \(MeariFormat.clock(model.elapsed(at: context.date)))")
                            .monospacedDigit()
                    }
                } icon: {
                    Image(systemName: "record.circle.fill")
                }
                .labelStyle(.titleAndIcon)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color(nsColor: .systemRed))
            .help("녹음 종료 (\(Shortcut.record.label))")
        } else {
            Button(action: action) {
                Label("녹음", systemImage: "record.circle")
                    .labelStyle(.titleAndIcon)
            }
            .help("녹음 시작 (\(Shortcut.record.label))")
        }
    }
}

extension Note {
    /// 질문함: 교수 질문 · 미해결 질문
    var hasQuestions: Bool { !items(NoteKey.questions).isEmpty || !items(NoteKey.openQuestions).isEmpty }
    /// 할 일 · 공지
    var hasTasks: Bool { !items(NoteKey.notices).isEmpty || !items(NoteKey.actions).isEmpty }
}
