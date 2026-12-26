import AppKit
import Carbon.HIToolbox

/// 다른 앱을 쓰는 중에도 동작하는 단축키. 키 입력을 엿보지 않고 정한 조합만 시스템에 등록하므로 권한이 필요 없다.
struct KeyCombo: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt
    /// 등록할 때의 자판에서 보이는 글자. 예: "Space", "K".
    var key: String

    static let allowed: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    init(keyCode: UInt32, modifiers: NSEvent.ModifierFlags, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers.intersection(Self.allowed).rawValue
        self.key = key
    }

    /// ⌘, ⌥, ⌃ 중 하나는 있어야 평소 글자 입력을 가로채지 않는다.
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(Self.allowed)
        guard !flags.isDisjoint(with: [.command, .option, .control]) else { return nil }
        // 한글 자판에서도 영문 글자를 얻으려고 ⌘를 누른 것으로 본다.
        let typed = event.characters(byApplyingModifiers: .command) ?? ""
        let key = Self.names[Int(event.keyCode)] ?? typed.uppercased()
        guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        self.init(keyCode: UInt32(event.keyCode), modifiers: flags, key: key)
    }

    var flags: NSEvent.ModifierFlags { .init(rawValue: modifiers) }

    var title: String {
        let symbols: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return symbols.filter { flags.contains($0.0) }.map(\.1).joined() + key
    }

    fileprivate var carbonModifiers: UInt32 {
        let keys: [(NSEvent.ModifierFlags, Int)] = [(.command, cmdKey), (.option, optionKey), (.control, controlKey), (.shift, shiftKey)]
        return keys.filter { flags.contains($0.0) }.reduce(0) { $0 | UInt32($1.1) }
    }

    private static let names: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_Escape: "Esc",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Home: "↖", kVK_End: "↘",
        kVK_PageUp: "⇞", kVK_PageDown: "⇟", kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]
}

@Observable
final class HotKeys {
    enum Action: String, CaseIterable {
        case notch, launcher, volumeUp, volumeDown, mute, microphone, plainText
        var title: String {
            switch self {
            case .notch: L10n.tr("노치 펼치기·닫기")
            case .launcher: L10n.tr("실행기 열기")
            case .volumeUp: L10n.tr("볼륨 올리기", en: "Volume Up")
            case .volumeDown: L10n.tr("볼륨 내리기", en: "Volume Down")
            case .mute: L10n.tr("음소거 켜기·끄기", en: "Toggle Mute")
            case .microphone: L10n.tr("마이크 끄기·켜기", en: "Toggle Microphone")
            case .plainText: L10n.tr("클립보드 서식 지우기", en: "Strip Clipboard Formatting")
            }
        }
    }

    private(set) var combos: [Action: KeyCombo] = [:]
    /// 다른 앱이 이미 쓰는 등의 이유로 등록하지 못한 동작.
    private(set) var failed: Set<Action> = []

    @ObservationIgnored var onPress: (Action) -> Void = { _ in }
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let register: (Action, KeyCombo) -> (() -> Void)?
    @ObservationIgnored private var unregister: [Action: () -> Void] = [:]
    @ObservationIgnored private var isRunning = false

    /// `register`는 해제 함수를 돌려주고, 실패하면 `nil`을 돌려준다.
    init(defaults: UserDefaults, register: @escaping (Action, KeyCombo) -> (() -> Void)? = { CarbonHotKeys.shared.register($0, $1) }) {
        self.defaults = defaults
        self.register = register
        for action in Action.allCases {
            combos[action] = defaults.data(forKey: Self.key(action)).flatMap { try? JSONDecoder().decode(KeyCombo.self, from: $0) }
        }
    }

    func start() {
        isRunning = true
        CarbonHotKeys.shared.onPress = { [weak self] in self?.onPress($0) }
        for action in Action.allCases { activate(action) }
    }

    func stop() {
        isRunning = false
        unregister.values.forEach { $0() }
        unregister = [:]
    }

    /// 같은 조합을 두 동작에 쓰면 새로 정한 쪽만 남긴다.
    func set(_ combo: KeyCombo?, for action: Action) {
        if let combo, let other = combos.first(where: { $0.key != action && $0.value.keyCode == combo.keyCode && $0.value.modifiers == combo.modifiers })?.key {
            set(nil, for: other)
        }
        combos[action] = combo
        defaults.set(combo.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.key(action))
        activate(action)
    }

    private func activate(_ action: Action) {
        unregister.removeValue(forKey: action)?()
        failed.remove(action)
        guard isRunning, let combo = combos[action] else { return }
        if let undo = register(action, combo) { unregister[action] = undo } else { failed.insert(action) }
    }

    private static func key(_ action: Action) -> String { "hotkey.\(action.rawValue)" }
}

/// Carbon의 전역 단축키 API. 이 용도로는 지금도 공개된 유일한 API다.
private final class CarbonHotKeys {
    static let shared = CarbonHotKeys()
    var onPress: (HotKeys.Action) -> Void = { _ in }
    private var isInstalled = false
    private static let signature = OSType(0x4D4E_4F54) // MNOT

    func register(_ action: HotKeys.Action, _ combo: KeyCombo) -> (() -> Void)? {
        guard install() else { return nil }
        var reference: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.signature, id: UInt32(HotKeys.Action.allCases.firstIndex(of: action)!))
        let status = RegisterEventHotKey(combo.keyCode, combo.carbonModifiers, id, GetEventDispatcherTarget(), 0, &reference)
        guard status == noErr, let reference else { return nil }
        return { UnregisterEventHotKey(reference) }
    }

    private func install() -> Bool {
        guard !isInstalled else { return true }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        isInstalled = InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
            var id = EventHotKeyID()
            let status = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                MemoryLayout<EventHotKeyID>.size, nil, &id)
            // 이벤트는 메인 스레드의 이벤트 루프에서만 온다.
            return MainActor.assumeIsolated {
                guard status == noErr, id.signature == CarbonHotKeys.signature, HotKeys.Action.allCases.indices.contains(Int(id.id)) else {
                    return OSStatus(eventNotHandledErr)
                }
                CarbonHotKeys.shared.onPress(HotKeys.Action.allCases[Int(id.id)])
                return noErr
            }
        }, 1, &type, nil, nil) == noErr
        return isInstalled
    }
}
