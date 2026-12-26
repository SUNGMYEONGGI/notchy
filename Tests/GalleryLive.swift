import CoreAudio
import SwiftUI
import Testing
@testable import MyNotch

@Suite(.serialized, .enabled(if: galleryFolder != nil))
struct LiveGallery {
    // MARK: 음악

    private func media(
        _ name: String, _ app: MusicApp = .spotify, size: PanelSize = .standard, cover: Bool = false, language: AppLanguage? = nil,
        _ setUp: (inout FakeSpotify.State) -> Void
    ) async throws {
        let spotify = FakeSpotify(app)
        spotify.state.withLock {
            $0.texts.merge(["pnam": "밤편지", "pArt": "아이유", "pAlb": "Palette"]) { $1 }
            $0.numbers.merge(["pDur": 253 * app.durationUnit, "pPos": 97, "pVol": 60]) { $1 }
            setUp(&$0)
        }
        let sampleLyrics: TrackLyrics = .synced([
            LyricLine(id: 0, time: 88, text: "이 밤 그날의 반딧불을"),
            LyricLine(id: 1, time: 94, text: "당신의 창 가까이 보낼게요"),
            LyricLine(id: 2, time: 103, text: "음 사랑한다는 말이에요"),
        ])
        let module = MediaModule(
            transport: spotify.transport,
            defaults: MemoryDefaults(),
            fetchLyrics: { _ in sampleLyrics },
            fetchArtwork: { _ in try await fakeCover() })
        module.artwork.isEnabled = cover
        module.start()
        defer { module.stop() }
        try await snapshot(name, [module], size: size, language: language)
    }

    @Test func media() async throws {
        let long: (inout FakeSpotify.State) -> Void = {
            $0.texts["pnam"] = "Symphony No. 9 in D Minor, Op. 125 \"Choral\": IV. Finale. Presto – Allegro assai"
            $0.texts["pArt"] = "Ludwig van Beethoven, Herbert von Karajan, Berliner Philharmoniker"
            $0.texts["pAlb"] = "Beethoven: 9 Symphonies (1963 Recording, Remastered Deluxe Edition)"
            $0.numbers = ["pDur": 4_453_000, "pPos": 3725, "pVol": 60]
        }
        try await media("media-playing") { _ in }
        try await media("media-large", size: .large) { _ in }
        try await media("media-paused-long-small", size: .small) { long(&$0); $0.playerState = "kPSp" }
        try await media("media-long") { long(&$0) }
        try await media("media-cover", cover: true) { _ in }
        try await media("media-no-progress") { $0.numbers = [:]; $0.texts["pAlb"] = nil }
        try await media("media-stopped") { $0.playerState = "kPSS" }
        try await media("media-stopped-small", size: .small) { $0.playerState = "kPSS" }
        try await media("media-off") { $0.pid = nil }
        try await media("media-denied-small", size: .small) { $0.permission = -1743 }
        try await media("media-checking") { $0.permission = -1744 }
        try await media("media-failed") { $0.thrownError = -1712 }
        try await media("media-apple", .appleMusic) { _ in }
        try await media("media-apple-options-small", .appleMusic, size: .small, cover: true) {
            $0.bools["pShE"] = true; $0.enums["pRpt"] = "kRp1"; $0.numbers["pVol"] = 0
        }
        try await media("media-apple-radio-small", .appleMusic, size: .small) {
            $0.texts = ["pnam": "새벽 라디오", "pArt": "", "pStT": "가수 - 신곡"]; $0.numbers["pDur"] = nil
        }
        try await media("media-apple-denied-small", .appleMusic, size: .small) { $0.permission = -1743 }
        // 언어는 앱 전체에 적용되므로 마지막에 바꾸고 되돌린다.
        defer { L10n.language = .system }
        try await media("media-apple-small-en", .appleMusic, size: .small, language: .en) { _ in }
    }

    // MARK: 시스템

