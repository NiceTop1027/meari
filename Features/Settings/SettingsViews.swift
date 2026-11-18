import MeariKit
import ServiceManagement
import SwiftUI

struct GeneralSettingsView: View {
    @Bindable var model: AppModel
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section {
                Toggle("로그인 시 실행", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in setLaunchAtLogin(enabled) }
                if let loginError {
                    Text(loginError)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Toggle("녹음 중 메뉴바에 경과 시간 표시", isOn: $model.showsElapsedInMenuBar)
            }
            Section("실시간") {
                Toggle("녹음할 때 자막 창 띄우기", isOn: $model.showsHUDWhileRecording)
                LabeledContent("자막 글자 크기") {
                    HStack {
                        Slider(value: $model.captionFontSize, in: 12...28, step: 1)
                            .frame(width: 160)
                        Text("\(Int(model.captionFontSize))pt").monospacedDigit().frame(width: 36, alignment: .trailing)
                    }
                }
                Toggle("질문 도우미 (질문이 나오면 답 힌트 카드)", isOn: $model.assistantEnabled)
                TextField("내 이름·별칭", text: $model.myNames, prompt: Text("예: 길동, 홍길동 (쉼표로 구분)"))
                Text("자막은 Groq 키, 질문 도우미는 NIM 키가 있어야 켜져요. 이름을 넣으면 나를 부르는 질문을 따로 표시해요.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section("단축키") {
                LabeledContent("패널 열기/닫기", value: Shortcut.panel.label)
                LabeledContent("녹음 시작/종료", value: Shortcut.record.label)
                LabeledContent("일시정지/재개", value: Shortcut.pause.label)
                LabeledContent("자막 창 보이기/숨기기", value: Shortcut.hud.label)
                LabeledContent("방금 질문 답해 줘", value: Shortcut.ask.label)
                LabeledContent("메아리에게 묻기", value: Shortcut.search.label)
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            loginError = nil
        } catch {
            loginError = "바꾸지 못했어요: \(error.localizedDescription)"
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}

/// Groq · NIM 키 입력 (A-06 AI 탭, 온보딩 4단계와 같은 칸). 키는 Keychain에만 저장한다.
struct APIKeySettingsView: View {
    /// 키를 저장하면 키를 기다리던 녹음을 전사한다.
    var onSaved: () -> Void = {}

    var body: some View {
        Form {
            Section {
                APIKeyRow(
                    account: .groq,
                    title: "Groq",
                    prompt: "gsk_…",
                    detail: "음성 인식 (whisper-large-v3)",
                    linkTitle: "console.groq.com/keys",
                    link: URL(string: "https://console.groq.com/keys")!,
                    onSaved: onSaved
                )
                APIKeyRow(
                    account: .nim,
                    title: "NVIDIA NIM",
                    prompt: "nvapi-…",
                    detail: "노트 정리·교정 (LLM)",
                    linkTitle: "build.nvidia.com",
                    link: URL(string: "https://build.nvidia.com")!,
                    onSaved: onSaved
                )
            } footer: {
                Text("키는 이 Mac의 키체인에만 저장돼요. 파일이나 로그에는 남기지 않아요.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct APIKeyRow: View {
    let account: KeychainStore.Account
    let title: String
    let prompt: String
    let detail: String
    let linkTitle: String
    let link: URL
    var onSaved: () -> Void = {}

    @State private var draft = ""
    @State private var isStored = false
    @State private var message: String?

    private let store = KeychainStore()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(detail).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if isStored {
                    Label("저장됨", systemImage: "checkmark.circle.fill")
                        .labelStyle(.titleAndIcon)
                        .foregroundStyle(.secondary)
                        .font(.callout)
                }
            }
            HStack {
                SecureField(title, text: $draft, prompt: Text(isStored ? "새 키로 바꾸려면 붙여넣기" : prompt))
                    .labelsHidden()
                    .onSubmit(save)
                Button("저장", action: save)
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if isStored {
                    Button("지우기", role: .destructive, action: remove)
                }
            }
            HStack(spacing: 4) {
                Text("키 발급·확인:")
                Link(linkTitle, destination: link)
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            if let message {
                Text(message).font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .onAppear { isStored = store.contains(account) }
    }

    private func save() {
        let key = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        do {
            try store.save(key, for: account)
            draft = ""
            isStored = true
            message = nil
            onSaved()
        } catch {
            message = "저장하지 못했어요: \(error)"
        }
    }

    private func remove() {
        do {
            try store.delete(account)
            isStored = false
            message = nil
        } catch {
            message = "지우지 못했어요: \(error)"
        }
    }
}
