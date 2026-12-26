import CoreBluetooth
import Foundation
import IOBluetooth

/// 이름과 주소는 개인정보이므로 로그나 파일에 남기지 않는다.
nonisolated struct BluetoothDevice: Identifiable, Equatable, Sendable {
    /// "AA:BB:CC:DD:EE:FF" 형식의 주소.
    var id: String
    var name: String
    /// `system_profiler`가 알려 주는 종류("Headphones", "Mouse"). 없을 수 있다.
    var type: String?
    var isAirPods = false
    var isConnected: Bool
    /// 0에서 100 사이. 알려 주지 않으면 `nil`.
    var main: Int?
    var left: Int?
    var right: Int?
    var charger: Int?

    /// 몸체 중 가장 낮은 값. 케이스는 부족해도 바로 끊기지 않으므로 뺀다.
    var lowest: Int? { [main, left, right].compactMap(\.self).min() }

    /// IOBluetooth는 "aa-bb-cc-dd-ee-ff"를 돌려준다. 주소가 아니면 `nil`.
    static func normalize(_ address: String?) -> String? {
        guard let address else { return nil }
        let parts = address.uppercased().split(whereSeparator: { $0 == ":" || $0 == "-" })
        guard parts.count == 6, parts.allSatisfy({ $0.count == 2 && $0.allSatisfy(\.isHexDigit) }) else { return nil }
        return parts.joined(separator: ":")
    }
}

nonisolated struct BluetoothReport: Equatable, Sendable {
    struct Unreadable: Error {}

    var isOn = true
    var devices: [BluetoothDevice] = []

    init(isOn: Bool = true, devices: [BluetoothDevice] = []) { (self.isOn, self.devices) = (isOn, devices) }

    /// `system_profiler SPBluetoothDataType -json`의 출력. 문서가 없는 형식이라 모르는 값은 건너뛴다.
    init(json: String) throws {
        guard let root = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let sections = root["SPBluetoothDataType"] as? [Any] else { throw Unreadable() }
        var seen: Set<String> = []
        for case let section as [String: Any] in sections {
            if let state = (section["controller_properties"] as? [String: Any])?["controller_state"] as? String {
                isOn = !state.lowercased().hasSuffix("off")
            }
            for (key, isConnected) in [("device_connected", true), ("device_not_connected", false)] {
                for case let entry as [String: Any] in section[key] as? [Any] ?? [] {
                    for (name, value) in entry {
                        guard let device = Self.device(name, value, isConnected: isConnected), seen.insert(device.id).inserted else { continue }
                        devices.append(device)
                    }
                }
            }
        }
        // 연결된 기기를 먼저, 그 안에서는 이름순으로 둔다.
        devices.sort { ($0.isConnected ? 0 : 1, $0.name, $0.id) < ($1.isConnected ? 0 : 1, $1.name, $1.id) }
    }

    private static func device(_ name: String, _ value: Any, isConnected: Bool) -> BluetoothDevice? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let values = value as? [String: Any], let address = BluetoothDevice.normalize(values["device_address"] as? String),
              !name.isEmpty, BluetoothDevice.normalize(name) == nil else { return nil }
        // 근처에서 잡히기만 한 기기에는 주소와 신호 세기만 있다.
        let isNearbyOnly = values.keys.allSatisfy { ["device_address", "device_rssi"].contains($0) }
        let isUnpaired = (values["device_paired"] as? String)?.lowercased().hasSuffix("no") == true
        guard isConnected || !(isNearbyOnly || isUnpaired) else { return nil }
        func level(_ part: String) -> Int? { Self.level(values["device_batteryLevel" + part]) }
        let left = level("Left"), right = level("Right")
        return BluetoothDevice(
            id: address, name: name, type: values["device_minorType"] as? String,
            isAirPods: values["device_vendorID"] as? String == "0x004C"
                && (left ?? right != nil || values["device_serialNumberLeft"] != nil || values["device_serialNumberRight"] != nil),
            isConnected: isConnected, main: level("Main"), left: left, right: right, charger: level("Case"))
    }

    /// "85%", "85 %", "%85", "85%   Last Update: ..." 모두 첫 숫자가 잔량이다.
    private static func level(_ value: Any?) -> Int? {
        let number = (value as? Int) ?? (value as? String)?.firstMatch(of: /\d+/).flatMap { Int($0.output) }
        return number.flatMap { (0...100).contains($0) ? $0 : nil }
    }

    /// 배터리 잔량은 공개 API에 없어 시스템 정보에서 읽는다. `system_profiler`는 자체 권한으로 읽으므로 이 앱의 Bluetooth 권한이 필요 없다.
    @concurrent static func read() async throws -> BluetoothReport {
        let profiler = "/usr/sbin/system_profiler"
        let output = try await ProcessRunner(allowed: [profiler]).run(profiler, ["SPBluetoothDataType", "-json"], timeout: .seconds(20))
        guard output.status == 0 else { throw Unreadable() }
        return try BluetoothReport(json: output.text)
    }
}

