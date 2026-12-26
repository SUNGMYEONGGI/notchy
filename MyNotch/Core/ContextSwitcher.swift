import AppKit

/// 앱마다 정해 둔 탭을 노치를 펼칠 때 먼저 보여 준다.
/// 탭은 펼쳤을 때만 보이므로 앱 전환을 계속 지켜보지 않고, 펼치는 순간의 앱만 확인한다.
@Observable
final class ContextSwitcher {
    struct Rule: Codable, Equatable, Identifiable {
        var bundleID: String
        var moduleID: String
        var id: String { bundleID }
    }

    private(set) var rules: [Rule] { didSet { defaults.set(try? JSONEncoder().encode(rules), forKey: "context.rules") } }
    var isPaused: Bool {
        didSet {
            defaults.set(isPaused, forKey: "context.paused")
            reset()
        }
    }
    /// 고정한 탭이 있으면 앱과 관계없이 펼칠 때마다 이 탭을 보여 준다.
    var pinnedID: String? {
        didSet {
            defaults.set(pinnedID, forKey: "context.pinned")
            reset()
        }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let frontmostApp: () -> String?
    @ObservationIgnored private var lastApp: String?

    init(
        defaults: UserDefaults,
        frontmostApp: @escaping () -> String? = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
    ) {
        self.defaults = defaults
        self.frontmostApp = frontmostApp
        rules = defaults.data(forKey: "context.rules").flatMap { try? JSONDecoder().decode([Rule].self, from: $0) } ?? []
        isPaused = defaults.bool(forKey: "context.paused")
        pinnedID = defaults.string(forKey: "context.pinned")
    }

    func set(_ moduleID: String, for bundleID: String) {
        if let index = rules.firstIndex(where: { $0.bundleID == bundleID }) {
            rules[index].moduleID = moduleID
        } else {
            rules.append(Rule(bundleID: bundleID, moduleID: moduleID))
        }
        reset()
    }

    func remove(_ bundleID: String) {
        rules.removeAll { $0.bundleID == bundleID }
        reset()
    }

    /// 다음에 펼칠 때 규칙을 처음부터 다시 적용한다.
    func reset() { lastApp = nil }

    /// 노치를 펼치기 직전에 부른다. 같은 앱에서 사용자가 직접 고른 탭은 다른 앱으로 옮길 때까지 바꾸지 않는다.
    func apply(to registry: ModuleRegistry) {
        if let pinnedID, registry.isEnabled(pinnedID) { return registry.override(pinnedID) }
        guard !isPaused else { return registry.override(nil) }
        guard let app = frontmostApp(), app != Bundle.main.bundleIdentifier, app != lastApp else { return }
        lastApp = app
        registry.override(rules.first { $0.bundleID == app }?.moduleID)
    }
}
