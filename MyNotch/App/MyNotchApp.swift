import SwiftUI

@main
struct MyNotchApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var loginItem = LoginItem(service: .live)

    var body: some Scene {
        MenuBarExtra("MyNotch", systemImage: "macbook") {
            AppMenu(delegate: delegate, loginItem: loginItem)
        }
        Settings {
            SettingsView(settings: delegate.settings, registry: delegate.registry, loginItem: loginItem, context: delegate.context, hotKeys: delegate.hotKeys)
        }
        // 노치 패널이 키보드를 받는 동안 다른 앱을 끄려고 누른 ⌘Q가 이 앱을 끄지 않게, 종료 메뉴에서 단축키만 뺀다.
        .commands {
            let _ = delegate.settings.language
            CommandGroup(replacing: .appTermination) { QuitButton(title: L10n.tr("MyNotch 종료")) }
        }
    }
}

private struct AppMenu: View {
    let delegate: AppDelegate
    let loginItem: LoginItem
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let _ = delegate.settings.language
        Group {
            if let notch = delegate.notch {
                if notch.geometry == nil {
                    Text(L10n.tr("노치가 있는 화면을 찾지 못했습니다"))
                    Text(L10n.tr("설정… > 일반에서 다른 화면을 고를 수 있습니다", en: "Choose another screen in Settings… > General"))
                }
                // 마우스 없이도 열 수 있는 길이다. 열린 뒤에는 ⌘숫자와 Esc를 쓴다.
                Button(L10n.tr("노치 펼치기")) { notch.click() }.disabled(!notch.isVisible)
                Button(notch.isHidden ? L10n.tr("노치 보이기") : L10n.tr("노치 숨기기")) { notch.isHidden.toggle() }
                if !delegate.context.rules.isEmpty {
                    Toggle(L10n.tr("앱별 탭 전환"), isOn: Binding { !delegate.context.isPaused } set: { delegate.context.isPaused = !$0 })
                }
                Divider()
            }
            LoginItemMenu(loginItem: loginItem)
            Button(L10n.tr("설정…")) {
                openSettings()
                bringSettingsToFront()
            }
            .keyboardShortcut(",")
            Divider()
            QuitButton(title: L10n.tr("MyNotch 종료"))
        }
        .environment(\.locale, delegate.settings.language.locale)
    }
}

private struct QuitButton: View {
    /// 언어를 바꾸면 다시 그려지도록 밖에서 받는다.
    let title: String

    var body: some View {
        Button(title) { NSApp.terminate(nil) }
    }
}

/// Dock에 없는 앱은 창을 열어도 앞으로 나오지 않으므로 직접 올린다.
func bringSettingsToFront() {
    NSApp.activate()
    Task {
        // 창은 다음 이벤트 처리 때 만들어진다.
        try? await Task.sleep(for: .milliseconds(50))
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else { return }
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }
}

func applyDockVisibility(_ showsInDock: Bool) {
    NSApp.setActivationPolicy(showsInDock ? .regular : .accessory)
}

@Observable
final class AppDelegate: NSObject, NSApplicationDelegate {
    let settings: AppSettings
    let registry: ModuleRegistry
    let context: ContextSwitcher
    let hotKeys: HotKeys
    private(set) var notch: NotchController?
    @ObservationIgnored private let notices: NoticeCenter

    /// 테스트 호스트로 실행될 때 실제 앱과 사용자 데이터를 건드리지 않도록 한다.
    private static let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    override init() {
        // 설정과 모듈이 데이터를 읽기 전에 복원한다.
        // 다른 사본이 켜져 있으면 끝나면서 복원한 데이터를 덮을 수 있어 다음 실행으로 미룬다.
        if !Self.isTesting, Self.otherInstances.isEmpty { Self.restoreBackup() }
        notices = NoticeCenter()
        settings = AppSettings(defaults: .standard)
        if !Self.isTesting { L10n.language = settings.language }
        context = ContextSwitcher(defaults: .standard)
        hotKeys = HotKeys(defaults: .standard)
        registry = ModuleRegistry(modules: makeModules(notices: notices), defaults: .standard)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !Self.isTesting else { return }
        if !ensureSingleInstance() { return }

        if settings.showsInDock { applyDockVisibility(true) }
        registry.startAll()
        let notch = NotchController(registry: registry, settings: settings, notices: notices)
        notch.context = context
        notch.start()
        self.notch = notch
        hotKeys.onPress = { [weak self] in self?.pressed($0) }
        hotKeys.start()
    }

    private static var otherInstances: [NSRunningApplication] {
        guard let bundleID = Bundle.main.bundleIdentifier else { return [] }
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).filter { $0.processIdentifier != getpid() }
    }

    private func ensureSingleInstance() -> Bool {
        let myURL = Bundle.main.bundleURL.standardizedFileURL
        let others = Self.otherInstances
        if others.contains(where: { $0.bundleURL?.standardizedFileURL == myURL }) {
            NSApp.terminate(nil)
            return false
        }
        for other in others { other.terminate() }
        return true
    }

    private static func restoreBackup() {
        do {
            guard let settings = try Backup().applyStaged(), let domain = Bundle.main.bundleIdentifier else { return }
            UserDefaults.standard.setPersistentDomain(settings, forName: domain)
        } catch {
            NSLog("%@", "MyNotch: 백업을 복원하지 못함: \(Redactor.redact(error.localizedDescription))")
        }
    }

    private func pressed(_ action: HotKeys.Action) {
        switch action {
        case .notch: notch?.toggle()
        case .launcher:
            (registry.modules.first { $0.id == "workspace" } as? WorkspaceModule)?.focusLauncher()
            notch?.open("workspace")
        default: registry.enabled.forEach { $0.handle(action) }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKeys.stop()
        notch?.stop()
        registry.stopAll()
        ProcessRunner.terminate(ProcessRunner.running)
    }
}