/// Bluetooth를 읽고 바꾸는 부분. 테스트에서는 가짜를 넣는다. 콜백은 모두 메인 스레드에서 온다.
struct BluetoothSystem {
    /// 연결 상태를 지켜보는 등록. `watch`에 넘긴 주소가 끊길 때 알려 준다.
    struct Observation {
        var watch: ([String]) -> Void
        var cancel: () -> Void
    }

    /// 권한 상태만 읽고 묻지 않는다.
    var authorization: () -> CBManagerAuthorization
    /// 아직 정하지 않았으면 시스템이 묻는다. 답하면 콜백을 부른다.
    var requestAccess: (@escaping () -> Void) -> Void
    var read: @Sendable () async throws -> BluetoothReport
    var observe: (_ connected: @escaping (String) -> Void, _ disconnected: @escaping (String) -> Void) -> Observation
    /// 콜백은 오지 않을 수도 있다.
    var setConnected: (Bool, String, @escaping @MainActor (IOReturn) -> Void) -> Void

    static let live = BluetoothSystem(
        authorization: { CBManager.authorization },
        requestAccess: { BluetoothPermission.request($0) },
        read: BluetoothReport.read,
        observe: { connected, disconnected in
            let observer = BluetoothObserver(connected: connected, disconnected: disconnected)
            return Observation(watch: { $0.forEach { observer.watch($0) } }, cancel: { observer.cancel() })
        },
        setConnected: { connects, address, done in
            if connects {
                BluetoothConnection(done).open(address)
            } else {
                Task { await done(BluetoothConnection.close(address)) }
            }
        })
}

private final class BluetoothPermission: NSObject, CBCentralManagerDelegate {
    private static var current: BluetoothPermission?
    private let done: () -> Void
    private var manager: CBCentralManager?

    private init(_ done: @escaping () -> Void) { self.done = done }

    /// 권한을 묻는 API는 따로 없고 관리자를 만들면 시스템이 묻는다. 답을 받으면 바로 버린다.
    static func request(_ done: @escaping () -> Void) {
        let request = BluetoothPermission(done)
        current = request
        request.manager = CBCentralManager(delegate: request, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard CBManager.authorization != .notDetermined, Self.current === self else { return }
        Self.current = nil
        done()
    }
}

/// IOBluetooth 헤더에는 스레드에 관한 약속이 없어 등록과 콜백을 메인 스레드에 둔다.
private final class BluetoothObserver: NSObject {
    private let onConnect: (String) -> Void
    private let onDisconnect: (String) -> Void
    private var token: IOBluetoothUserNotification?
    private var disconnects: [String: IOBluetoothUserNotification] = [:]

    init(connected: @escaping (String) -> Void, disconnected: @escaping (String) -> Void) {
        (onConnect, onDisconnect) = (connected, disconnected)
        super.init()
        token = IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(connected(_:device:)))
    }

    func watch(_ address: String) {
        guard disconnects[address] == nil, let device = IOBluetoothDevice(addressString: address), device.isConnected() else { return }
        disconnects[address] = device.register(forDisconnectNotification: self, selector: #selector(disconnected(_:device:)))
    }

    func cancel() {
        token?.unregister()
        token = nil
        disconnects.values.forEach { $0.unregister() }
        disconnects = [:]
    }

    // 어느 스레드에서 부르는지 약속이 없어 주소만 꺼내 메인 스레드로 넘긴다.
    @objc nonisolated private func connected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        guard let address = BluetoothDevice.normalize(device.addressString) else { return }
        Task { @MainActor in
            guard token != nil else { return }
            watch(address)
            onConnect(address)
        }
    }

