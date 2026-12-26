import SwiftUI
import Testing
@testable import MyNotch

/// 디자인 확인용. `TEST_RUNNER_MYNOTCH_GALLERY=<폴더>`로 테스트를 실행할 때만 화면을 PNG로 저장한다.
nonisolated let galleryFolder = ProcessInfo.processInfo.environment["MYNOTCH_GALLERY"].map { URL(filePath: $0, directoryHint: .isDirectory) }

/// 모듈 하나를 실제 노치 화면에 넣어 저장한다. `modules`의 첫 모듈이 선택된다. 화면 밖에서 그린다.
func snapshot(
    _ name: String, _ modules: [any NotchModule], notices: NoticeCenter = NoticeCenter(),
    size: PanelSize = .standard, drop: Bool = false, wait: Duration = .milliseconds(300),
    folder: URL? = galleryFolder, language: AppLanguage? = nil
) async throws {
    let folder = try #require(folder)
    let settings = AppSettings(defaults: MemoryDefaults())
    if let language { settings.language = language }
    settings.panelSize = size
    // 탭이 실제 개수만큼 보이도록 빈 모듈로 채운다.
    let symbols = ["home": "house.fill", "media": "music.note", "shelf": "tray", "clipboard": "doc.on.clipboard", "timer": "timer", "notes": "note.text",
                   "calendar": "calendar", "mirror": "web.camera", "tasks": "checklist", "system": "gauge.with.dots.needle.50percent", "audio": "speaker.wave.2.fill",
                   "workspace": "square.stack.3d.up.fill", "developer": "chevron.left.forwardslash.chevron.right", "research": "books.vertical.fill",
                   "usage": "chart.bar.fill", "life": "leaf.fill", "automation": "bolt.fill"]
    let order = ["home", "media", "shelf", "clipboard", "timer", "notes", "calendar", "mirror", "tasks", "system", "audio",
                 "workspace", "developer", "research", "usage", "life", "automation"]
    let all: [any NotchModule] = order.map { id in modules.first { $0.id == id } ?? (id == "shelf" ? GalleryShelf() : GalleryTab(id: id, symbol: symbols[id]!)) }
    let registry = ModuleRegistry(modules: all, defaults: MemoryDefaults())
    if let first = modules.first { registry.select(first.id) }
    let controller = NotchController(registry: registry, settings: settings, notices: notices)
    let screen = CGRect(x: -9000, y: -9000, width: 1512, height: 982)
    let side = CGRect(x: 0, y: 0, width: 663, height: 32)
    controller.findGeometry = { NotchGeometry(screenFrame: screen, safeAreaTop: 32, leftArea: side, rightArea: side) }
    // 포인터가 밖에서 들어와야 펼쳐진다.
    var pointer = CGPoint(x: -9000, y: -9000)
    controller.pointerLocation = { pointer }
    controller.reducesMotion = { true }
    // 클릭으로 열면 키보드 포커스를 받아, 촬영 중 사용자가 누른 키로 닫힐 수 있다.
    settings.openDelay = 0
    controller.windowsOnScreen = { [] }
    controller.start()
    defer { controller.stop() }
    pointer = CGPoint(x: -9000 + 756, y: -9000 + 970)
    if drop { _ = controller.dragEntered() } else { controller.pointerEntered() }
    try await waitUntil { controller.state.isExpanded }
    try await Task.sleep(for: wait)

    let view = try #require(controller.panel.contentView)
    let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: bitmap)
    // 메뉴 막대와 바탕화면 위에서 보이는 모습에 가깝게 회색 바탕과 물리적 노치를 함께 그린다.
    let size = CGSize(width: view.bounds.width + 60, height: view.bounds.height + 30)
    let image = NSImage(size: size, flipped: false) { rect in
        NSColor(white: 0.55, alpha: 1).setFill(); rect.fill()
        bitmap.draw(in: CGRect(x: 30, y: 30, width: view.bounds.width, height: view.bounds.height),
                    from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        NSColor(white: 0.12, alpha: 1).setFill()
        NSBezierPath(roundedRect: CGRect(x: size.width / 2 - 93, y: size.height - 32, width: 186, height: 42), xRadius: 9, yRadius: 9).fill()
        return true
    }
    let output = try #require(NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    output.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: output)
    image.draw(in: CGRect(origin: .zero, size: size))
    NSGraphicsContext.restoreGraphicsState()
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try #require(output.representation(using: .png, properties: [:])).write(to: folder.appending(path: "\(name).png"))
}

private class GalleryTab: NotchModule {
    let id: String
    let symbol: String
    var title: String { id }
    var expandedView: AnyView { AnyView(EmptyView()) }
    init(id: String, symbol: String) { self.id = id; self.symbol = symbol }
    func start() {}
    func stop() {}
}

private final class GalleryShelf: GalleryTab, FileDropModule {
    override var title: String { L10n.tr("파일 보관함") }
    init() { super.init(id: "shelf", symbol: "tray") }
    func receive(_ urls: [URL]) {}
}

@Suite(.serialized, .enabled(if: galleryFolder != nil))
struct ShellGallery {
    @Test func shell() async throws {
        try await snapshot("shell-drop", [], drop: true)
        let notices = NoticeCenter()
        notices.post(Notice(id: "t", symbol: "timer", text: "집중 끝", priority: .alert, duration: 60))
        try await snapshot("shell-notice", [], notices: notices, size: .small)
        try await snapshot("home-empty", [HomeModule()])
        try await snapshot("shell-large", [], size: .large)
    }
}
