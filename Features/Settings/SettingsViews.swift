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
            Section("단축키") {
                LabeledContent("패널 열기/닫기", value: Shortcut.panel.label)
                LabeledContent("녹음 시작/종료", value: Shortcut.record.label)
                LabeledContent("일시정지/재개", value: Shortcut.pause.label)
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