    @objc nonisolated private func disconnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        guard let address = BluetoothDevice.normalize(device.addressString) else { return }
        Task { @MainActor in
            disconnects.removeValue(forKey: address)?.unregister()
            onDisconnect(address)
        }
    }
}

private final class BluetoothConnection: NSObject {
    private let done: @MainActor (IOReturn) -> Void
    /// 콜백이 올 때까지 스스로를 붙잡아 둔다.
    private var retained: BluetoothConnection?
    private var device: IOBluetoothDevice?

    init(_ done: @escaping @MainActor (IOReturn) -> Void) { self.done = done }

    /// 대상을 넘기면 비동기로 연결하고 끝났을 때 `connectionComplete`를 부른다.
    func open(_ address: String) {
        guard let device = IOBluetoothDevice(addressString: address), device.isPaired() else { return done(kIOReturnNotFound) }
        (retained, self.device) = (self, device)
        let status = device.openConnection(self)
        // 이미 연결돼 있어도 오류를 돌려준다.
        if status != kIOReturnSuccess { finish(status) }
    }

    @objc nonisolated private func connectionComplete(_ device: IOBluetoothDevice, status: IOReturn) {
        Task { @MainActor in finish(status) }
    }

    private func finish(_ status: IOReturn) {
        guard retained != nil else { return }
        retained = nil
        done(device?.isConnected() == true ? kIOReturnSuccess : status)
    }

    /// 끊기에는 비동기 API가 없고 끝날 때까지 돌아오지 않으므로 이것만 메인 스레드 밖에서 부른다.
    @concurrent nonisolated static func close(_ address: String) async -> IOReturn {
        IOBluetoothDevice(addressString: address)?.closeConnection() ?? kIOReturnNotFound
    }
}

/// Bluetooth 기기의 배터리와 연결. 기기 화면이 보일 때와 연결이 바뀔 때만 읽는다.
@Observable
final class BluetoothModel {
    enum Problem: Equatable { case timedOut, failed(connecting: Bool, IOReturn) }

    static let lowLevel = 20

    private(set) var access = CBManagerAuthorization.notDetermined
    /// 처음 읽기 전에는 `nil`.
    private(set) var report: BluetoothReport?
    private(set) var isUnreadable = false
    private(set) var isReading = false
    private(set) var problems: [String: Problem] = [:]
    /// 연결을 바꾸는 중인 기기.
    private var attempts: [String: UUID] = [:]

    @ObservationIgnored private let system: BluetoothSystem
    @ObservationIgnored private let notices: NoticeCenter
    @ObservationIgnored private let sleep: (Duration) async throws -> Void
    @ObservationIgnored private var observation: BluetoothSystem.Observation?
    @ObservationIgnored private var isStarted = false
    /// 등록하면 이미 연결된 기기도 알려 올 수 있어, 처음 잠깐은 기억만 한다.
    @ObservationIgnored private var settling: Task<Void, Never>?
    @ObservationIgnored private var connected: Set<String> = []
    /// 다음에 읽으면 연결을 알릴 기기.
    @ObservationIgnored private var pending: Set<String> = []
    /// 배터리 부족을 이미 알린 기기.
    @ObservationIgnored private var warned: Set<String> = []
    /// 닫히는 화면과 새 화면이 잠깐 겹칠 수 있어 개수를 센다.
    @ObservationIgnored private var viewers = 0
    @ObservationIgnored private var needsRead = false

