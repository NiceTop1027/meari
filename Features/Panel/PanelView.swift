import MeariKit
import SwiftUI

/// 메뉴바 패널 내용 (A-02, 5.2 · 5.3). 높이는 내용에 맞추고, 600pt를 넘으면 스크롤한다.
struct PanelView: View {
    let model: AppModel
    let commands: ShellCommands
    let onHeightChange: (CGFloat) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 0) {
                switch model.phase {
                case .idle:
                    IdlePanelContent(model: model, commands: commands)
                case .recording, .paused:
                    RecordingPanelContent(model: model, commands: commands)
                }
                if model.statusItemHidden {
                    NotchNotice()
                }
            }
            .frame(width: PanelMetrics.width, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                onHeightChange(height)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: model.phase)
    }
}

// MARK: - 대기

private struct IdlePanelContent: View {
    @Bindable var model: AppModel
    let commands: ShellCommands

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelHeader(model: model, commands: commands)

            VStack(alignment: .leading, spacing: 10) {
                Button(action: commands.toggleRecording) {
                    HStack(spacing: 8) {
                        Image(systemName: "record.circle")
                        Text("녹음 시작")
                        Spacer(minLength: 0)
                        Text(Shortcut.record.label)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .accessibilityHint("단축키 \(Shortcut.record.label)")

                Picker("녹음 모드", selection: $model.mode) {
                    ForEach(RecordingMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if model.mode == .lecture {
                    Toggle("온라인 수업 (시스템 소리도 녹음)", isOn: $model.lectureCapturesSystemAudio)
                        .toggleStyle(.checkbox)
                        .font(.callout)
                }

                InputSummary(capturesSystemAudio: model.capturesSystemAudio, deviceName: model.inputDeviceName)

                if let issue = model.recordingIssue {
                    IssueBanner(issue: issue, commands: commands) { model.recordingIssue = nil }
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 12)

            if !model.library.pendingLectures.isEmpty {
                Divider()
                    .padding(.horizontal, 14)
                PendingSection(lectures: model.library.pendingLectures, commands: commands)
            }

            Divider()
                .padding(.horizontal, 14)

            RecentNotes(library: model.library, open: commands.openLibrary)

            Divider()
                .padding(.horizontal, 14)
            AskField(commands: commands)
                .padding(.horizontal, 14)
                .padding(.top, 10)
            HStack {
                Button("파일 가져오기…", action: commands.importFiles)
                    .buttonStyle(.accessoryBar)
                Spacer()
            }
            .font(.callout)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
    }
}

/// 패널 아래 "지난 강의에서 묻기" 입력칸 (5.2, ⌥⌘K)
private struct AskField: View {
    let commands: ShellCommands
    @State private var text = ""

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).imageScale(.small)
            TextField("지난 강의에서 묻기…", text: $text)
                .textFieldStyle(.plain)
                .onSubmit {
                    let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !question.isEmpty else { return }
                    text = ""
                    commands.ask(question)
                }
            Text(Shortcut.search.label).font(.caption).foregroundStyle(.tertiary)
        }
        .font(.callout)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

/// 녹음 시작 실패·권한 안내 (5.9).
private struct IssueBanner: View {
    let issue: RecordingIssue
    let commands: ShellCommands
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                Text(issue.message)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            }
            HStack {
                if issue == .microphoneDenied {
                    Button("시스템 설정 열기", action: commands.openMicrophoneSettings)
                }
                Spacer()
                Button("닫기", action: dismiss)
            }
            .controlSize(.small)
        }
        .font(.callout)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// 처리 중인 녹음 (5.2 "처리 중" 줄).
private struct PendingSection: View {
    let lectures: [Lecture]
    let commands: ShellCommands

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("처리 중")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(lectures.prefix(3)) { lecture in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if lecture.status == .processing {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: lecture.status == .failed ? "exclamationmark.triangle" : "key")
                            .foregroundStyle(.secondary)
                            .imageScale(.small)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(lecture.displayTitle).lineLimit(1)
                        Text(lecture.statusDetail ?? "정리 중")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .monospacedDigit()
                    }
                    Spacer(minLength: 4)
                    if lecture.status == .waitingForKey {
                        Button("키 넣기", action: commands.openSettings).controlSize(.small)
                    } else if lecture.status == .failed {
                        Button("다시", action: commands.retryTranscription).controlSize(.small)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

private struct PanelHeader: View {
    let model: AppModel
    let commands: ShellCommands

    var body: some View {
        HStack(spacing: 6) {
            Text("메아리")
                .font(.headline)
            TimelineView(.everyMinute) { context in
                Text(MeariFormat.longDate(context.date))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            PanelIconButton(symbol: "books.vertical", label: "라이브러리 열기") {
                commands.openLibrary(nil)
            }
            PanelIconButton(symbol: "gearshape", label: "설정") {
                commands.openSettings()
            }
            PanelIconButton(
                symbol: model.isPanelPinned ? "pin.fill" : "pin",
                label: model.isPanelPinned ? "패널 고정 해제" : "패널 고정"
            ) {
                commands.togglePin()
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }
}

private struct InputSummary: View {
    let capturesSystemAudio: Bool
    let deviceName: String?

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: deviceName == nil ? "mic.slash" : "mic")
                .imageScale(.small)
            if let deviceName {
                Text("마이크: \(deviceName)")
            } else {
                Text("마이크를 찾을 수 없어요")
            }
            if capturesSystemAudio {
                Text("· 시스템 소리")
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}

private struct RecentNotes: View {
    let library: LibraryStore
    let open: (Lecture.ID?) -> Void

    var body: some View {
        let lectures = Array(library.recentLectures.prefix(5))
        VStack(alignment: .leading, spacing: 0) {
            Text("최근 노트")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.top, 10)
                .padding(.bottom, 4)

            if lectures.isEmpty {
                Text("\(Shortcut.record.label)로 첫 녹음을 시작하세요. 끝나면 여기에 노트가 생겨요.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
            } else {
                VStack(spacing: 0) {
                    ForEach(lectures) { lecture in
                        Button {
                            open(lecture.id)
                        } label: {
                            RecentNoteRow(lecture: lecture, courseName: library.course(id: lecture.courseID)?.name)
                        }
                        .buttonStyle(PanelRowButtonStyle())
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 8)
            }
        }
    }
}

private struct RecentNoteRow: View {
    let lecture: Lecture
    let courseName: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(lecture.displayTitle)
                .lineLimit(1)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
    }

    private var subtitle: String {
        var parts = [MeariFormat.shortDate(lecture.startedAt), MeariFormat.minutes(lecture.duration)]
        if let courseName { parts.append(courseName) }
        return parts.joined(separator: " · ")
    }
}

// MARK: - 녹음 중

private struct RecordingPanelContent: View {
    @Bindable var model: AppModel
    let commands: ShellCommands

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if model.phase == .paused {
                    Image(systemName: "pause.circle.fill")
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("일시정지")
                } else {
                    Circle()
                        .fill(Color(nsColor: .systemRed))
                        .frame(width: 9, height: 9)
                        .accessibilityLabel("녹음 중")
                }
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(MeariFormat.clock(model.elapsed(at: context.date)))
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                }
                TextField("제목", text: $model.recordingTitle)
                    .textFieldStyle(.plain)
                    .font(.headline)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button(model.phase == .paused ? "재개" : "일시정지", action: commands.togglePause)
                Button("종료", action: commands.toggleRecording)
            }
            .controlSize(.small)
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 10)

            VStack(spacing: 6) {
                let dual = model.recordingTracks.contains("others")
                LevelRow(
                    label: dual ? "나" : "마이크",
                    level: model.micLevel,
                    trailing: dual ? nil : "\(model.mode.title) 모드"
                )
                if dual {
                    LevelRow(label: model.mode == .lecture ? "수업" : "상대", level: model.systemLevel, trailing: nil)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 12)

            if let card = model.visibleCards.first {
                QuestionCardView(
                    card: card,
                    speaker: model.speakerName(for: card.track).isEmpty ? "상대" : model.speakerName(for: card.track),
                    startedAt: model.recordingStartedAt
                ) { commands.dismissQuestion(card.id) }
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
                if model.visibleCards.count > 1 {
                    Text("질문 \(model.visibleCards.count)개 · 녹음이 끝나면 질문함에 남아요")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 8)
                }
            }

            Divider()
                .padding(.horizontal, 14)

            LiveCaptionLines(model: model, maxLines: 4)
                .padding(14)

            Divider()
                .padding(.horizontal, 14)
            HStack(spacing: 6) {
                Button("자막 창 \(Shortcut.hud.label)", action: commands.toggleHUD)
                Button("방금 질문 답해 줘 \(Shortcut.ask.label)", action: commands.answerRecentQuestion)
                    .disabled(model.liveSegments.isEmpty)
                Spacer()
            }
            .buttonStyle(.accessoryBar)
            .font(.callout)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
    }
}

private struct LevelRow: View {
    let label: String
    let level: Float
    let trailing: String?

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 34, alignment: .leading)
            LevelBar(level: level)
            if let trailing {
                Text(trailing)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) 입력 레벨")
        .accessibilityValue(levelDescription)
    }

    private var levelDescription: String {
        switch level {
        case ..<0.02: "조용함"
        case ..<0.3: "작음"
        case ..<0.7: "보통"
        default: "큼"
        }
    }
}

/// 레벨 미터. 애니메이션 없이 값만 그린다 (5.7).
private struct LevelBar: View {
    let level: Float

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(Color(nsColor: .systemGreen))
                    .frame(width: geometry.size.width * CGFloat(min(1, max(0, level))))
            }
        }
        .frame(height: 5)
        .transaction { $0.animation = nil }
    }
}

// MARK: - 공통

/// 메뉴바 아이콘이 가려졌을 때 안내 (A-16).
private struct NotchNotice: View {
    var body: some View {
        Label {
            Text("메뉴바 아이콘이 노치나 다른 아이콘에 가려져 있어요. 메뉴바 정리 앱(Ice 등)에서 메아리를 항상 보이게 하거나, 다른 아이콘을 ⌘ 드래그로 빼서 자리를 만드세요. \(Shortcut.panel.label)로 언제든 이 패널을 열 수 있어요.")
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(.secondary)
        }
        .font(.callout)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
    }
}

private struct PanelIconButton: View {
    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 18, height: 18)
        }
        .buttonStyle(.accessoryBar)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// 메뉴 항목처럼 마우스를 올리면 옅게 칠해지는 행.
struct PanelRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverRow(isPressed: configuration.isPressed) {
            configuration.label
        }
    }

    private struct HoverRow<Content: View>: View {
        let isPressed: Bool
        @ViewBuilder let content: Content
        @State private var isHovered = false

        var body: some View {
            content
                .contentShape(Rectangle())
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(isPressed ? 0.12 : (isHovered ? 0.07 : 0)))
                )
                .onHover { isHovered = $0 }
        }
    }
}