    private func system(
        _ name: String, size: PanelSize = .standard, battery: BatteryState?, isMeasured: Bool = true,
        fails: Bool = false, awake: ((KeepAwake) -> Void)? = nil
    ) async throws {
        var step = 0.0
        let assertions = FakeAssertions()
        assertions.fails = fails
        let module = SystemModule(
            notices: NoticeCenter(), defaults: MemoryDefaults(), power: FakePower(battery).source,
            readResources: {
                step += 1
                guard !fails else { return ResourceSnapshot(time: step) }
                return ResourceSnapshot(
                    time: step, cpu: .init(busy: UInt32(step * 34), idle: UInt32(step * 66)), usedMemory: 12_670_000_000,
                    traffic: ["en0": .init(received: UInt64(step * 12_340_000), sent: UInt64(step * 482_000))])
            }, assertions: assertions.assertions, bluetooth: FakeBluetooth().system)
        module.keepAwake.keepsDisplayOn = name == "system-small"
        module.start()
        defer { module.stop() }
        // 노치는 다른 앱이 포커스를 가져가면 닫히므로, 첫 측정은 노치를 열기 전에 마친다.
        let sampling = Task { if isMeasured { await module.resources.run() } }
        defer { sampling.cancel() }
        if isMeasured { try await waitUntil { module.resources.hasRates } }
        try await snapshot(name, [ProxyModule(module, onOpen: { awake?(module.keepAwake) })], size: size)
    }

    @Test func system() async throws {
        try await system("system", battery: BatteryState(level: 82, power: .onBattery, minutes: 312))
        try await system("system-small", size: .small, battery: BatteryState(level: 64, power: .charging, minutes: 80))
        try await system("system-large", size: .large, battery: BatteryState(level: 100, power: .full)) { $0.turnOn(for: nil) }
        try await system("system-low-awake", battery: BatteryState(level: 9, power: .onBattery, minutes: 14)) { $0.turnOn(for: 7200) }
        try await system("system-measuring-nobattery", battery: nil, isMeasured: false)
        try await system("system-failed-small", size: .small, battery: nil, fails: true) { $0.turnOn(for: 60) }
    }

    // MARK: 사운드

    private func audio(
        _ name: String, size: PanelSize = .standard, _ state: AudioState, status: OSStatus = noErr, act: ((AudioController) -> Void)? = nil
    ) async throws {
        let module = AudioModule(notices: NoticeCenter(), system: AudioSystem(read: { state }, perform: { _ in status }, listen: { _, _, _ in {} }))
        module.start()
        defer { module.stop() }
        try await waitUntil { module.audio.state != nil }
        try await snapshot(name, [ProxyModule(module, onOpen: { act?(module.audio) })], size: size)
    }

    @Test func audio() async throws {
        let devices = [
            AudioDevice(id: 1, name: "MacBook Pro 스피커", transport: kAudioDeviceTransportTypeBuiltIn, dataSource: nil),
            AudioDevice(id: 2, name: "내 AirPods Pro", transport: kAudioDeviceTransportTypeBluetooth, dataSource: nil),
            AudioDevice(id: 3, name: "LG UltraFine Display Audio (거실 모니터 27UP850N)", transport: kAudioDeviceTransportTypeHDMI, dataSource: nil),
            AudioDevice(id: 4, name: "거실 HomePod", transport: kAudioDeviceTransportTypeAirPlay, dataSource: nil),
            AudioDevice(id: 5, name: "Scarlett 2i2 USB", transport: kAudioDeviceTransportTypeUSB, dataSource: nil),
            AudioDevice(id: 6, name: "BlackHole 2ch", transport: kAudioDeviceTransportTypeVirtual, dataSource: nil),
        ]
        let three = Array(devices.prefix(3))
        try await audio("audio", AudioState(devices: three, current: 2, volume: 0.62, isMuted: false))
        try await audio("audio-small-many", size: .small, AudioState(devices: devices, current: 1, volume: 0.04, isMuted: false))
        try await audio("audio-large-many", size: .large, AudioState(devices: devices, current: 5, volume: 1, isMuted: nil))
        try await audio("audio-muted-one", AudioState(devices: [devices[0]], current: 1, volume: 0.45, isMuted: true))
        try await audio("audio-unsupported", AudioState(devices: three, current: 3))
        try await audio("audio-error-small", size: .small, AudioState(devices: three, current: 1, volume: 0.3, isMuted: false), status: -1) {
            $0.select(devices[2])
        }
        try await audio("audio-none", AudioState())
    }

    // MARK: 홈 카드와 설정

    /// 노치 밖에서 뷰 하나만 그린다.
    private func render(_ name: String, _ size: CGSize, wait: Duration = .milliseconds(200), _ content: some View) async throws {
        let view = NSHostingView(rootView: content.frame(width: size.width, height: size.height))
        view.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        // 화면 밖에 띄워야 `task`가 돈다.
        window.setFrameOrigin(CGPoint(x: -9000, y: -9000))
        window.orderFrontRegardless()
        defer { window.close() }
        try await Task.sleep(for: wait)
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let folder = try #require(galleryFolder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: folder.appending(path: "\(name).png"))
    }

