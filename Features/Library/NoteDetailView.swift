import MeariKit
import SwiftUI

/// 노트 본문 (5.5). 문장 끝 근거 칩을 누르면 그 구간이 재생되고 문장이 하이라이트된다 (시그니처 인터랙션).
struct NoteDetailView: View {
    let lecture: Lecture
    let courseName: String?
    let player: PlayerModel
    var onRegenerate: (() -> Void)?
    var onAsk: (() -> Void)?

    @State private var tab: Tab
    @State private var highlightedLine: NoteLine.ID?

    enum Tab: Hashable {
        case note
        case script
    }

    init(lecture: Lecture, courseName: String?, player: PlayerModel, onRegenerate: (() -> Void)? = nil, onAsk: (() -> Void)? = nil) {
        self.lecture = lecture
        self.courseName = courseName
        self.player = player
        self.onRegenerate = onRegenerate
        self.onAsk = onAsk
        // 노트가 아직 없고 스크립트만 있으면 스크립트부터 보여 준다.
        _tab = State(initialValue: lecture.note == nil && !lecture.transcript.isEmpty ? .script : .note)
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    HStack(spacing: 12) {
                        Picker("보기", selection: $tab) {
                            Text("노트").tag(Tab.note)
                            Text("스크립트").tag(Tab.script)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                        Spacer()
                        if let onAsk {
                            Button("이 강의에 묻기", systemImage: "bubble.left.and.text.bubble.right", action: onAsk)
                                .labelStyle(.titleAndIcon)
                                .controlSize(.small)
                                .help("이 강의 내용으로 메아리에게 물어봐요")
                        }
                        if let onRegenerate, lecture.note != nil {
                            Button("다시 만들기", systemImage: "arrow.clockwise", action: onRegenerate)
                                .labelStyle(.titleAndIcon)
                                .controlSize(.small)
                                .keyboardShortcut("r", modifiers: [.command, .shift])
                                .help("노트를 다시 만들어요 (⌘⇧R)")
                        }
                    }
                    .padding(.top, 16)

                    switch tab {
                    case .note: noteBody
                    case .script: scriptBody
                    }
                }
                .padding(.horizontal, 36)
                .padding(.top, 24)
                .padding(.bottom, 36)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            PlayerBar(player: player, lecture: lecture)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(lecture.note?.title ?? lecture.topic)
                .font(.system(size: 24, weight: .bold))
                .textSelection(.enabled)
            Text(metaLine)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            if let tags = lecture.note?.tags, !tags.isEmpty {
                Text(tags.map { "#\($0)" }.joined(separator: "  "))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var metaLine: String {
        var parts = [
            "\(MeariFormat.longDate(lecture.startedAt)) \(MeariFormat.timeOfDay(lecture.startedAt))",
        ]
        if let courseName { parts.append(courseName) }
        if let location = lecture.location { parts.append(location) }
        if lecture.status != .recording { parts.append(MeariFormat.minutes(lecture.duration)) }
        if let reviews = lecture.note?.reviewCount, reviews > 0 { parts.append("검증 필요 \(reviews)") }
        if lecture.note?.isQuick == true {
            parts.append(lecture.statusDetail == "정밀 노트 만드는 중" ? "빠른 노트 · 정밀본 만드는 중" : "빠른 노트")
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var noteBody: some View {
        if let note = lecture.note, !note.isEmpty {
            ForEach(note.sections.filter { !$0.items.isEmpty }) { section in
                NoteSectionView(section: section, context: context)
            }
            if let model = note.model {
                Text(note.isQuick
                     ? "빠른 노트 (\(model)) · 정밀 노트가 만들어지면 자동으로 바뀌어요"
                     : "\(model) · 문장 끝 시각을 누르면 그 부분을 들을 수 있어요")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.top, 28)
            }
        } else if let reason = lecture.note?.skippedReason {
            ContentUnavailableView("노트를 만들지 않았어요", systemImage: "doc.text", description: Text(reason))
                .padding(.top, 40)
        } else {
            ContentUnavailableView(
                lecture.status == .processing ? "정리하는 중이에요" : "이 강의는 아직 노트가 없어요",
                systemImage: "doc.text",
                description: Text(lecture.statusDetail ?? (lecture.transcript.isEmpty
                    ? "전사가 끝나면 요약·시험 포인트·핵심 개념·공지가 근거와 함께 정리돼요."
                    : "스크립트는 준비됐어요. 곧 노트를 만들어요."))
            )
            .padding(.top, 40)
        }
    }

    @ViewBuilder
    private var scriptBody: some View {
        if lecture.transcript.isEmpty {
            ContentUnavailableView(
                "스크립트가 아직 없어요",
                systemImage: "text.alignleft",
                description: Text(lecture.statusDetail ?? "전사가 끝나면 줄을 눌러 그 순간부터 들을 수 있어요.")
            )
            .padding(.top, 40)
        } else {
            ScriptList(lecture: lecture, player: player)
                .padding(.top, 20)
        }
    }

    private var context: NoteLineContext {
        let segments = Dictionary(lecture.transcript.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return NoteLineContext(
            startedAt: lecture.startedAt,
            highlighted: highlightedLine,
            sourceText: { line in
                line.cites.compactMap { segments[$0]?.text }.joined(separator: " ")
            },
            onEvidence: { line, offset in
                highlightedLine = line.id
                player.seek(to: offset, play: true)
            }
        )
    }
}

struct NoteLineContext {
    let startedAt: Date
    let highlighted: NoteLine.ID?
    /// 인용한 원문 발언 (근거 칩 툴팁, N-04)
    let sourceText: (NoteLine) -> String
    let onEvidence: (NoteLine, TimeInterval) -> Void
}

private struct NoteSectionView: View {
    let section: Note.Section
    let context: NoteLineContext

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(section.title)
                .font(.system(size: 15, weight: .semibold))
                .padding(.bottom, 2)
                .accessibilityAddTraits(.isHeader)
            ForEach(section.items) { line in
                NoteLineRow(line: line, style: section.style, context: context)
            }
        }
        .padding(.top, 26)
    }
}

private struct NoteLineRow: View {
    let line: NoteLine
    let style: Note.Style
    let context: NoteLineContext

    @State private var showsAnswer = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isHighlighted: Bool { context.highlighted == line.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                bullet
                if let badge = line.badge {
                    NoticeBadge(text: badge)
                }
                Text(style == .quiz ? "Q. \(line.text)" : line.text)
                    .font(.system(size: 14))
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .layoutPriority(1)
                if let offset = line.evidence {
                    EvidenceChip(startedAt: context.startedAt, offset: offset, source: context.sourceText(line)) {
                        context.onEvidence(line, offset)
                    }
                }
                if line.needsReview {
                    ReviewDot()
                }
                Spacer(minLength: 0)
            }
            if let detail = line.detail {
                detailView(detail)
            }
        }
        .padding(.vertical, 2)
        .padding(.horizontal, 6)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.accentColor.opacity(isHighlighted ? 0.10 : 0))
        )
        .padding(.horizontal, -6)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: isHighlighted)
    }

    @ViewBuilder
    private var bullet: some View {
        switch style {
        case .paragraph, .notices, .quiz:
            EmptyView()
        case .bullets:
            Text("·").foregroundStyle(.secondary)
        case .exam:
            Text("●")
                .font(.system(size: 7))
                .baselineOffset(2.5)
                .foregroundStyle(Color(nsColor: .systemOrange))
                .accessibilityHidden(true)
        case .checklist:
            Image(systemName: "square")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func detailView(_ detail: String) -> some View {
        switch style {
        case .quiz:
            // 복습할 때 먼저 생각해 보도록 정답은 접어 둔다
            Button(showsAnswer ? "정답: \(detail)" : "정답 보기") {
                showsAnswer.toggle()
            }
            .buttonStyle(.link)
            .font(.callout)
            .padding(.leading, 2)
        case .notices:
            Label(detail, systemImage: "calendar")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.leading, 2)
        default:
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, style == .bullets || style == .checklist ? 14 : 0)
        }
    }
}

