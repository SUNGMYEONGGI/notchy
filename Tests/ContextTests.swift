import AppKit
import Testing
@testable import MyNotch

struct ContextTests {
    let defaults = MemoryDefaults()

    private func make(_ app: @escaping () -> String?) -> (ContextSwitcher, ModuleRegistry) {
        (ContextSwitcher(defaults: defaults, frontmostApp: app),
         ModuleRegistry(modules: ["a", "b", "c"].map(FakeModule.init), defaults: defaults))
    }

    @Test func followsTheActiveAppAndReturnsToTheChosenTab() {
        var app = "x"
        let (context, registry) = make { app }
        registry.select("c")
        context.set("b", for: "x")
        context.apply(to: registry)
        #expect(registry.selected?.id == "b")
        // 규칙이 고른 탭은 저장하지 않는다.
        #expect(ModuleRegistry(modules: registry.modules, defaults: defaults).selected?.id == "c")
        app = "y"
        context.apply(to: registry)
        #expect(registry.selected?.id == "c")
    }

    @Test func keepsAManualChoiceUntilTheAppChanges() {
        var app: String? = "x"
        let (context, registry) = make { app }
        context.set("b", for: "x")
        context.apply(to: registry)
        registry.select("a")
        context.apply(to: registry)
        #expect(registry.selected?.id == "a")
        // MyNotch 설정 창이 앞에 있는 것은 앱을 옮긴 것이 아니다.
        app = Bundle.main.bundleIdentifier
        context.apply(to: registry)
        app = "x"
        context.apply(to: registry)
        #expect(registry.selected?.id == "a")
        app = "y"; context.apply(to: registry)
        app = "x"; context.apply(to: registry)
        #expect(registry.selected?.id == "b")
    }

    @Test func pinAndPauseWinOverRules() {
        let (context, registry) = make { "x" }
        context.set("b", for: "x")
        context.pinnedID = "c"
        context.apply(to: registry)
        #expect(registry.selected?.id == "c")
        registry.setEnabled("c", false)
        context.apply(to: registry)
        #expect(registry.selected?.id == "b")
        context.isPaused = true
        context.apply(to: registry)
        #expect(registry.selected?.id == "a")
    }

    @Test func unpinningAndUnpausingTakeEffectInTheSameApp() {
        let (context, registry) = make { "x" }
        registry.select("a")
        context.apply(to: registry)
        context.pinnedID = "c"
        context.apply(to: registry)
        context.pinnedID = nil
        context.apply(to: registry)
        #expect(registry.selected?.id == "a")
        context.set("b", for: "x")
        context.apply(to: registry)
        context.isPaused = true
        context.apply(to: registry)
        context.isPaused = false
        context.apply(to: registry)
        #expect(registry.selected?.id == "b")
    }

    @Test func rulesSurviveARestart() {
        let (context, registry) = make { "x" }
        context.set("a", for: "x")
        context.set("b", for: "x")
        context.set("c", for: "y")
        context.remove("y")
        let restored = ContextSwitcher(defaults: defaults, frontmostApp: { "x" })
        #expect(restored.rules == [.init(bundleID: "x", moduleID: "b")])
        restored.apply(to: registry)
        #expect(registry.selected?.id == "b")
    }
}

struct HotKeyTests {
    let defaults = MemoryDefaults()
    let k = KeyCombo(keyCode: 40, modifiers: [.command, .option], key: "K")

    @Test func registersOnlyWhileRunningAndRemembers() {
        var active: [HotKeys.Action: KeyCombo] = [:]
        let make = { HotKeys(defaults: defaults) { action, combo in active[action] = combo; return { active[action] = nil } } }
        let keys = make()
        keys.set(k, for: .notch)
        #expect(active.isEmpty)
        keys.start()
        #expect(active == [.notch: k])
        // 같은 조합을 다른 동작에 주면 옮겨 간다.
        keys.set(k, for: .launcher)
        #expect(active == [.launcher: k] && keys.combos[.notch] == nil)
        keys.stop()
        #expect(active.isEmpty)
        #expect(make().combos == [.launcher: k])
    }

    @Test func reportsATakenCombination() {
        let keys = HotKeys(defaults: defaults) { _, _ in nil }
        keys.start()
        keys.set(k, for: .notch)
        #expect(keys.failed == [.notch])
        keys.set(nil, for: .notch)
        #expect(keys.failed.isEmpty)
        keys.stop()
    }

    @Test func readsKeysAndRejectsPlainTyping() throws {
        func event(_ code: UInt16, _ text: String, _ flags: NSEvent.ModifierFlags) throws -> NSEvent {
            try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
        }
        #expect(try KeyCombo(event: event(49, " ", [.control, .option]))?.title == "⌃⌥Space")
        #expect(try KeyCombo(event: event(40, "k", [.shift])) == nil)
        #expect(try KeyCombo(event: event(40, "k", [])) == nil)
    }
}
