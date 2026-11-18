import MeariKit
import SwiftUI

/// "메아리에게 묻기" 창 (M-02). 답 문장 끝의 근거 칩을 누르면 그 강의의 그 순간을 연다.
struct AskView: View {
    @Bindable var ask: AskModel
    let openSource: (AskDocument) -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 22) {
                        if ask.turns.isEmpty {
                            AskEmptyState { ask.ask($0) }
                        }
                        ForEach(ask.turns) { turn in
                            AskTurnView(turn: turn, openSource: openSource) { ask.retry(turn) }
                                .id(turn.id)
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: ask.turns.last?.state) {
                    if let last = ask.turns.last?.id {
                        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(last, anchor: .bottom) }
                    }
                }
            }
            Divider()
            input
        }
        .frame(minWidth: 480, minHeight: 420)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Picker("범위", selection: $ask.scopeLectureID) {
                Text("전체 강의").tag(Lecture.ID?.none)
                if let id = ask.scopeLectureID, let title = ask.scopeTitle {
                    Text("이 강의: \(title)").tag(Lecture.ID?.some(id))
                }
            }
            .labelsHidden()
            .fixedSize()
            Spacer()
            Button("새 대화", systemImage: "square.and.pencil") { ask.clear() }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .disabled(ask.turns.isEmpty || ask.isBusy)
                .help("새 대화")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var input: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("지난 강의에서 묻기…", text: $ask.draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .lineLimit(1...4)
                .onSubmit { ask.ask(ask.draft) }
            Button {
                ask.ask(ask.draft)
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 22))
            }
            .buttonStyle(.borderless)
            .keyboardShortcut(.return, modifiers: [.command])
            .disabled(ask.isBusy || ask.draft.trimmingCharacters(in: .whitespaces).isEmpty)
            .help("묻기 (Enter)")
            .accessibilityLabel("묻기")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

private struct AskEmptyState: View {
    let ask: (String) -> Void
    private let examples = ["지난주에 시험 범위 뭐라고 했지?", "과제 마감 언제였어?", "타임 퀀텀이 작으면 어떻게 돼?"]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("지난 강의에 대해 물어보세요")
                .font(.headline)
            Text("녹음한 강의의 스크립트와 노트에서 근거를 찾아 답해요. 문장 끝 시각을 누르면 그 순간을 들을 수 있어요.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(examples, id: \.self) { example in
                Button(example) { ask(example) }
                    .buttonStyle(.link)
                    .font(.callout)
            }
        }
        .padding(.top, 20)
    }
}

private struct AskTurnView: View {
    let turn: AskModel.Turn
    let openSource: (AskDocument) -> Void
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "person.crop.circle").foregroundStyle(.secondary).accessibilityHidden(true)
                Text(turn.question)
                    .font(.system(size: 15, weight: .semibold))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let scope = turn.scopeTitle {
                Text("범위: \(scope)").font(.caption).foregroundStyle(.tertiary)
            }
            switch turn.state {
            case .thinking:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(turn.sourceCount > 0 ? "기록 \(turn.sourceCount)곳을 읽고 답하는 중…" : "답하는 중…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            case .answered:
                if let answer = turn.answer {
                    AskAnswerView(answer: answer, openSource: openSource)
                }
            case .failed:
                HStack {
                    Text(turn.error ?? "답하지 못했어요").font(.callout).foregroundStyle(.secondary)
                    Button("다시", action: retry).controlSize(.small)
                }
            }
        }
    }
}

private struct AskAnswerView: View {
    let answer: AskAnswer
    let openSource: (AskDocument) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(Self.attributed(answer))
                .font(.system(size: 14))
                .lineSpacing(3)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .environment(\.openURL, OpenURLAction { url in
                    guard url.scheme == "meari-source", let n = Int(url.host() ?? ""),
                          let source = answer.sources.first(where: { $0.number == n }) else { return .systemAction }
                    openSource(source.document)
                    return .handled
                })
            if answer.needsCheck {
                Label("답에 나온 숫자를 근거에서 찾지 못했어요. 근거를 눌러 확인하세요.", systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(Color(nsColor: .systemOrange))
            }
            let cited = Array(answer.sources.filter { answer.cited.contains($0.number) }.prefix(5))
            if !cited.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("근거").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(cited) { source in
                        Button {
                            openSource(source.document)
                        } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(source.document.chip)
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(Color.accentColor.opacity(0.10), in: Capsule())
                                    .foregroundStyle(Color.accentColor)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(source.document.lectureTitle).font(.caption.weight(.medium))
                                    Text(source.document.text)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("\(source.document.label) 열기")
                    }
                }
                .padding(10)
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            Text("\(answer.model) · \(String(format: "%.1f", answer.latency))초")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    /// 답 안의 [n]을 근거 칩 링크로 바꾼다. 붙어 있는 인용은 칩 2개까지만 보이고 나머지는 "+n"으로 접는다.
    static func attributed(_ answer: AskAnswer) -> AttributedString {
        let text = answer.text
        guard let regex = try? NSRegularExpression(pattern: #"(?:\s*\[\d{1,2}\])+"#) else { return AttributedString(text) }
        var result = AttributedString()
        var cursor = text.startIndex
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let whole = Range(match.range, in: text) else { continue }
            result += AttributedString(String(text[cursor..<whole.lowerBound]))
            cursor = whole.upperBound
            // 이 자리의 번호들 → 같은 칩 글자는 하나만
            var seenChips: Set<String> = []
            let sources = AskEngine.citationNumbers(in: String(text[whole])).compactMap { n in
                answer.sources.first { $0.number == n }
            }.filter { seenChips.insert($0.document.chip).inserted }
            for source in sources.prefix(2) {
                var chip = AttributedString(" \(source.document.chip) ")
                chip.link = URL(string: "meari-source://\(source.number)")
                chip.font = .system(size: 11, weight: .medium, design: .monospaced)
                chip.foregroundColor = .accentColor
                chip.backgroundColor = Color.accentColor.opacity(0.10)
                result += AttributedString(" ") + chip
            }
            if sources.count > 2 {
                var more = AttributedString(" +\(sources.count - 2)")
                more.font = .system(size: 11)
                more.foregroundColor = .secondary
                result += more
            }
        }
        result += AttributedString(String(text[cursor...]))
        return result
    }
}
