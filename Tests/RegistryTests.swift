import SwiftUI
import Testing
@testable import MyNotch

/// 실제 앱 설정을 건드리지 않는 임시 저장소.
nonisolated final class TemporaryDefaults {
    let defaults: UserDefaults = MemoryDefaults()
}

@Observable
class FakeModule: NotchModule {
    let id: String
    var title: String { id }
    let symbol = "star"
    var compact: CompactContent?
    var view = AnyView(EmptyView())
    var expandedView: AnyView { view }
    @ObservationIgnored var calls: [String] = []

    init(_ id: String) { self.id = id }

    func start() { calls.append("start") }
    func stop() { calls.append("stop") }
    func didOpen() { calls.append("open") }

    var homeCard: AnyView?
    func willShowHomeCard() { calls.append("home") }
}

final class FakeDropModule: FakeModule, FileDropModule {
    var received: [[URL]] = []
    func receive(_ urls: [URL]) {
        calls.append("receive")
        received.append(urls)
    }
}

struct RegistryTests {
    let storage = TemporaryDefaults()
    let a = FakeModule("a"), b = FakeModule("b"), c = FakeModule("c")

    private func registry(_ modules: [FakeModule]) -> ModuleRegistry {
        ModuleRegistry(modules: modules, defaults: storage.defaults)
    }

    @Test func orderDisabledAndSelectionSurviveRestart() {
        let first = registry([a, b, c])
        first.move(from: [0], to: 3)
        first.setEnabled("b", false)
        first.select("c")
        #expect(first.modules.map(\.id) == ["b", "c", "a"])

        let second = registry([a, b, c])
        #expect(second.modules.map(\.id) == ["b", "c", "a"])
        #expect(second.enabled.map(\.id) == ["c", "a"])
        second.move(from: [2], to: 0)
        #expect(second.modules.map(\.id) == ["a", "b", "c"])
        #expect(second.selected?.id == "c", "순서가 바뀌어도 마지막으로 본 탭을 유지")
    }

    @Test func unknownIDsAreIgnoredAndNewModulesAreAppendedEnabled() {
        storage.defaults.set(["gone", "c", "c", "a"], forKey: "modules.order")
        storage.defaults.set(["gone", "a"], forKey: "modules.disabled")
        storage.defaults.set("gone", forKey: "modules.selected")
        let registry = registry([a, b, c])
        #expect(registry.modules.map(\.id) == ["c", "a", "b"])
        #expect(registry.enabled.map(\.id) == ["c", "b"])
        #expect(registry.selected?.id == "c")
    }

    @Test func startAndStopArePaired() {
        storage.defaults.set(["b"], forKey: "modules.disabled")
        let registry = registry([a, b])
        registry.setEnabled("a", true)
        #expect(a.calls.isEmpty, "앱이 시작되기 전에는 실행하지 않음")

        registry.startAll()
        registry.startAll()
        registry.setEnabled("a", true)
        #expect(a.calls == ["start"])
        #expect(b.calls.isEmpty)

        registry.setEnabled("b", true)
        registry.setEnabled("a", false)
        registry.setEnabled("a", false)
        #expect(a.calls == ["start", "stop"])
        #expect(b.calls == ["start"])

        registry.stopAll()
        registry.stopAll()
        #expect(a.calls == ["start", "stop"])
        #expect(b.calls == ["start", "stop"])
    }

    @Test func turningOffTheSelectedModuleFallsBack() {
        let registry = registry([a, b])
        registry.select("b")
        registry.setEnabled("b", false)
        #expect(registry.selected?.id == "a")
        registry.setEnabled("a", false)
        #expect(registry.selected == nil)
        registry.setEnabled("b", true)
        #expect(registry.selected?.id == "b")
    }

    @Test func builtInModuleIDsAreUnique() {
        let ids = makeModules(notices: NoticeCenter()).map(\.id)
        #expect(Set(ids).count == ids.count)
    }
}

struct HomeTests {
    /// 켜진 카드만, 순서대로, 최대 다섯 개를 세 칸 이하로 나눈다.
    @Test(arguments: [(0, []), (1, [1]), (2, [1, 1]), (3, [1, 1, 1]), (4, [1, 1, 2]), (5, [1, 2, 2]), (7, [1, 2, 2])])
    func columnsKeepOrder(count: Int, heights: [Int]) {
        let modules = (0..<count).map { FakeModule("\($0)") }
        modules.forEach { $0.homeCard = AnyView(EmptyView()) }
        let columns = HomeModule.columns([FakeModule("카드 없음")] + modules)
        #expect(columns.map(\.count) == heights)
        #expect(columns.joined().map(\.id) == modules.prefix(5).map(\.id))
    }
}

struct SettingsTests {
    let storage = TemporaryDefaults()

    @Test func changesSurviveRestart() {
        let settings = AppSettings(defaults: storage.defaults)
        #expect(settings.showsCompact)
        #expect(!settings.showsInDock)
        settings.showsCompact = false
        settings.showsInDock = true
        settings.openDelay = 0.4
        settings.closeDelay = 0
        settings.hidesInFullScreen = true
        settings.hidesFromCapture = true
        settings.panelSize = .large
        settings.accent = .pink
        settings.animationSpeed = .off

        let reloaded = AppSettings(defaults: storage.defaults)
        #expect(!reloaded.showsCompact)
        #expect(reloaded.showsInDock)
        #expect(reloaded.openDelay == 0.4)
        #expect(reloaded.closeDelay == 0)
        #expect(reloaded.hidesInFullScreen)
        #expect(reloaded.hidesFromCapture)
        #expect(reloaded.panelSize == .large)
        #expect(reloaded.accent == .pink)
        #expect(reloaded.animationSpeed == .off)
    }

    @Test func invalidStoredValuesFallBack() {
        storage.defaults.set(-3.0, forKey: "openDelay")
        storage.defaults.set("없음", forKey: "closeDelay")
        storage.defaults.set("huge", forKey: "panelSize")
        let settings = AppSettings(defaults: storage.defaults)
        #expect(settings.openDelay == 0)
        #expect(settings.closeDelay == 0.2)
        #expect(settings.panelSize == .standard)
    }

    @Test(arguments: PanelSize.allCases, [32.0, 38, 60])
    func everySizeFitsTheModuleContent(size: PanelSize, notchHeight: CGFloat) {
        let expanded = size.expandedSize(notchHeight: notchHeight)
        let content = NotchLayout.content(in: expanded, notchHeight: notchHeight)
        #expect(content.width >= NotchLayout.moduleContentSize.width)
        #expect(content.height >= NotchLayout.moduleContentSize.height)
        #expect(content.minY > notchHeight)
    }
}

struct TabSplitTests {
    @Test func tenTabsFitAndTheRestGoToTheMenu() {
        let ten = NotchView.split(Array(1...10)) { $0 == 10 }
        #expect(ten.shown == Array(1...10) && ten.more.isEmpty)
        let front = NotchView.split(Array(1...12)) { $0 == 3 }
        #expect(front.shown == Array(1...9) && front.more == [10, 11, 12])
        // 메뉴에서 고른 탭도 항상 보이고, 빠지거나 겹치는 탭이 없다.
        let back = NotchView.split(Array(1...12)) { $0 == 11 }
        #expect(back.shown == [1, 2, 3, 4, 5, 6, 7, 8, 11] && back.more == [9, 10, 12])
    }
}
