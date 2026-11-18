import MeariKit
import SwiftUI

/// 노트 본문 (5.5). 문장 끝 근거 칩을 누르면 그 구간으로 가고 문장이 하이라이트된다 (시그니처 인터랙션).
struct NoteDetailView: View {
    let lecture: Lecture
    let courseName: String?
    let player: PlayerModel

    @State private var tab: Tab = .note
    @State private var highlightedLine: NoteLine.ID?

    enum Tab: Hashable {
        case note
        case script
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    Picker("보기", selection: $tab) {
                        Text("노트").tag(Tab.note)
                        Text("스크립트").tag(Tab.script)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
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
            Text(lecture.topic)
                .font(.system(size: 24, weight: .bold))
                .textSelection(.enabled)
            Text(metaLine)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    private var metaLine: String {
        var parts = [
            "\(MeariFormat.longDate(lecture.startedAt)) \(MeariFormat.timeOfDay(lecture.startedAt))",
        ]
        if let location = lecture.location { parts.append(location) }
        if lecture.status == .ready { parts.append(MeariFormat.minutes(lecture.duration)) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var noteBody: some View {
        if let note = lecture.note, !note.isEmpty {
            NoteSection(title: "요약", lines: note.summary, bullet: .none, context: context)
            NoteSection(title: "시험 포인트", lines: note.examPoints, bullet: .examDot, context: context)
            NoteSection(title: "핵심 개념", lines: note.concepts, bullet: .middleDot, context: context)
            NoteSection(title: "공지", lines: note.notices, bullet: .none, context: context)
            NoteSection(title: "수업 중 질문", lines: note.questions, bullet: .middleDot, context: context)
        } else {
            ContentUnavailableView(
                lecture.status == .processing ? "노트를 만드는 중이에요" : "이 강의는 아직 노트가 없어요",
                systemImage: "doc.text",
                description: Text("전사가 끝나면 요약·시험 포인트·핵심 개념·공지가 근거와 함께 정리돼요.")
            )
            .padding(.top, 40)
        }
    }

    private var scriptBody: some View {
        ContentUnavailableView(
            "스크립트가 아직 없어요",
            systemImage: "text.alignleft",
            description: Text("전사가 끝나면 단어를 눌러 그 순간부터 들을 수 있어요.")
        )
        .padding(.top, 40)
    }

    private var context: NoteSection.Context {
        NoteSection.Context(
            startedAt: lecture.startedAt,
            highlighted: highlightedLine,
            onEvidence: { line, offset in
                highlightedLine = line.id
                player.seek(to: offset, play: true)
            }
        )
    }
}

private struct NoteSection: View {
    struct Context {
        let startedAt: Date
        let highlighted: NoteLine.ID?
        let onEvidence: (NoteLine, TimeInterval) -> Void
    }

    enum Bullet {
        case none
        case middleDot
        case examDot
    }

    let title: String
    let lines: [NoteLine]
    let bullet: Bullet
    let context: Context

    var body: some View {
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .padding(.bottom, 2)
                    .accessibilityAddTraits(.isHeader)
                ForEach(lines) { line in
                    NoteLineRow(
                        line: line,
                        bullet: bullet,
                        startedAt: context.startedAt,
                        isHighlighted: context.highlighted == line.id
                    ) { offset in
                        context.onEvidence(line, offset)
                    }
                }
            }
            .padding(.top, 26)
        }
    }
}

private struct NoteLineRow: View {
    let line: NoteLine
    let bullet: NoteSection.Bullet
    let startedAt: Date
    let isHighlighted: Bool
    let onEvidence: (TimeInterval) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            switch bullet {
            case .none:
                EmptyView()
            case .middleDot:
                Text("·").foregroundStyle(.secondary)
            case .examDot:
                Text("●")
                    .font(.system(size: 7))
                    .baselineOffset(2.5)
                    .foregroundStyle(Color(nsColor: .systemOrange))
                    .accessibilityHidden(true)
            }
            if let badge = line.badge {
                NoticeBadge(text: badge)
            }
            Text(line.text)
                .font(.system(size: 14))
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .layoutPriority(1)
            if let offset = line.evidence {
                EvidenceChip(startedAt: startedAt, offset: offset) {
                    onEvidence(offset)
                }
            }
            Spacer(minLength: 0)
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
}

/// 근거 칩: 강조색 10% 틴트 캡슐 안의 고정폭 시각. 강의는 수업 시각으로 보여 준다(시안 E).
struct EvidenceChip: View {
    let startedAt: Date
    let offset: TimeInterval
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
        .help("\(MeariFormat.timeOfDay(time)) 구간 듣기")
        .accessibilityLabel("근거 \(MeariFormat.timeOfDay(time)) 구간 듣기")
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
