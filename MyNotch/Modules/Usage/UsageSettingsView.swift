import SwiftUI
import UniformTypeIdentifiers

struct UsageSettingsView: View {
    @Bindable var module: UsageModule
    @State private var picksApp = false
    @State private var pickError: String?
    @State private var confirmsErase = false
    /// 지울 기록이 있어 확인을 기다리는 보존 기간.
    @State private var shorterRetention: Int?

    var body: some View {
        Form {
            Section {
                Toggle(L10n.tr("앱 사용 시간 기록"), isOn: $module.isRecording)
                Picker(L10n.tr("자리 비움으로 볼 시간"), selection: $module.idleMinutes) {
                    ForEach(UsageModule.idleChoices, id: \.self) { Text(verbatim: L10n.tr("입력 없이 %lld분", $0)) }
                }
            } footer: {
                note(L10n.tr("맨 앞에 있는 앱의 식별자와 하루 사용 시간만 저장합니다. 창 제목, 화면 내용, 입력한 글자는 읽지 않습니다. 입력이 이 시간만큼 없으면 마지막 입력 뒤는 세지 않으므로, 영상을 보거나 회의를 듣기만 하는 시간도 빠집니다. 그런 시간까지 세려면 값을 늘려 주세요. 화면이 꺼지거나 잠겼을 때와 잠자기 중에는 세지 않습니다."))
            }

            Section {
                ForEach(module.excludedApps, id: \.self) { app in
                    HStack {
                        Text(verbatim: AppName.of(app)).lineLimit(1)
                        Spacer()
                        Button(L10n.tr("제외 목록에서 빼기"), systemImage: "minus.circle") { module.excludedApps.removeAll { $0 == app } }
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
                note(L10n.tr("이미 기록한 시간은 지우지 않습니다."))
            }

            Section {
                Toggle(L10n.tr("AI 토큰 사용량 보기", en: "Show AI token usage"), isOn: $module.readsTokens)
                Toggle(L10n.tr("계정의 남은 한도 보기", en: "Show what is left on your accounts"), isOn: $module.readsLimits).disabled(!module.readsTokens)
            } header: {
                Text(verbatim: "AI")
            } footer: {
                note(L10n.tr("AI 화면을 보는 동안 Claude Code와 Codex가 이 Mac에 남긴 기록 파일에서 날짜, 모델 이름, 토큰 수만 꺼냅니다. 대화 내용은 저장하거나 보내지 않습니다. 남은 한도는 설치된 claude와 codex를 5분마다 잠깐 실행해 물어보며, 다른 기기에서 쓴 양까지 더한 값입니다. 두 프로그램이 스스로 로그인해 인터넷에 연결하고, MyNotch는 로그인 정보를 읽지 않습니다.", en: "While the AI view is open, MyNotch takes only dates, model names, and token counts from the files Claude Code and Codex keep on this Mac. It never stores or sends your conversations. For the limits it briefly runs the installed claude and codex every 5 minutes, and the answer includes your other devices. Those programs sign in and connect to the internet themselves; MyNotch never reads your sign-in."))
            }

            Section {
                Picker(L10n.tr("보존 기간"), selection: retention) {
                    ForEach(UsageModule.retentionChoices, id: \.self) { Text(verbatim: L10n.tr("%lld일", en: "%lld days", $0)) }
                }
                .confirmationDialog(L10n.tr("오래된 기록을 지울까요?"), isPresented: isShortening, presenting: shorterRetention) { days in
                    Button(L10n.tr("%lld일보다 오래된 기록 지우기", days), role: .destructive) { module.log.retentionDays = days }
                    Button(L10n.tr("취소"), role: .cancel) {}
                } message: { _ in
                    Text(verbatim: L10n.tr("되돌릴 수 없습니다."))
                }
                Button(L10n.tr("전체를 CSV로 내보내기…"), action: export).disabled(module.log.days.isEmpty)
                Button(L10n.tr("기록 모두 지우기…"), role: .destructive) { confirmsErase = true }
                    .confirmationDialog(L10n.tr("사용 기록을 모두 지울까요?"), isPresented: $confirmsErase) {
                        Button(L10n.tr("모두 지우기"), role: .destructive, action: module.eraseAll)
                        Button(L10n.tr("취소"), role: .cancel) {}
                    } message: {
                        Text(verbatim: L10n.tr("집중 시간, 완료한 할 일 수, 앱 사용 시간을 지우며 되돌릴 수 없습니다. 할 일 목록은 그대로 남습니다."))
                    }
            } header: {
                Text(verbatim: L10n.tr("보관한 기록"))
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if let problem = module.log.problem { Text(verbatim: problem).font(.caption).foregroundStyle(.red) }
                    note(L10n.tr("기간이 지난 기록은 파일에서 지웁니다. 하루치만 지우려면 노치의 일간 화면을 쓰세요. 집중 시간과 완료한 할 일 수는 이 모듈을 꺼도 타이머와 할 일을 쓰는 동안 계속 쌓이며, 제목은 저장하지 않습니다."))
                }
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

    private var retention: Binding<Int> {
        Binding { module.log.retentionDays } set: { days in
            if module.log.days.contains(where: { module.log.isExpired($0, keeping: days) }) {
                shorterRetention = days
            } else {
                module.log.retentionDays = days
            }
        }
    }

    private var isShortening: Binding<Bool> { Binding { shorterRetention != nil } set: { if !$0 { shorterRetention = nil } } }

    private var runningApps: [String] {
        Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.bundleIdentifier))
            .subtracting(module.excludedApps)
            .sorted { AppName.of($0).localizedStandardCompare(AppName.of($1)) == .orderedAscending }
    }

    private func exclude(_ app: String) {
        pickError = nil
        if !module.excludedApps.contains(app) { module.excludedApps.append(app) }
    }

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = L10n.tr("MyNotch 사용 기록.csv")
        panel.begin { [module] response in
            guard response == .OK, let url = panel.url else { return }
            Task { await module.export(to: url) }
        }
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text).font(.caption).foregroundStyle(.secondary)
    }
}
