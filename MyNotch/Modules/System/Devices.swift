import AppKit
import DiskArbitration

/// 꺼낼 수 있는 볼륨 하나. 시스템 볼륨과 내장 디스크는 만들지 않는다.
nonisolated struct ExternalVolume: Identifiable, Equatable, Sendable {
    enum Kind: Sendable { case disk, image, network }

    /// 파일 시스템이 알려 주는 성질. 알려 주지 않으면 `nil`.
    struct Traits {
        var isRoot: Bool?
        var isLocal: Bool?
        var isInternal: Bool?
        var isEjectable: Bool?
        var isRemovable: Bool?
        var deviceModel: String?
    }

    var url: URL
    var name: String
    var kind: Kind
    /// 용량을 알려 주지 않는 파일 시스템이면 `nil`.
    var total: Int64?
    var available: Int64?
    /// 같은 물리 디스크(또는 디스크 이미지)에 있는 볼륨끼리 같은 값.
    var disk: String

    var id: URL { url }

    /// 보여 줄 볼륨이 아니면 `nil`. 내장 슬롯의 SD 카드처럼 뺄 수 있는 매체는 내장이어도 보여 준다.
    static func kind(_ traits: Traits) -> Kind? {
        guard traits.isRoot != true else { return nil }
        if traits.isLocal == false { return .network }
        guard traits.isEjectable == true || traits.isRemovable == true || traits.isInternal == false else { return nil }
        return traits.deviceModel == "Disk Image" ? .image : .disk
    }

    /// 응답하지 않는 네트워크 볼륨에서 오래 걸릴 수 있다.
    @concurrent static func readAll() async -> [ExternalVolume] {
        let keys: Set<URLResourceKey> = [
            .volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeIsRootFileSystemKey,
            .volumeIsLocalKey, .volumeIsInternalKey, .volumeIsEjectableKey, .volumeIsRemovableKey,
        ]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: .skipHiddenVolumes) ?? []
        let session = DASessionCreate(nil)
        return urls.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
            let disk = session.flatMap { DADiskCreateFromVolumePath(nil, $0, url as CFURL) }
                .flatMap { DADiskCopyDescription($0) as? [String: Any] } ?? [:]
            guard let kind = kind(Traits(
                isRoot: values.volumeIsRootFileSystem, isLocal: values.volumeIsLocal, isInternal: values.volumeIsInternal,
                isEjectable: values.volumeIsEjectable, isRemovable: values.volumeIsRemovable,
                deviceModel: disk[kDADiskDescriptionDeviceModelKey as String] as? String)) else { return nil }
            let total = values.volumeTotalCapacity.flatMap { $0 > 0 ? Int64($0) : nil }
            return ExternalVolume(
                url: url, name: values.volumeName ?? url.lastPathComponent, kind: kind,
                total: total, available: total == nil ? nil : values.volumeAvailableCapacity.map(Int64.init),
                // APFS는 컨테이너마다 가상 디스크를 만들므로 디스크 번호가 아니라 물리 장치의 경로로 묶는다.
                disk: disk[kDADiskDescriptionDevicePathKey as String] as? String ?? url.path)
        }
    }

    /// 디스크에 볼륨이 여러 개면 모두 마운트를 해제한 뒤 디스크를 꺼낸다. 하나라도 사용 중이면 실패하고 그 볼륨만 남는다.
    @concurrent static func eject(_ url: URL) async throws {
        try NSWorkspace.shared.unmountAndEjectDevice(at: url)
    }
}

nonisolated struct DisplayInfo: Identifiable, Equatable, Sendable {
    var id: CGDirectDisplayID
    var name: String
    var points: CGSize
    /// 화면 모드를 읽지 못하면 `nil`.
    var pixels: CGSize?
    var refreshRate: Double?
    var isBuiltIn: Bool
    var isMain: Bool

    @MainActor static func readAll() -> [DisplayInfo] {
        NSScreen.screens.compactMap { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return nil }
            let mode = CGDisplayCopyDisplayMode(id)
            // 주사율을 알려 주지 않는 화면은 0을 돌려준다.
            let rate = mode.flatMap { $0.refreshRate > 0 ? $0.refreshRate : nil }
            return DisplayInfo(
                id: id, name: screen.localizedName, points: screen.frame.size,
                pixels: mode.map { CGSize(width: $0.pixelWidth, height: $0.pixelHeight) },
                refreshRate: rate ?? (screen.maximumFramesPerSecond > 0 ? Double(screen.maximumFramesPerSecond) : nil),
                isBuiltIn: CGDisplayIsBuiltin(id) != 0, isMain: CGDisplayIsMain(id) != 0)
        }
    }
}