    /// 홈이 그릴 카드와 비슷한 바탕에 세 가지 크기를 나란히 놓는다.
    private func home(_ name: String, id: String, wait: Duration = .milliseconds(200), _ card: AnyView?) async throws {
        let sizes = [CGSize(width: 176, height: 56), CGSize(width: 196, height: 88), CGSize(width: 196, height: 230)]
        try await render(name, CGSize(width: 700, height: 290), wait: wait, HStack(alignment: .top, spacing: 16) {
            ForEach(sizes, id: \.height) { size in
                card.frame(width: size.width, height: size.height).padding(12).card()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
        .tint(Theme.hue(id))
        .environment(\.colorScheme, .dark)
        .background(Color(white: 0.09)))
    }

    @Test func homeCards() async throws {
        let setUps: [(String, (inout FakeSpotify.State) -> Void)] = [
            ("home-media", { _ in }),
            ("home-media-cover", { _ in }),
            ("home-media-long", { $0.texts["pnam"] = "Symphony No. 9 in D Minor \"Choral\""; $0.texts["pArt"] = "Berliner Philharmoniker, Karajan"; $0.numbers = [:] }),
            ("home-media-unknown", { $0.permission = -1744 }),
            ("home-media-denied", { $0.permission = -1743 }),
        ]
        for (name, setUp) in setUps {
            let spotify = FakeSpotify()
            spotify.state.withLock { $0.texts["pnam"] = "밤편지"; $0.texts["pArt"] = "아이유"; $0.numbers = ["pDur": 253_000, "pPos": 97, "pVol": 60]; setUp(&$0) }
            let module = MediaModule(
                transport: spotify.transport, defaults: MemoryDefaults(),
                fetchLyrics: { _ in .unavailable }, fetchArtwork: { _ in try await fakeCover() })
            module.artwork.isEnabled = name == "home-media-cover"
            module.willShowHomeCard()
            try await home(name, id: "media", module.homeCard)
        }
        for (name, battery, wait) in [
            ("home-system", BatteryState(level: 82, power: .onBattery), 1400),
            ("home-system-low-measuring", BatteryState(level: 9, power: .onBattery), 200),
            ("home-system-full", BatteryState(level: 100, power: .full), 1400),
            ("home-system-nobattery", nil, 1400),
        ] as [(String, BatteryState?, Int)] {
            var step = 0.0
            let module = SystemModule(
                notices: NoticeCenter(), defaults: MemoryDefaults(), power: FakePower(battery).source,
                readResources: {
                    step += 1
                    return ResourceSnapshot(
                        time: step, cpu: .init(busy: UInt32(step * 34), idle: UInt32(step * 66)), usedMemory: 12_670_000_000,
                        traffic: ["en0": .init(received: UInt64(step * 12_340_000), sent: UInt64(step * 482_000))])
                }, assertions: FakeAssertions().assertions, bluetooth: FakeBluetooth().system)
            module.start()
            try await home(name, id: "system", wait: .milliseconds(wait), module.homeCard)
            module.stop()
        }
    }

    @Test func settings() async throws {
        let module = MediaModule(transport: FakeSpotify().transport, defaults: MemoryDefaults(), fetchLyrics: { _ in .unavailable })
        try await render("media-settings", CGSize(width: 480, height: 520), module.settingsView)
    }
}

/// 노치가 열린 직후의 상태를 만들기 위해 감싼다. `didOpen()`이 지우는 실패 상태를 연 다음에 일으킨다.
private final class ProxyModule: NotchModule {
    private let module: any NotchModule
    private let onOpen: () -> Void
    var id: String { module.id }
    var title: String { module.title }
    var symbol: String { module.symbol }
    var expandedView: AnyView { module.expandedView }

    init(_ module: any NotchModule, onOpen: @escaping () -> Void) {
        self.module = module
        self.onOpen = onOpen
    }

    func start() {}
    func stop() {}
    func didOpen() {
        module.didOpen()
        onOpen()
    }
}

/// 커버 자리를 확인하기 위한 무늬.
nonisolated func fakeCover() async throws -> CGImage {
    let context = CGContext(
        data: nil, width: 640, height: 640, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(red: 0.16, green: 0.22, blue: 0.42, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 640, height: 640))
    context.setFillColor(red: 0.95, green: 0.86, blue: 0.66, alpha: 1)
    context.fillEllipse(in: CGRect(x: 330, y: 330, width: 190, height: 190))
    return context.makeImage()!
}
