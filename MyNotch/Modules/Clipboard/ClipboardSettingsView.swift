import SwiftUI
import UniformTypeIdentifiers

struct ClipboardSettingsView: View {
    @Bindable var module: ClipboardModule
    @State private var picksApp = false
    @State private var pickError: String?
    @State private var confirmsErase = false

    var body: some View {
        Form {
            Section {
                Toggle(L10n.tr("기록 일시 중지"), isOn: $module.isPaused)
                Picker(L10n.tr("보존 기간"), selection: $module.retentionDays) {
                    ForEach([1, 7, 30, 90], id: \.self) {
                        Text(verbatim: $0 == 1 && L10n.isEnglish ? "1 day" : L10n.tr("%lld일", en: "%lld days", $0))
                    }
                }
                Picker(L10n.tr("최대 개수"), selection: $module.maxCount) {
                    ForEach([50, 100, 200, 500], id: \.self) { Text(verbatim: L10n.tr("%lld개", $0)) }
                }
                Picker(L10n.tr("항목당 최대 크기"), selection: $module.maxTextBytes) {
                    ForEach([10_000, 100_000, 500_000], id: \.self) { Text(verbatim: "\($0 / 1000)KB") }
                }
            } footer: {
                note(L10n.tr("기간이나 개수를 줄이면 넘치는 기록을 바로 지웁니다. 고정한 항목은 지우지 않습니다. 고정하지 않은 텍스트는 모두 합쳐 5MB까지만 저장합니다."))
            }

            Section {
                Button(L10n.tr("기록 모두 지우기…"), role: .destructive) { confirmsErase = true }
                    .confirmationDialog(L10n.tr("클립보드 기록을 모두 지울까요?"), isPresented: $confirmsErase) {
                        Button(L10n.tr("모두 지우기"), role: .destructive, action: module.eraseAll)
                        Button(L10n.tr("취소"), role: .cancel) {}
                    } message: {
                        Text(verbatim: L10n.tr("고정한 항목과 이미지도 지우며 되돌릴 수 없습니다. 스니펫은 남습니다."))
                    }
            } footer: {
                note(L10n.tr("클립보드 모듈을 끄면 남은 기록은 기간이 지나도 지워지지 않고, 다시 켤 때 정리됩니다. 남기지 않으려면 끄기 전에 모두 지워 주세요."))
            }

            Section {
                Toggle(L10n.tr("민감 정보로 보이면 기록하지 않기"), isOn: $module.skipsSecrets)
            } footer: {
                note(L10n.tr("카드 번호, 개인 키, 일부 토큰 형식만 찾는 보조 기능입니다. 비밀번호를 비롯한 대부분의 민감 정보는 걸러 내지 못하므로 제외할 앱과 일시 중지를 함께 써 주세요."))
            }

            Section {
                Toggle(L10n.tr("이미지도 기록"), isOn: $module.recordsImages)
                Picker(L10n.tr("최대 이미지 개수"), selection: $module.maxImageCount) {
                    ForEach([10, 20, 50], id: \.self) { Text(verbatim: L10n.tr("%lld개", $0)) }
                }
                Picker(L10n.tr("이미지당 최대 크기"), selection: $module.maxImageBytes) {
                    ForEach([2_000_000, 5_000_000, 10_000_000], id: \.self) { Text(verbatim: "\($0 / 1_000_000)MB") }
                }
            } footer: {
                note(L10n.tr("꺼도 이미 기록한 이미지는 보존 기간까지 남습니다. 이미지 속 민감 정보는 찾지 못합니다."))
            }

            Section {
                ForEach(module.excludedApps, id: \.self) { app in
                    HStack {
                        Text(verbatim: AppName.of(app)).lineLimit(1)
                        Spacer()
                        Button(L10n.tr("제외 목록에서 빼기"), systemImage: "minus.circle") {
                            module.excludedApps.removeAll { $0 == app }
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                    }
                }
                HStack {
                    Menu(L10n.tr("실행 중인 앱 추가")) {
                        ForEach(runningApps, id: \.self) { app in
                            Button(AppName.of(app)) { exclude(app) }
                        }
                    }
                    Button(L10n.tr("앱 선택…")) { picksApp = true }
                }
                if let pickError { Text(verbatim: pickError).foregroundStyle(.red) }
            } header: {
                Text(verbatim: L10n.tr("기록하지 않을 앱"))
            } footer: {
                note(L10n.tr("복사한 순간 맨 앞에 있던 앱으로 판단합니다. 메뉴 막대 앱이나 브라우저 확장 프로그램에서 복사한 내용은 앞에 있던 다른 앱의 것으로 보일 수 있습니다. 이미 기록한 항목은 지우지 않습니다. 설치되지 않은 앱은 식별자로 표시합니다."))
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $picksApp, allowedContentTypes: [.application]) { result in
            switch result {
            case .success(let url):
                if let id = Bundle(url: url)?.bundleIdentifier { exclude(id) } else { pickError = L10n.tr("이 앱의 식별자를 읽지 못했습니다") }
            case .failure:
                pickError = L10n.tr("앱을 선택하지 못했습니다")
            }
        }
    }

    private var runningApps: [String] {
        Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.bundleIdentifier))
            .subtracting(module.excludedApps)
            .sorted { AppName.of($0).localizedStandardCompare(AppName.of($1)) == .orderedAscending }
    }

    private func exclude(_ app: String) {
        pickError = nil
        if !module.excludedApps.contains(app) { module.excludedApps.append(app) }
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text).font(.caption).foregroundStyle(.secondary)
    }
}
