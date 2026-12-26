import AppKit
import Testing
@testable import MyNotch

/// 실제 볼륨과 화면 대신 쓰는 값. `change`가 시스템 알림 하나에 해당한다.
final class FakeDevices {
    var volumes: [ExternalVolume] = []
    var displays: [DisplayInfo] = []
    var handler: (() -> Void)?
    var reads = 0
    var duringRead: (() -> Void)?
    var ejected: [String] = []
    /// 꺼내는 동안 할 일. 던지면 실패한다.
    var onEject: (URL) async throws -> Void = { _ in }

    var system: DevicesSystem {
        DevicesSystem(
            volumes: { await self.read() }, eject: { try await self.eject($0) }, displays: { self.displays },
            observe: { handler in
                self.handler = handler
                return { self.handler = nil }
            })
    }

    private func read() async -> [ExternalVolume] {
        reads += 1
        let result = volumes
        let action = duringRead
        duringRead = nil
        action?()
        await Task.yield()
        return result
    }

    private func eject(_ url: URL) async throws {
        ejected.append(url.lastPathComponent)
        try await onEject(url)
    }

    static func volume(_ name: String, disk: String, kind: ExternalVolume.Kind = .disk, total: Int64? = 1000, available: Int64? = 400) -> ExternalVolume {
        ExternalVolume(url: URL(filePath: "/Volumes/\(name)"), name: name, kind: kind, total: total, available: available, disk: disk)
    }
}

struct DevicesTests {
    typealias Traits = ExternalVolume.Traits
    let fake = FakeDevices()
    let model: DevicesModel

    init() { model = DevicesModel(system: fake.system) }

    @Test func keepsOnlyVolumesThatCanBeEjected() {
        #expect(ExternalVolume.kind(Traits(isRoot: true, isLocal: true, isInternal: true, isEjectable: false, isRemovable: false)) == nil)
        #expect(ExternalVolume.kind(Traits(isLocal: true, isInternal: true, isEjectable: false, isRemovable: false)) == nil)
        // 성질을 알 수 없는 것은 외장으로 추측하지 않는다.
        #expect(ExternalVolume.kind(Traits()) == nil)
        #expect(ExternalVolume.kind(Traits(isLocal: true, isInternal: false, isEjectable: false, isRemovable: false)) == .disk)
        // 내장 슬롯의 SD 카드.
        #expect(ExternalVolume.kind(Traits(isLocal: true, isInternal: true, isEjectable: true, isRemovable: true)) == .disk)
        #expect(ExternalVolume.kind(Traits(isLocal: true, isEjectable: true, isRemovable: true, deviceModel: "Disk Image")) == .image)
        #expect(ExternalVolume.kind(Traits(isLocal: false)) == .network)
    }

    @Test func readsOnlyWhileVisibleAndMergesChanges() async throws {
        #expect(fake.reads == 0)
        model.open()
        try await waitUntil { model.volumes != nil }
        #expect(model.volumes == [])
        let before = fake.reads
        fake.volumes = [FakeDevices.volume("A", disk: "1")]
        // 읽는 도중에 바뀐 것도 놓치지 않는다.
        fake.duringRead = {
            self.fake.volumes.append(FakeDevices.volume("B", disk: "2"))
            self.fake.handler?()
        }
        for _ in 0..<5 { fake.handler?() }
        try await waitUntil { model.volumes?.count == 2 }
        #expect(fake.reads == before + 2)
        // 새 화면이 나타난 뒤에 이전 화면이 사라져도 계속 관찰한다.
        model.open()
        model.close()
        #expect(fake.handler != nil)
        model.close()
        #expect(fake.handler == nil)
    }

    @Test func ejectsOnceAndNamesVolumesOnTheSameDisk() async throws {
        let (a, b, c) = (FakeDevices.volume("A", disk: "1"), FakeDevices.volume("B", disk: "1"), FakeDevices.volume("C", disk: "2"))
        fake.volumes = [a, b, c]
        model.open()
        try await waitUntil { model.volumes?.count == 3 }
        #expect(model.siblings(of: a) == [b])
        #expect(model.siblings(of: c) == [])

        var isReleased = false
        fake.onEject = { _ in
            while !isReleased { try await Task.sleep(for: .milliseconds(1)) }
            self.fake.volumes = [c]
        }
        model.eject(a)
        model.eject(a)
        model.eject(b)
        try await waitUntil { !fake.ejected.isEmpty }
        #expect(model.ejecting == ["1"])
        isReleased = true
        try await waitUntil { model.volumes == [c] }
        #expect(fake.ejected == ["A"])
        #expect(model.ejecting.isEmpty)
        #expect(model.failures.isEmpty)
    }

    /// 다른 볼륨이 사용 중이면 누른 볼륨만 사라지고 이유는 남은 볼륨에 보인다.
    @Test func busyDiskShowsTheReasonOnWhatIsLeft() async throws {
        let (a, b) = (FakeDevices.volume("A", disk: "1"), FakeDevices.volume("B", disk: "1"))
        fake.volumes = [a, b]
        model.open()
        try await waitUntil { model.volumes?.count == 2 }
        fake.onEject = { _ in
            self.fake.volumes = [b]
            throw NSError(domain: NSOSStatusErrorDomain, code: fBsyErr)
        }
        model.eject(a)
        try await waitUntil { model.volumes == [b] }
        #expect(model.failures == ["1": fBsyErr])
        #expect(ExternalVolume.failureText(fBsyErr) == "사용 중인 파일이 있어 꺼내지 못함")
        // 디스크가 사라지면 이유도 지운다.
        fake.volumes = []
        fake.handler?()
        try await waitUntil { model.failures.isEmpty }
    }

    @Test func describesVolumesAndDisplays() {
        #expect(FakeDevices.volume("A", disk: "", total: 1_000_000_000_000, available: 250_000_000_000).detail == "250GB / 1TB 남음")
        #expect(FakeDevices.volume("A", disk: "", kind: .network, total: nil, available: nil).detail == "네트워크")
        let display = DisplayInfo(
            id: 1, name: "가짜", points: CGSize(width: 1512, height: 982), pixels: CGSize(width: 3024, height: 1964),
            refreshRate: 59.94, isBuiltIn: true, isMain: true)
        #expect(display.pointsText == "1512×982pt · 59.94Hz")
        #expect(display.pixelsText == "3024×1964px")
        #expect(display.role == "내장 · 주 화면")
    }

    /// 어떤 Mac에서든 실제 값이 말이 되는지만 본다. 꺼내지는 않는다.
    @Test func liveValuesAreSane() async {
        for volume in await DevicesSystem.live.volumes() {
            #expect(volume.url.path != "/")
            #expect(!volume.disk.isEmpty)
            #expect(volume.available ?? 0 <= volume.total ?? .max)
        }
        let displays = DevicesSystem.live.displays()
        #expect(displays.count == NSScreen.screens.count)
        #expect(displays.isEmpty || displays.count(where: \.isMain) == 1)
        DevicesSystem.live.observe {}()
    }

    @Test func stoppingTheModuleStopsWatching() {
        let module = SystemModule(
            notices: NoticeCenter(), defaults: MemoryDefaults(), power: FakePower(nil).source,
            readResources: { ResourceSnapshot(time: 0) }, assertions: FakeAssertions().assertions, devices: fake.system, bluetooth: FakeBluetooth().system)
        module.start()
        #expect(fake.handler == nil)
        module.devices.open()
        #expect(fake.handler != nil)
        module.stop()
        #expect(fake.handler == nil)
    }
}
