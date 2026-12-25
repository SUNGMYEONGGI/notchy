import Foundation

/// 모듈의 순서, 켜짐 여부, 마지막으로 본 탭을 저장하고 켜진 모듈만 실행한다.
@Observable
final class ModuleRegistry {
    /// 꺼진 모듈까지 포함해 사용자가 정한 순서.
    private(set) var modules: [any NotchModule]
    private(set) var disabledIDs: Set<String>
    private var selectedID: String?
    /// 활성 앱 규칙이나 탭 고정이 잠시 고른 탭. 사용자가 고른 탭은 `selectedID`에 그대로 남는다.
    private var overrideID: String?

    @ObservationIgnored private var startedIDs: Set<String> = []
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private let defaults: UserDefaults

    private enum Key {
        static let order = "modules.order"
        static let disabled = "modules.disabled"
        static let selected = "modules.selected"
    }

    /// 저장된 순서에 없는 새 모듈은 `modules`의 순서대로 뒤에 붙고 켜진다.
    init(modules: [any NotchModule], defaults: UserDefaults) {
        self.defaults = defaults
        let order = defaults.stringArray(forKey: Key.order) ?? []
        self.modules = modules.enumerated().sorted { a, b in
            (order.firstIndex(of: a.element.id) ?? .max, a.offset) < (order.firstIndex(of: b.element.id) ?? .max, b.offset)
        }.map(\.element)
        disabledIDs = Set(defaults.stringArray(forKey: Key.disabled) ?? []).intersection(modules.map(\.id))
        selectedID = defaults.string(forKey: Key.selected)
    }

    var enabled: [any NotchModule] { modules.filter { isEnabled($0.id) } }
    var selected: (any NotchModule)? {
        enabled.first { $0.id == overrideID } ?? enabled.first { $0.id == selectedID } ?? enabled.first
    }
    var fileDropModule: (any FileDropModule)? { enabled.lazy.compactMap { $0 as? any FileDropModule }.first }

    func isEnabled(_ id: String) -> Bool { !disabledIDs.contains(id) }

    func startAll() {
        isRunning = true
        syncRunning()
    }

    func stopAll() {
        isRunning = false
        syncRunning()
    }

    func setEnabled(_ id: String, _ isOn: Bool) {
        if isOn { disabledIDs.remove(id) } else { disabledIDs.insert(id) }
        defaults.set(disabledIDs.sorted(), forKey: Key.disabled)
        syncRunning()
    }

    func move(from source: IndexSet, to destination: Int) {
        let moving = source.map { modules[$0] }
        let insertion = destination - source.count { $0 < destination }
        for index in source.reversed() { modules.remove(at: index) }
        modules.insert(contentsOf: moving, at: insertion)
        defaults.set(modules.map(\.id), forKey: Key.order)
    }

    func select(_ id: String) {
        overrideID = nil
        selectedID = id
        defaults.set(id, forKey: Key.selected)
    }

    /// 저장하지 않고 탭만 바꾼다. `nil`이면 사용자가 고른 탭으로 돌아간다.
    func override(_ id: String?) {
        if overrideID != id { overrideID = id }
    }

    /// 켜고 끄기, 앱 시작과 종료가 모두 여기를 거치므로 start와 stop이 항상 짝을 이룬다.
    private func syncRunning() {
        for module in modules {
            let shouldRun = isRunning && isEnabled(module.id)
            guard shouldRun != startedIDs.contains(module.id) else { continue }
            if shouldRun {
                startedIDs.insert(module.id)
                module.start()
            } else {
                startedIDs.remove(module.id)
                module.stop()
            }
        }
    }
}
