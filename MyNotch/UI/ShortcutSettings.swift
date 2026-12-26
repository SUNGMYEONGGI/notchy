import SwiftUI
import UniformTypeIdentifiers

struct ShortcutSettings: View {
    let hotKeys: HotKeys
    let registry: ModuleRegistry

    var body: some View {
        Form {
            Section {
                ForEach(actions, id: \.self) { action in
                    LabeledContent(action.title) {
                        VStack(alignment: .trailing, spacing: 2) {
                            HotKeyRecorder(hotKeys: hotKeys, action: action)
                            if hotKeys.failed.contains(action) {
                                Text(L10n.tr("이미 쓰이는 조합이라 등록하지 못했습니다")).font(.caption).foregroundStyle(.red)
                            }
                        }
                    }
                }
            } header: {
                Text(L10n.tr("어디서나 쓰는 단축키"))
            } footer: {
                Text(L10n.tr("⌘, ⌥, ⌃ 중 하나를 포함해야 합니다. 정한 조합만 시스템에 등록하며 다른 키 입력은 읽지 않습니다.")).foregroundStyle(.secondary)
            }
            Section(L10n.tr("노치를 고정했을 때")) {
                LabeledContent(L10n.tr("탭 전환"), value: "⌘1 ~ ⌘9, ⌘0")
                LabeledContent(L10n.tr("닫기"), value: "Esc")
            }
        }
        .formStyle(.grouped)
    }

    private var actions: [HotKeys.Action] {
        HotKeys.Action.allCases.filter { $0 != .launcher || registry.modules.contains { $0.id == "workspace" } }
    }
}

private struct HotKeyRecorder: View {
    let hotKeys: HotKeys
    let action: HotKeys.Action

    var body: some View {
        HStack(spacing: 6) {
            KeyRecorder(title: hotKeys.combos[action]?.title ?? L10n.tr("단축키 정하기")) { hotKeys.set($0, for: action) }
            .accessibilityLabel(L10n.tr("%@ 단축키", action.title))
            .accessibilityValue(hotKeys.combos[action]?.title ?? L10n.tr("없음"))
            if hotKeys.combos[action] != nil {
                Button(L10n.tr("지우기"), systemImage: "xmark.circle.fill") { hotKeys.set(nil, for: action) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// 누른 키 조합 하나를 받는 버튼.
struct KeyRecorder: View {
    let title: String
    let onRecord: (KeyCombo) -> Void
    @State private var monitor: Any?
    /// 키를 기다리는 버튼은 하나뿐이다. 둘이 기다리면 누른 키가 엉뚱한 단축키에 들어간다.
    private static var cancelActive: (() -> Void)?

    var body: some View {
        Button { monitor == nil ? record() : finish() } label: {
            Text(monitor != nil ? L10n.tr("키를 누르세요 (Esc 취소)") : title).frame(minWidth: 130)
        }
        .onDisappear(perform: finish)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in finish() }
    }

    private func record() {
        Self.cancelActive?()
        Self.cancelActive = finish
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53, event.modifierFlags.isDisjoint(with: KeyCombo.allowed) {
                finish()
            } else if let combo = KeyCombo(event: event) {
                onRecord(combo)
                finish()
            } else {
                NSSound.beep()
            }
            return nil
        }
    }

    private func finish() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

struct ContextSettings: View {
    @Bindable var context: ContextSwitcher
    let registry: ModuleRegistry

    var body: some View {
        Form {
            Section {
                Toggle(L10n.tr("앱에 맞춰 탭 바꾸기"), isOn: Binding { !context.isPaused } set: { context.isPaused = !$0 })
                Picker(L10n.tr("항상 이 탭으로 열기"), selection: $context.pinnedID) {
                    Text(L10n.tr("고정 안 함")).tag(String?.none)
                    ForEach(registry.enabled, id: \.id) { Text($0.title).tag(Optional($0.id)) }
                }
            } footer: {
                Text(L10n.tr("탭을 고정하면 아래 규칙은 쓰지 않습니다. 직접 고른 탭은 다른 앱으로 옮길 때까지 유지됩니다.")).foregroundStyle(.secondary)
            }
            Section(L10n.tr("앱별 탭")) {
                ForEach(context.rules) { rule in
                    HStack {
                        Picker(selection: Binding { rule.moduleID } set: { context.set($0, for: rule.bundleID) }) {
                            ForEach(registry.modules, id: \.id) { Text($0.title).tag($0.id) }
                        } label: {
                            Text(verbatim: Self.name(rule.bundleID))
                        }
                        Button(L10n.tr("규칙 삭제"), systemImage: "minus.circle") { context.remove(rule.bundleID) }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                    }
                }
                Menu(L10n.tr("앱 추가")) {
                    ForEach(candidates, id: \.self) { id in Button(Self.name(id)) { add(id) } }
                    Divider()
                    Button(L10n.tr("다른 앱 선택…"), action: choose)
                }
                .fixedSize()
            }
        }
        .formStyle(.grouped)
    }

    private var candidates: [String] {
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.bundleIdentifier)
        return Set(running).subtracting(context.rules.map(\.bundleID)).subtracting([Bundle.main.bundleIdentifier ?? ""])
            .sorted { Self.name($0).localizedStandardCompare(Self.name($1)) == .orderedAscending }
    }

    private func add(_ bundleID: String) {
        guard let module = registry.enabled.first else { return }
        context.set(module.id, for: bundleID)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(filePath: "/Applications")
        panel.begin { response in
            guard response == .OK, let id = panel.url.flatMap({ Bundle(url: $0)?.bundleIdentifier }) else { return }
            add(id)
        }
    }

    static func name(_ bundleID: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            .map { FileManager.default.displayName(atPath: $0.path) } ?? bundleID
    }
}
