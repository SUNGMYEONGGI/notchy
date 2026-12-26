import SwiftUI
import Testing
@testable import MyNotch

/// 설정 창의 새 화면을 PNG로 저장한다.
@Suite(.enabled(if: galleryFolder != nil), .serialized)
struct SettingsGallery {
    @Test(arguments: ["general", "context", "shortcuts", "data", "timer", "mirror"]) func pane(_ name: String) async throws {
        let folder = try #require(galleryFolder)
        let defaults = MemoryDefaults()
        let registry = ModuleRegistry(modules: [HomeModule(), FakeModule("workspace")], defaults: defaults)
        let context = ContextSwitcher(defaults: defaults, frontmostApp: { nil })
        context.set("home", for: "com.apple.Safari")
        context.set("workspace", for: "com.apple.finder")
        let keys = HotKeys(defaults: defaults) { action, _ in action == .notch ? {} : nil }
        keys.start()
        keys.set(KeyCombo(keyCode: 49, modifiers: [.control, .option], key: "Space"), for: .notch)
        keys.set(KeyCombo(keyCode: 40, modifiers: [.command, .shift], key: "K"), for: .launcher)
        let view = switch name {
        case "general": AnyView(SettingsView(settings: AppSettings(defaults: defaults), registry: registry, loginItem: LoginItem(service: .init(status: { .notRegistered }, register: {}, unregister: {})), context: context, hotKeys: keys))
        case "context": AnyView(ContextSettings(context: context, registry: registry))
        case "shortcuts": AnyView(ShortcutSettings(hotKeys: keys, registry: registry))
        case "timer": AnyView(TimerSettingsView(module: TimerModule(
            notices: NoticeCenter(), directory: .temporaryDirectory.appending(path: UUID().uuidString),
            player: AmbientPlayer(play: { _, _ in }, setGain: { _ in }, stop: { _ in }))))
        case "mirror": MirrorModule(notices: NoticeCenter(), camera: FakeCamera().client, mic: FakeMic().system, defaults: defaults).settingsView!
        default: AnyView(DataSettings())
        }
        let window = NSWindow(contentRect: CGRect(x: -9000, y: -9000, width: name == "general" ? 680 : 500, height: name == "timer" ? 700 : name == "general" ? 640 : 420), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.orderBack(nil)
        defer { window.close(); keys.stop() }
        try await Task.sleep(for: .milliseconds(400))
        let content = try #require(window.contentView)
        let bitmap = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: bitmap)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: folder.appending(path: "settings-\(name).png"))
    }
}
