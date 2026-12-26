import SwiftUI
import Testing
@testable import MyNotch

/// 시스템 탭의 기기 화면. `galleryFolder`가 있을 때만 그린다. 이름과 주소는 모두 지어낸 값이다.
@Suite(.serialized, .enabled(if: galleryFolder != nil))
struct SystemDevicesGallery {
    static let displays = [
        DisplayInfo(id: 1, name: "내장 Retina 디스플레이", points: CGSize(width: 1512, height: 982), pixels: CGSize(width: 3024, height: 1964), refreshRate: 120, isBuiltIn: true, isMain: true),
        DisplayInfo(id: 2, name: "LG UltraFine 27UP850N (거실)", points: CGSize(width: 2560, height: 1440), pixels: CGSize(width: 5120, height: 2880), refreshRate: 59.94, isBuiltIn: false, isMain: false),
    ]
    static let volumes = [
        FakeDevices.volume("연구 데이터 백업", disk: "1", total: 2_000_000_000_000, available: 1_240_000_000_000),
        FakeDevices.volume("Time Machine", disk: "1", total: 2_000_000_000_000, available: 310_500_000_000),
        FakeDevices.volume("USB", disk: "2", total: 64_000_000_000, available: 1_200_000_000),
        FakeDevices.volume("Installer 3.2.1-arm64", disk: "3", kind: .image, total: 737_000_000, available: 2_400_000),
        FakeDevices.volume("lab-share", disk: "4", kind: .network, total: nil, available: nil),
    ]

    private func devices(
        _ name: String, size: PanelSize = .standard, language: AppLanguage = .ko,
        volumes: [ExternalVolume] = Self.volumes, act: ((SystemModule) async throws -> Void)? = nil
    ) async throws {
        let fake = FakeDevices()
        (fake.volumes, fake.displays) = (volumes, Self.displays)
        fake.onEject = { url in
            if url.lastPathComponent == "USB" { throw NSError(domain: NSOSStatusErrorDomain, code: fBsyErr) }
            try await Task.sleep(for: .seconds(60))
        }
        let module = SystemModule(
            notices: NoticeCenter(), defaults: MemoryDefaults(), power: FakePower(BatteryState(level: 82, power: .onBattery, minutes: 312)).source,
            readResources: { ResourceSnapshot(time: 0) }, assertions: FakeAssertions().assertions, devices: fake.system)
        module.part = .devices
        module.start()
        defer { module.stop() }
        module.devices.open()
        try await waitUntil { module.devices.volumes != nil }
        try await act?(module)
        try await snapshot(name, [module], size: size, language: language)
    }

    @Test func devices() async throws {
        try await devices("system-devices-small", size: .small)
        try await devices("system-devices-small-en", size: .small, language: .en)
        try await devices("system-devices-empty", volumes: [])
        try await devices("system-devices-eject") { module in
            module.devices.eject(Self.volumes[2])
            try await waitUntil { !module.devices.failures.isEmpty }
            module.devices.eject(Self.volumes[0])
        }
    }
}
