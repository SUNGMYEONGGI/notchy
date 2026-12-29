import SwiftUI
import Testing
@testable import MyNotch

/// 디자인 확인용. `TEST_RUNNER_MYNOTCH_GALLERY=<폴더>`로 테스트를 실행할 때만 화면을 PNG로 저장한다.
nonisolated let galleryFolder = ProcessInfo.processInfo.environment["MYNOTCH_GALLERY"].map { URL(filePath: $0, directoryHint: .isDirectory) }

/// 모듈 하나를 실제 노치 화면에 넣어 저장한다. `modules`의 첫 모듈이 선택된다. 화면 밖에서 그린다.
/// `backdrop`이 `nil`이면 웹 페이지에 얹을 수 있게 바탕을 비운다.
/// `pill`은 노치가 없는 화면의 알약, `expands`가 `false`면 접힌 모습이다.
func snapshot(
    _ name: String, _ modules: [any NotchModule], notices: NoticeCenter = NoticeCenter(),
    size: PanelSize = .standard, drop: Bool = false, wait: Duration = .milliseconds(300),
    folder: URL? = galleryFolder, language: AppLanguage? = nil, accent: AccentChoice? = nil, pill: Bool = false, expands: Bool = true,
    dragTo: CGPoint? = nil, backdrop: NSColor? = NSColor(white: 0.55, alpha: 1)
) async throws {
    let folder = try #require(folder)
    let settings = AppSettings(defaults: MemoryDefaults())
    if let language { settings.language = language }
    if let accent { settings.accent = accent }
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
    controller.findGeometry = { pill ? NotchGeometry(pillOn: ScreenInfo(frame: screen, visibleFrame: screen)) : NotchGeometry(screenFrame: screen, safeAreaTop: 32, leftArea: side, rightArea: side) }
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
    if drop { _ = controller.dragEntered() } else if expands { controller.pointerEntered() }
    try await waitUntil { controller.state.isExpanded == (drop || expands) }
    if let dragTo { controller.dragMoved(to: dragTo) }
    try await Task.sleep(for: wait)

    let view = try #require(controller.panel.contentView)
    let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: bitmap)
    // 메뉴 막대와 바탕화면 위에서 보이는 모습에 가깝게 회색 바탕과 물리적 노치를 함께 그린다.
    let size = CGSize(width: view.bounds.width + 60, height: view.bounds.height + (pill ? 60 : 30))
    let image = NSImage(size: size, flipped: false) { rect in
        if let backdrop { backdrop.setFill(); rect.fill() }
        bitmap.draw(in: CGRect(x: 30, y: 30, width: view.bounds.width, height: view.bounds.height),
                    from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        if pill || backdrop == nil { return true }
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

    /// 노치 캐릭터의 표정과 쓰이는 자리.
    @Test func character() async throws {
        for (index, mood) in FaceMood.allCases.enumerated() {
            let module = FakeModule("timer")
            module.compact = CompactContent(symbol: "timer", text: "24:59", mood: mood)
            try await snapshot("face-\(index)-\(mood)", [module], pill: true, expands: false)
        }
        let notices = NoticeCenter()
        notices.post(Notice(id: "c", symbol: "checkmark.circle.fill", text: "빌드 완료", duration: 60))
        try await snapshot("face-notice", [], notices: notices, pill: true, expands: false)
        try await snapshot("face-notice-open", [NotesModule(notices: notices, directory: .temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory))], notices: notices)
        for (index, point) in [CGPoint(x: 40, y: 40), CGPoint(x: 700, y: 60), CGPoint(x: 360, y: 20)].enumerated() {
            try await snapshot("face-drop-\(index)", [], drop: true, dragTo: point)
        }
    }

    @Test func pill() async throws {
        let timer = FakeModule("timer"), media = FakeModule("media")
        try await snapshot("pill-0", [timer], pill: true, expands: false)
        timer.compact = CompactContent(symbol: "timer", text: "24:59")
        try await snapshot("pill-1", [timer], pill: true, expands: false)
        media.compact = CompactContent(symbol: "music.note", text: "밤편지", isPlaying: true)
        try await snapshot("pill-2", [timer, media], pill: true, expands: false)
        let notices = NoticeCenter()
        notices.post(Notice(id: "v", symbol: "speaker.wave.2.fill", text: "60%", duration: 60, level: 0.6))
        try await snapshot("pill-notice", [timer], notices: notices, pill: true, expands: false)
        try await snapshot("pill-open", [HomeModule(), timer], pill: true)
        try await snapshot("pill-open-small", [HomeModule()], notices: notices, size: .small, pill: true)
        try await snapshot("pill-drop", [], drop: true, pill: true)
        defer { L10n.language = .system }
        try await snapshot("pill-open-en", [HomeModule()], language: .en, pill: true)
    }
}

/// 그래프가 채워진 모습을 찍기 위해 처음 측정값들을 기다리지 않고 만든다.
final class SampleResources {
    private var step = 0.0, busy = 0.0, idle = 0.0, received = 0.0, sent = 0.0

    func read() -> ResourceSnapshot {
        step += 1
        // 마지막 값이 늘 CPU 34%, 12.3MB/s가 되도록 끝에서 거꾸로 센다.
        let left = max(Double(ResourceMonitor.historyLength) + 1 - step, 0)
        let load = min(max(0.34 + 0.16 * sin(left * 0.55) + (left == 14 ? 0.35 : 0) + (left == 13 ? 0.2 : 0), 0.04), 1)
        busy += load * 1000
        idle += (1 - load) * 1000
        received += 12_340_000 * (1 - 0.5 * abs(sin(left * 0.32)))
        sent += 482_000
        return ResourceSnapshot(
            time: step, cpu: .init(busy: UInt32(busy), idle: UInt32(idle)), usedMemory: UInt64(12_670_000_000 - left * 45_000_000),
            traffic: ["en0": .init(received: UInt64(received), sent: UInt64(sent))])
    }

    func sleep(_ time: Duration) async throws {
        if step > Double(ResourceMonitor.historyLength) { try await Task.sleep(for: .seconds(600)) } else { await Task.yield() }
    }
}
