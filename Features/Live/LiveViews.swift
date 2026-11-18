import AppKit
import MeariKit
import SwiftUI

/// 질문 카드 (4.4.6, 시안 E 패널의 "교수 질문" 카드). 패널과 HUD에서 같이 쓴다.
struct QuestionCardView: View {
    let card: QuestionCard
    let speaker: String
    let startedAt: Date?
    var compact = false
    var onDismiss: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text(header)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                if let time = askedTime {
                    Text("· \(time)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer(minLength: 4)
                if let onDismiss, !compact {
                    Button(action: onDismiss) {
                        Image(systemName: "xmark").imageScale(.small)
                    }
                    .buttonStyle(.borderless)
                    .help("카드 닫기")
                    .accessibilityLabel("질문 카드 닫기")
                }
            }
            if card.isSuggestion {
                Text("최근: \(card.question)")
                    .font(compact ? .caption : .callout)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineLimit(2)
            } else {
                Text("“\(card.question)”")
                    .font(compact ? .callout : .body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineLimit(compact ? 2 : 4)
            }

            switch card.state {
            case .thinking:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("답 찾는 중…").font(.callout).foregroundStyle(.secondary)
                }
            case .answered:
                answer
            case .failed:
                Text(card.error ?? "답을 만들지 못했어요").font(.callout).foregroundStyle(.secondary)
            case .notQuestion, .dismissed:
                EmptyView()
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.opacity(compact ? 0.35 : 0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(card.confidence == "low" ? Color(nsColor: .systemOrange).opacity(0.7) : Color.primary.opacity(0.08))
        )
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var answer: some View {
        if let say = card.say, !say.isEmpty {
            Text(card.isGeneralKnowledge ? "(일반 지식) \(say)" : say)
                .accessibilityLabel(card.isSuggestion ? "말할 거리: \(say)" : say)
                .font(compact ? .callout.weight(.semibold) : .body.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        if !compact {
            ForEach(card.points, id: \.self) { point in
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("·").foregroundStyle(.secondary)
                    Text(point).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        if card.confidence == "low" {
            Text(card.fallbackSay.map { "확신 없음. 이렇게 말해 보세요: “\($0)”" } ?? "확신 없음. 근거를 확인하세요.")
                .font(.caption)
                .foregroundStyle(Color(nsColor: .systemOrange))
                .fixedSize(horizontal: false, vertical: true)
        }
        HStack(spacing: 6) {
            if !card.sources.isEmpty {
                Text("근거 · " + card.sources.prefix(compact ? 1 : 3).map(\.label).joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(card.sources.map { "\($0.label): \($0.text)" }.joined(separator: "\n"))
            } else if card.needsCheck {
                Text("근거 확인 필요").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if !compact, let say = card.say {
                Button("복사") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(say, forType: .string)
                }
                .controlSize(.small)
            }
        }
    }

    private var header: String {
        if card.isSuggestion { return "질문이 없어서 말할 거리를 찾았어요" }
        if card.manual { return "직접 물은 질문" }
        if card.addressedToMe { return "\(speaker) → 나" }
        return speaker == "교수" ? "교수 질문" : "\(speaker) 질문"
    }

    private var askedTime: String? {
        guard let startedAt else { return nil }
        return MeariFormat.timeOfDay(startedAt.addingTimeInterval(card.askedAt))
    }
}

/// 실시간 자막 줄 목록 (패널 5.3 "최근 자막", 시안 E: 지난 줄은 흐리게, 마지막 줄은 진하게).
struct LiveCaptionLines: View {
    let model: AppModel
    var maxLines = 3
    var showsTime = true
    var fontSize: Double = 13

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            let lines = Array(model.liveSegments.suffix(maxLines))
            if lines.isEmpty {
                Text(emptyText)
                    .font(.system(size: fontSize))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(lines.enumerated()), id: \.element.id) { index, segment in
                let isLast = index == lines.count - 1
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if showsTime, let started = model.recordingStartedAt {
                        Text(MeariFormat.timeOfDay(started.addingTimeInterval(segment.start)))
                            .font(.system(size: max(10, fontSize - 2), design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                    let speaker = model.recordingTracks.count > 1 ? model.speakerName(for: segment.track) : ""
                    Text(speaker.isEmpty ? segment.text : "\(speaker)  \(segment.text)")
                        .font(.system(size: fontSize, weight: isLast ? .medium : .regular))
                        .foregroundStyle(isLast ? .primary : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if model.liveActive && (model.isSpeaking || model.livePending > 0) {
                Text("··· 받아 적는 중")
                    .font(.system(size: max(10, fontSize - 2)))
                    .foregroundStyle(.tertiary)
                    .accessibilityLabel("받아 적는 중")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("실시간 자막")
    }

    private var emptyText: String {
        model.liveActive ? "말이 끊길 때마다 1~2초 뒤에 자막이 떠요." : "Groq 키가 없어서 자막 없이 녹음만 하고 있어요."
    }
}

/// HUD (A-04 · 5.4 자막 모드): 오른쪽 아래 작은 창. 자막 2줄 + 질문 카드.
struct HUDView: View {
    let model: AppModel
    let commands: ShellCommands
    let onHeightChange: (CGFloat) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if model.phase == .paused {
                    Image(systemName: "pause.circle.fill").foregroundStyle(.secondary)
                } else {
                    Circle().fill(Color(nsColor: .systemRed)).frame(width: 8, height: 8)
                }
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(MeariFormat.clock(model.elapsed(at: context.date)))
                        .font(.caption.weight(.medium))
                        .monospacedDigit()
                }
                Text("자막").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(Shortcut.hud.label).font(.caption2).foregroundStyle(.tertiary)
                Button {
                    commands.toggleHUD()
                } label: {
                    Image(systemName: "xmark").imageScale(.small)
                }
                .buttonStyle(.borderless)
                .help("자막 창 숨기기 (\(Shortcut.hud.label))")
                .accessibilityLabel("자막 창 숨기기")
            }
            if let card = model.visibleCards.first {
                QuestionCardView(card: card, speaker: model.speakerName(for: card.track).isEmpty ? "상대" : model.speakerName(for: card.track),
                                 startedAt: model.recordingStartedAt, compact: true)
            }
            LiveCaptionLines(model: model, maxLines: 2, showsTime: false, fontSize: model.captionFontSize)
        }
        .padding(14)
        .frame(width: HUDMetrics.width, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeightChange($0) }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }
}

enum HUDMetrics {
    static let width: CGFloat = 400
    static let margin: CGFloat = 20
}
