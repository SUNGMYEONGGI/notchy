import SwiftUI

struct SettingsView: View {
    enum Pane: Hashable {
        case general, modules, appearance, context, shortcuts, data
        case module(String)
    }

    let settings: AppSettings
    let registry: ModuleRegistry
    let loginItem: LoginItem
    let context: ContextSwitcher
    let hotKeys: HotKeys
    @State var pane: Pane? = .general

    var body: some View {
        NavigationSplitView {
            List(selection: $pane) {
                Label(L10n.tr("일반"), systemImage: "gearshape").tag(Pane.general)
                Label(L10n.tr("모듈"), systemImage: "square.grid.2x2").tag(Pane.modules)
                Label(L10n.tr("외형"), systemImage: "paintbrush").tag(Pane.appearance)
                Label(L10n.tr("앱별 탭"), systemImage: "macwindow.on.rectangle").tag(Pane.context)
                Label(L10n.tr("단축키"), systemImage: "keyboard").tag(Pane.shortcuts)
                Label(L10n.tr("데이터"), systemImage: "externaldrive").tag(Pane.data)
                if !configurable.isEmpty {
                    Section(L10n.tr("모듈 설정")) {
                        ForEach(configurable, id: \.id) { module in
                            Label(module.title, systemImage: module.symbol).tag(Pane.module(module.id))
                        }
                    }
                }
            }
            .navigationSplitViewColumnWidth(180)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            detail
        }
        .frame(width: 680, height: 460)
        .id(settings.language)
        .environment(\.locale, settings.language.locale)
    }

    /// 꺼진 모듈은 데이터를 읽지 않은 상태라 설정도 보여 주지 않는다.
    private var configurable: [any NotchModule] { registry.enabled.filter { $0.settingsView != nil } }

    @ViewBuilder
    private var detail: some View {
        switch pane {
        case .general, nil:
            GeneralSettings(settings: settings, loginItem: loginItem, registry: registry).navigationTitle(L10n.tr("일반"))
        case .modules:
            ModuleSettings(registry: registry).navigationTitle(L10n.tr("모듈"))
        case .appearance:
            AppearanceSettings(settings: settings).navigationTitle(L10n.tr("외형"))
        case .context:
            ContextSettings(context: context, registry: registry).navigationTitle(L10n.tr("앱별 탭"))
        case .shortcuts:
            ShortcutSettings(hotKeys: hotKeys, registry: registry).navigationTitle(L10n.tr("단축키"))
        case .data:
            DataSettings().navigationTitle(L10n.tr("데이터"))
        case .module(let id):
            if let module = configurable.first(where: { $0.id == id }), let view = module.settingsView {
                view.id(id).navigationTitle(module.title)
            } else {
                ContentUnavailableView(L10n.tr("꺼진 모듈입니다"), systemImage: "square.dashed", description: Text(L10n.tr("모듈 화면에서 다시 켤 수 있습니다")))
            }
        }
    }
}

private struct GeneralSettings: View {
    @Bindable var settings: AppSettings
    let loginItem: LoginItem
    let registry: ModuleRegistry

