import CoreBluetooth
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

    static let bluetooth = [
        BluetoothDevice(id: "02:00:00:00:00:01", name: "나의 AirPods Pro", type: "Headphones", isConnected: true, left: 85, right: 80, charger: 100),
        BluetoothDevice(id: "02:00:00:00:00:02", name: "Magic Keyboard", type: "Keyboard", isConnected: true, main: 64),
        BluetoothDevice(id: "02:00:00:00:00:03", name: "MX Anywhere 3S (연구실 자리)", type: "Mouse", isConnected: true),
        BluetoothDevice(id: "02:00:00:00:00:04", name: "거실 스피커", type: "Speaker", isConnected: false),
        BluetoothDevice(id: "02:00:00:00:00:05", name: "Trackpad", type: "Trackpad", isConnected: false),
    ]

    private func devices(
        _ name: String, size: PanelSize = .standard, language: AppLanguage = .ko, volumes: [ExternalVolume] = Self.volumes,
        access: CBManagerAuthorization = .allowedAlways, bluetooth: BluetoothReport? = BluetoothReport(devices: Self.bluetooth), act: ((SystemModule) async throws -> Void)? = nil
    ) async throws {
        let fake = FakeDevices()
        (fake.volumes, fake.displays) = (volumes, Self.displays)
        fake.onEject = { url in
            if url.lastPathComponent == "USB" { throw NSError(domain: NSOSStatusErrorDomain, code: fBsyErr) }
            try await Task.sleep(for: .seconds(60))
        }
        let radio = FakeBluetooth()
        (radio.access, radio.report) = (access, bluetooth)
        let module = SystemModule(
            notices: NoticeCenter(), defaults: MemoryDefaults(), power: FakePower(BatteryState(level: 82, power: .onBattery, minutes: 312)).source,
            readResources: { ResourceSnapshot(time: 0) }, assertions: FakeAssertions().assertions, devices: fake.system, bluetooth: radio.system)
        module.part = .devices
        module.start()
        defer { module.stop() }
        module.devices.open()
        module.bluetooth.open()
        try await waitUntil { module.devices.volumes != nil && !module.bluetooth.isReading }
        try await act?(module)
        try await snapshot(name, [module], size: size, language: language)
    }

    @Test func devices() async throws {
        try await devices("system-devices-small", size: .small)
        try await devices("system-devices-small-en", size: .small, language: .en, access: .notDetermined)
        try await devices("system-devices-ask-small", size: .small, access: .notDetermined)
        try await devices("system-devices-denied-small", size: .small, access: .denied)
        try await devices("system-devices-empty", volumes: [], access: .restricted, bluetooth: BluetoothReport())
        try await devices("system-devices-off", volumes: [], bluetooth: BluetoothReport(isOn: false, devices: Self.bluetooth))
        try await devices("system-devices-unreadable", volumes: [], bluetooth: nil)
        try await devices("system-devices-eject") { module in
            module.devices.eject(Self.volumes[2])
            try await waitUntil { !module.devices.failures.isEmpty }
            module.devices.eject(Self.volumes[0])
            module.bluetooth.setConnected(true, Self.bluetooth[3])
            module.bluetooth.setConnected(false, Self.bluetooth[1])
        }
    }
}
