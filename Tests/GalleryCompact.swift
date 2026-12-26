import SwiftUI
import Testing
@testable import MyNotch

/// 접힌 노치의 커버와 이퀄라이저. `galleryFolder`가 있을 때만 돈다.
@Suite(.serialized, .enabled(if: galleryFolder != nil))
struct CompactGallery {
    private func open(
        _ module: MediaModule, speed: AnimationSpeed = .normal, notices: NoticeCenter = NoticeCenter()
    ) async throws -> NotchController {
        let settings = AppSettings(defaults: MemoryDefaults())
        settings.animationSpeed = speed
        let controller = NotchController(
            registry: ModuleRegistry(modules: [module], defaults: MemoryDefaults()), settings: settings, notices: notices)
        let side = CGRect(x: 0, y: 0, width: 663, height: 32)
        let screen = CGRect(x: -9000, y: -9000, width: 1512, height: 982)
        controller.findGeometry = { NotchGeometry(screenFrame: screen, safeAreaTop: 32, leftArea: side, rightArea: side) }
        controller.pointerLocation = { CGPoint(x: -9000, y: -9000) }
        controller.windowsOnScreen = { [] }
        module.start()
        controller.start()
        try await waitUntil { controller.wings.first != nil }
        return controller
    }

    private func module(title: String = "밤편지", cover: Bool = true, line: String? = nil) -> MediaModule {
        let spotify = FakeSpotify()
        spotify.state.withLock { $0.texts["pnam"] = title }
        let module = MediaModule(transport: spotify.transport, defaults: MemoryDefaults(), fetchLyrics: { _ in
            line.map { .synced([LyricLine(id: 0, time: 1, text: $0)]) } ?? .unavailable
        }, fetchArtwork: { _ in try await fakeCover() })
        module.artwork.isEnabled = cover
        return module
    }

    @Test func wings() async throws {
        for (name, title, cover) in [
            ("wing-cover", "밤편지", true), ("wing-no-cover", "밤편지", false),
            ("wing-long", "Symphony No. 9 in D Minor", true),
        ] {
            let module = module(title: title, cover: cover)
            let controller = try await open(module)
            defer { controller.stop(); module.stop() }
            if cover { try await waitUntil { controller.wings.first?.content.image != nil } }
            try await save(controller, name)
        }
    }

    @Test func lyrics() async throws {
        for (name, line, cover) in [
            ("lyrics-short", "이 밤 그날의 반딧불을", true),
            ("lyrics-long-ko", "나의 일기장 안에 모든 말을 다 꺼내어 줄 순 없지만 사랑한다는 말", true),
            ("lyrics-long-en", "Hold the rhythm till the morning breaks tonight", true),
            ("lyrics-no-cover", "당신의 창 가까이 보낼게요", false),
        ] {
            let module = module(cover: cover, line: line)
            let controller = try await open(module)
            defer { controller.stop(); module.stop() }
            try await waitUntil { controller.wings.first?.content.text == line && (controller.wings.first?.content.image != nil) == cover }
            try await save(controller, name)
        }
    }

    private func save(_ controller: NotchController, _ name: String) async throws {
        try await Task.sleep(for: .milliseconds(500))
        let view = try #require(controller.panel.contentView)
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let folder = try #require(galleryFolder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: folder.appending(path: "\(name).png"))
    }

    @Test func volumeHUD() async throws {
        let fake = FakeAudio(), notices = NoticeCenter()
        let audio = AudioModule(notices: notices, system: fake.system)
        let media = module()
        let controller = try await open(media, notices: notices)
        audio.start()
        defer { controller.stop(); media.stop(); audio.stop() }
        try await waitUntil { audio.audio.state != nil }
        for (name, action) in [("hud-volume", HotKeys.Action.volumeUp), ("hud-muted", .mute)] {
            audio.handle(action)
            try await waitUntil { notices.current != nil }
            try await save(controller, name)
        }
        fake.state.withLock { $0.failure = -1 }
        audio.handle(.volumeDown)
        try await save(controller, "hud-failed")
    }

    /// 이 프로세스가 쓴 CPU 시간. 다른 스위트와 함께 돌리면 섞이므로 이 스위트만 실행해서 본다.
    @Test func equalizerCPU() async throws {
        func seconds() -> Double {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            return [usage.ru_utime, usage.ru_stime].reduce(0) { $0 + Double($1.tv_sec) + Double($1.tv_usec) / 1e6 }
        }
        for speed in [AnimationSpeed.off, .normal] {
            let module = module()
            let controller = try await open(module, speed: speed)
            defer { controller.stop(); module.stop() }
            try await Task.sleep(for: .seconds(2))
            let start = seconds(), clock = ContinuousClock.now
            try await Task.sleep(for: .seconds(10))
            let elapsed = (ContinuousClock.now - clock) / .seconds(1)
            print("CPU \(speed.rawValue): \(((seconds() - start) / elapsed * 100).formatted(.number.precision(.fractionLength(3))))%")
        }
    }
}
