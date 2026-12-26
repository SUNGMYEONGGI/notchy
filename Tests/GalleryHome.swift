import SwiftUI
import Testing
@testable import MyNotch

/// 홈에 실제 모듈 카드를 모아 그린다. `galleryFolder`가 있을 때만 돈다.
@Suite(.serialized, .enabled(if: galleryFolder != nil))
struct HomeGallery {
    private let plan = PlanGallery()

    private func media(_ setUp: (inout FakeSpotify.State) -> Void = { _ in }) -> MediaModule {
        let spotify = FakeSpotify()
        spotify.state.withLock {
            $0.texts = ["pnam": "밤편지", "pArt": "아이유", "pAlb": "Palette"]
            $0.numbers = ["pDur": 253_000, "pPos": 97, "pVol": 60]
            setUp(&$0)
        }
        return MediaModule(transport: spotify.transport, defaults: MemoryDefaults(), fetchLyrics: { _ in .unavailable })
    }

    private func system(_ battery: BatteryState?) -> SystemModule {
        var step = 0.0
        return SystemModule(
            notices: NoticeCenter(), defaults: MemoryDefaults(), power: FakePower(battery).source,
            readResources: {
                step += 1
                return ResourceSnapshot(
                    time: step, cpu: .init(busy: UInt32(step * 34), idle: UInt32(step * 66)), usedMemory: 12_670_000_000,
                    traffic: ["en0": .init(received: UInt64(step * 12_340_000), sent: UInt64(step * 482_000))])
            }, assertions: FakeAssertions().assertions, bluetooth: FakeBluetooth().system)
    }

    private func home(_ name: String, _ modules: [any NotchModule], size: PanelSize = .standard) async throws {
        modules.forEach { $0.start() }
        defer { modules.forEach { $0.stop() } }
        try await snapshot(name, [HomeModule()] + modules, size: size, wait: .milliseconds(1400))
    }

    @Test func home() async throws {
        defer { try? FileManager.default.removeItem(at: plan.directory) }
        func full() -> [any NotchModule] {
            let (timer, advance) = plan.timer()
            timer.start()
            timer.startCountdown(minutes: 90)
            advance(17 * 60)
            var state = FakeCalendar.State()
            state.events = [plan.event("디자인 검토 주간 회의", 10, link: true), plan.event("연구 계획 점검 면담", 11.5, color: .green)]
            let tasks = plan.tasks()
            plan.fill(tasks)
            return [media(), timer, plan.calendar(state), tasks, system(BatteryState(level: 82, power: .onBattery))]
        }
        for size in [PanelSize.standard, .small, .large] { try await home("home-\(size.rawValue)", full(), size: size) }
        for count in 1...4 { try await home("home-count\(count)", Array(full().prefix(count))) }

        var undecided = FakeCalendar.State()
        undecided.access = .notDetermined
        try await home("home-first-run", [
            media { $0.permission = -1744 }, plan.timer().0, plan.calendar(undecided), plan.tasks(), system(nil),
        ], size: .small)
    }
}