    init(
        system: BluetoothSystem, notices: NoticeCenter,
        sleep: @escaping (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        (self.system, self.notices, self.sleep) = (system, notices, sleep)
    }

    func start() {
        isStarted = true
        updateAccess()
    }

    func stop() {
        isStarted = false
        observation?.cancel()
        observation = nil
        settling?.cancel()
        settling = nil
        (connected, pending, attempts, problems) = ([], [], [:], [:])
        notices.cancel(id: "bluetooth.connected")
        warned.forEach { notices.cancel(id: Self.lowNotice($0)) }
    }

    func open() {
        viewers += 1
        updateAccess()
        refresh()
    }

    func close() {
        viewers -= 1
        if viewers == 0 { problems = [:] }
    }

    /// 사용자가 버튼을 눌렀을 때만 부른다.
    func requestAccess() {
        system.requestAccess { [weak self] in self?.updateAccess() }
    }

    func isBusy(_ device: BluetoothDevice) -> Bool { attempts[device.id] != nil }

    func setConnected(_ connects: Bool, _ device: BluetoothDevice) {
        guard isStarted, access == .allowedAlways, attempts[device.id] == nil else { return }
        let id = device.id, attempt = UUID()
        attempts[id] = attempt
        problems[id] = nil
        system.setConnected(connects, id) { [weak self] status in
            self?.finish(id, attempt, status == kIOReturnSuccess ? nil : .failed(connecting: connects, status))
        }
        Task { [weak self, sleep] in
            try? await sleep(.seconds(15))
            self?.finish(id, attempt, .timedOut)
        }
    }

    /// 시간이 지난 뒤 늦게 온 결과는 버린다. 실제로 연결됐다면 연결 알림이 따로 온다.
    private func finish(_ id: String, _ attempt: UUID, _ problem: Problem?) {
        guard attempts[id] == attempt else { return }
        attempts[id] = nil
        problems[id] = problem
        refresh()
    }

    private func updateAccess() {
        access = system.authorization()
        guard isStarted, access == .allowedAlways, observation == nil else { return }
        settling = Task { [weak self, sleep] in
            try? await sleep(.seconds(3))
            if !Task.isCancelled { self?.settling = nil }
        }
        observation = system.observe({ [weak self] in self?.didConnect($0) }, { [weak self] in self?.didDisconnect($0) })
    }

    private func didConnect(_ id: String) {
        guard isStarted else { return }
        problems[id] = nil
        guard connected.insert(id).inserted, settling == nil else { return }
        Task { [weak self, sleep] in
            // 배터리 값은 연결 직후에는 아직 없다.
            try? await sleep(.seconds(2))
            guard let self, connected.contains(id) else { return }
            pending.insert(id)
            refresh()
        }
    }

    private func didDisconnect(_ id: String) {
        guard isStarted else { return }
        connected.remove(id)
        pending.remove(id)
        problems[id] = nil
        if viewers > 0 { refresh() }
    }

    /// 명령이 겹치지 않게 하고, 읽는 동안 온 요청은 한 번으로 모아 다시 읽는다.
    func refresh() {
        guard isStarted else { return }
        guard !isReading else { return needsRead = true }
        isReading = true
        Task {
            repeat {
                needsRead = false
                let next = try? await system.read()
                guard isStarted else { break }
                isUnreadable = next == nil
                if let next { report = next }
            } while needsRead
            isReading = false
            guard isStarted, let report, !isUnreadable else { return pending = [] }
            let devices = report.devices.filter(\.isConnected)
            observation?.watch(devices.map(\.id))
            if observation != nil { announce(devices) }
            pending = []
        }
    }

    private func announce(_ devices: [BluetoothDevice]) {
        for device in devices {
            if let level = device.lowest {
                // 기준 근처에서 오르내릴 때 되풀이하지 않도록 충전한 뒤에만 다시 알린다.
                if level >= Self.lowLevel + 5 { warned.remove(device.id) }
                if level <= Self.lowLevel, warned.insert(device.id).inserted {
                    notices.post(Notice(
                        id: Self.lowNotice(device.id), symbol: device.symbol,
                        text: L10n.tr("부족 %lld%% · %@", en: "Low %lld%% · %@", level, device.name), priority: .alert, duration: 8))
                    continue
                }
            }
            if pending.contains(device.id) {
                // 이름이 길어 잘려도 잔량은 보이도록 앞에 둔다.
                notices.post(Notice(
                    id: "bluetooth.connected", symbol: device.symbol,
                    text: device.lowest.map { "\($0)% · \(device.name)" } ?? L10n.tr("%@ 연결됨", en: "%@ connected", device.name)))
            }
        }
    }

    private static func lowNotice(_ id: String) -> String { "bluetooth.low." + id }
}