/// 근거 칩: 강조색 10% 틴트 캡슐 안의 고정폭 시각. 강의는 수업 시각으로 보여 준다(시안 E).
struct EvidenceChip: View {
    let startedAt: Date
    let offset: TimeInterval
    var source: String = ""
    let action: () -> Void

    var body: some View {
        let time = startedAt.addingTimeInterval(offset)
        Button(action: action) {
            Text(MeariFormat.timeOfDay(time))
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(Color.accentColor.opacity(0.10), in: Capsule())
                .foregroundStyle(Color.accentColor)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(source.isEmpty ? "\(MeariFormat.timeOfDay(time)) 구간 듣기" : "“\(source.prefix(200))” — 눌러서 듣기")
        .accessibilityLabel("근거 \(MeariFormat.timeOfDay(time)) 구간 듣기")
    }
}

/// N-04: 인용이 없거나 숫자가 근거에 없으면 노란 점
private struct ReviewDot: View {
    var body: some View {
        Circle()
            .fill(Color(nsColor: .systemYellow))
            .frame(width: 6, height: 6)
            .help("검증 필요: 근거 발언에서 이 내용을 찾지 못했어요. 칩을 눌러 원문을 확인하세요.")
            .accessibilityLabel("검증 필요")
    }
}

private struct NoticeBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Color(nsColor: .systemYellow).opacity(0.28), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

/// 스크립트 탭 (T-08): 줄을 누르면 그 시각부터 재생하고, 재생 중인 줄을 칠한다.
private struct ScriptList: View {
    let lecture: Lecture
    let player: PlayerModel

    var body: some View {
        let dual = lecture.isDualChannel
        LazyVStack(alignment: .leading, spacing: 2) {
            ForEach(lecture.transcript) { segment in
                let isCurrent = player.isPlaying && player.currentTime >= segment.start && player.currentTime < segment.end
                Button {
                    player.seek(to: segment.start, play: true)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        // 줄마다 구분되도록 녹음 시작부터의 경과 시간 (수업 시각은 툴팁)
                        Text(MeariFormat.clock(segment.start))
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 52, alignment: .leading)
                        if dual {
                            Text(segment.track == "me" ? "나" : (lecture.mode == .lecture ? "수업" : "상대"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 28, alignment: .leading)
                        }
                        Text(segment.text)
                            .font(.system(size: 14))
                            .lineSpacing(2)
                            .foregroundStyle(segment.isLowConfidence ? .secondary : .primary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 4)
                    .padding(.horizontal, 6)
                    .contentShape(Rectangle())
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.accentColor.opacity(isCurrent ? 0.10 : 0))
                    )
                }
                .buttonStyle(.plain)
                .padding(.horizontal, -6)
                .help("\(MeariFormat.timeOfDay(lecture.startedAt.addingTimeInterval(segment.start)))에 한 말 · 눌러서 듣기")
                .accessibilityLabel("\(MeariFormat.timeOfDay(lecture.startedAt.addingTimeInterval(segment.start))), \(segment.text)")
                .accessibilityHint("이 줄부터 재생")
            }
        }
        .textSelection(.enabled)
    }
}