    var body: some View {
        Form {
            Section(L10n.tr("실행")) {
                Picker(L10n.tr("언어"), selection: $settings.language) {
                    ForEach(AppLanguage.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                LoginItemMenu(loginItem: loginItem)
                Toggle(L10n.tr("Dock에 표시"), isOn: $settings.showsInDock)
            }
            Section {
                Picker(L10n.tr("표시할 화면", en: "Show on"), selection: $settings.screenChoice) {
                    ForEach(ScreenChoice.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Toggle(L10n.tr("접힌 상태에 정보 표시"), isOn: $settings.showsCompact)
                    .onChange(of: settings.showsCompact) {
                        // 꺼 둔 동안에는 커버와 가사를 받지 않으므로 켜면 바로 다시 읽는다.
                        registry.enabled.lazy.compactMap { $0 as? MediaModule }.first?.player.refresh(askUser: false)
                    }
                delay(L10n.tr("펼치기 전 대기"), $settings.openDelay)
                delay(L10n.tr("닫기 전 대기"), $settings.closeDelay)
            } header: {
                Text(L10n.tr("노치"))
            } footer: {
                Text(L10n.tr(
                    "고른 화면에 노치가 없으면 메뉴 막대 아래에 알약으로 표시합니다. 포인터가 있는 화면은 앱이나 Space를 바꿀 때와 단축키로 열 때 다시 고릅니다.",
                    en: "On a screen without a notch, MyNotch appears as a pill below the menu bar. The screen with the pointer is chosen again when you switch apps or Spaces, or open MyNotch with a shortcut."))
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle(L10n.tr("전체화면에서 숨기기"), isOn: $settings.hidesInFullScreen)
                Toggle(L10n.tr("화면 공유와 녹화에서 제외 요청"), isOn: $settings.hidesFromCapture)
            } header: {
                Text(L10n.tr("숨기기"))
            } footer: {
                Text(L10n.tr("제외 요청은 보장되지 않습니다. 캡처하는 앱과 macOS 버전에 따라 노치 내용이 그대로 보일 수 있고, MyNotch는 화면 공유가 시작됐는지 알 수 없습니다. 확실히 가리려면 공유하기 전에 메뉴 막대의 MyNotch 메뉴에서 \"노치 숨기기\"를 누르세요."))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { loginItem.refresh() }
        // 시스템 설정에서 로그인 항목을 바꾸고 돌아온 경우.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginItem.refresh()
        }
        .onChange(of: settings.showsInDock) { _, showsInDock in
            applyDockVisibility(showsInDock)
            // Dock에서 빠질 때 앱이 비활성화되면서 설정 창이 뒤로 밀린다.
            bringSettingsToFront()
        }
    }

    private func delay(_ title: String, _ value: Binding<Double>) -> some View {
        LabeledContent(title) {
            HStack {
                Slider(value: value, in: AppSettings.delayRange, step: 0.05) { Text(title) }
                    .labelsHidden()
                Text(L10n.tr("%.2f초", value.wrappedValue))
                    .monospacedDigit()
                    .frame(width: 48, alignment: .trailing)
            }
            .frame(width: 240)
        }
    }
}

private struct ModuleSettings: View {
    let registry: ModuleRegistry
    @State private var selection: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            List(selection: $selection) {
                ForEach(registry.modules, id: \.id) { module in
                    Toggle(isOn: isEnabled(module.id)) {
                        Label(module.title, systemImage: module.symbol)
                    }
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
                .onMove { registry.move(from: $0, to: $1) }
            }
            .onKeyPress(.space) {
                guard let selection else { return .ignored }
                isEnabled(selection).wrappedValue.toggle()
                return .handled
            }
            HStack {
                Button(L10n.tr("위로")) { moveSelection(by: -1) }
                    .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                    .disabled(!canMove(by: -1))
                Button(L10n.tr("아래로")) { moveSelection(by: 1) }
                    .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                    .disabled(!canMove(by: 1))
                Spacer()
                Text(L10n.tr("끌어서 순서 변경 · 선택 후 스페이스로 켜고 끄기, ⌥⌘↑↓로 이동"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
    }

    private func isEnabled(_ id: String) -> Binding<Bool> {
        Binding { registry.isEnabled(id) } set: { registry.setEnabled(id, $0) }
    }

    private var selectedIndex: Int? { registry.modules.firstIndex { $0.id == selection } }

    private func canMove(by step: Int) -> Bool {
        selectedIndex.map { registry.modules.indices.contains($0 + step) } ?? false
    }

    private func moveSelection(by step: Int) {
        guard let index = selectedIndex, canMove(by: step) else { return }
        // onMove와 같은 규칙: 아래로 옮길 때는 빠질 자리까지 세어 한 칸 더 뒤를 가리킨다.
        registry.move(from: [index], to: step > 0 ? index + 2 : index - 1)
    }
}

private struct AppearanceSettings: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Picker(L10n.tr("펼친 크기"), selection: $settings.panelSize) {
                    ForEach(PanelSize.allCases, id: \.self) { Text($0.title) }
                }
                .pickerStyle(.segmented)
            } footer: {
                Text(L10n.tr("패널을 키우면 모듈 화면도 함께 커집니다. 둘레 여백은 같습니다.")).foregroundStyle(.secondary)
            }
            Picker(L10n.tr("강조 색"), selection: $settings.accent) {
                ForEach(AccentChoice.allCases, id: \.self) { choice in
                    Label {
                        Text(choice.title)
                    } icon: {
                        Image(systemName: "circle.fill").foregroundStyle(choice.color(for: "media"))
                    }
                }
            }
            Section {
                Toggle(L10n.tr("노치 캐릭터 표시", en: "Show the notch character"), isOn: $settings.showsCharacter)
            } footer: {
                Text(L10n.tr(
                    "알림, 타이머, 파일 놓기, 빈 화면에 기호 대신 노치의 눈이 나타납니다.",
                    en: "The notch shows its eyes instead of an icon in alerts, the timer, file drops, and empty screens."))
                    .foregroundStyle(.secondary)
            }
            Section {
                Picker(L10n.tr("애니메이션 속도"), selection: $settings.animationSpeed) {
                    ForEach(AnimationSpeed.allCases, id: \.self) { Text($0.title) }
                }
                .pickerStyle(.segmented)
            } footer: {
                Text(L10n.tr("시스템 설정의 \"동작 줄이기\"가 켜져 있으면 애니메이션을 쓰지 않습니다.")).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