/// 볼륨과 화면을 읽고 꺼내는 부분. 테스트에서는 가짜를 넣는다.
struct DevicesSystem {
    var volumes: @Sendable () async -> [ExternalVolume]
    var eject: @Sendable (URL) async throws -> Void
    var displays: () -> [DisplayInfo]
    /// 볼륨이나 화면 구성이 바뀔 때마다 메인 스레드에서 부른다. 반환값을 부르면 관찰을 멈춘다.
    var observe: (@escaping @MainActor () -> Void) -> () -> Void

    static let live = DevicesSystem(
        volumes: ExternalVolume.readAll, eject: ExternalVolume.eject, displays: { DisplayInfo.readAll() },
        observe: { changed in
            let workspace = NSWorkspace.shared.notificationCenter
            let sources: [(NotificationCenter, Notification.Name)] = [
                (workspace, NSWorkspace.didMountNotification), (workspace, NSWorkspace.didUnmountNotification),
                (workspace, NSWorkspace.didRenameVolumeNotification), (.default, NSApplication.didChangeScreenParametersNotification),
            ]
            let tokens = sources.map { center, name in
                (center, center.addObserver(forName: name, object: nil, queue: .main) { _ in MainActor.assumeIsolated { changed() } })
            }
            return { tokens.forEach { $0.0.removeObserver($0.1) } }
        })
}

/// 외장 볼륨과 디스플레이. 기기 화면이 보이는 동안에만 관찰한다.
@Observable
final class DevicesModel {
    /// 처음 읽기 전에는 `nil`.
    private(set) var volumes: [ExternalVolume]?
    private(set) var displays: [DisplayInfo] = []
    /// 꺼내는 중인 디스크.
    private(set) var ejecting: Set<String> = []
    /// 디스크별로 꺼내지 못한 오류 번호.
    private(set) var failures: [String: Int] = [:]

    @ObservationIgnored private let system: DevicesSystem
    @ObservationIgnored private var cancel: (() -> Void)?
    /// 닫히는 화면과 새 화면이 잠깐 겹칠 수 있어 개수를 센다.
    @ObservationIgnored private var viewers = 0
    @ObservationIgnored private var isReading = false
    @ObservationIgnored private var needsRead = false

    init(system: DevicesSystem) { self.system = system }

    func open() {
        viewers += 1
        guard cancel == nil else { return }
        cancel = system.observe { [weak self] in self?.refresh() }
        refresh()
    }

    func close() {
        viewers -= 1
        if viewers == 0 { stop() }
    }

    func stop() {
        cancel?()
        cancel = nil
        failures = [:]
    }

    /// 이 볼륨을 꺼내면 함께 꺼내지는 볼륨.
    func siblings(of volume: ExternalVolume) -> [ExternalVolume] {
        (volumes ?? []).filter { $0.disk == volume.disk && $0.id != volume.id }
    }

    func eject(_ volume: ExternalVolume) {
        guard ejecting.insert(volume.disk).inserted else { return }
        failures[volume.disk] = nil
        Task {
            do {
                try await system.eject(volume.url)
            } catch {
                failures[volume.disk] = (error as NSError).code
            }
            ejecting.remove(volume.disk)
            // 실패해도 일부 볼륨은 이미 마운트가 해제됐을 수 있다.
            refresh()
        }
    }

    /// 읽는 동안 온 변경은 한 번으로 모아 다시 읽는다.
    private func refresh() {
        displays = system.displays()
        guard !isReading else { return needsRead = true }
        isReading = true
        Task {
            repeat {
                needsRead = false
                volumes = await system.volumes()
            } while needsRead
            isReading = false
            failures = failures.filter { disk, _ in volumes?.contains { $0.disk == disk } == true }
        }
    }
}
