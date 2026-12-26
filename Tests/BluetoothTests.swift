import AppKit
import CoreBluetooth
import Testing
@testable import MyNotch

/// 실제 Bluetooth 대신 쓰는 값. 이름과 주소는 모두 지어낸 것이다.
final class FakeBluetooth {
    var access = CBManagerAuthorization.notDetermined
    /// `nil`이면 읽기에 실패한다.
    var report: BluetoothReport? = BluetoothReport()
    var requests = 0
    var reads = 0
    var running = 0
    var mostRunning = 0
    var duringRead: (() -> Void)?
    var watched: Set<String> = []
    var handlers: (connected: (String) -> Void, disconnected: (String) -> Void)?
    var changes: [(connects: Bool, id: String, done: (IOReturn) -> Void)] = []
    private var answer: (() -> Void)?

    var system: BluetoothSystem {
        BluetoothSystem(
            authorization: { self.access },
            requestAccess: { self.requests += 1; self.answer = $0 },
            read: { try await self.read() },
            observe: { connected, disconnected in
                self.handlers = (connected, disconnected)
                return .init(watch: { self.watched.formUnion($0) }, cancel: { self.handlers = nil })
            },
            setConnected: { self.changes.append(($0, $1, $2)) })
    }

    func answer(_ access: CBManagerAuthorization) {
        self.access = access
        answer?()
    }

    private func read() async throws -> BluetoothReport {
        reads += 1
        running += 1
        mostRunning = max(mostRunning, running)
        defer { running -= 1 }
        let result = report
        let action = duringRead
        duringRead = nil
        action?()
        await Task.yield()
        guard let result else { throw BluetoothReport.Unreadable() }
        return result
    }
}

/// 부른 순간을 기록하고 `pass`할 때까지 기다리는 시계.
final class ManualSleep {
    private var waiting: [(Duration, CheckedContinuation<Void, Never>)] = []

    func sleep(_ duration: Duration) async throws { await withCheckedContinuation { waiting.append((duration, $0)) } }
    func isWaiting(_ duration: Duration) -> Bool { waiting.contains { $0.0 == duration } }
    func pass(_ duration: Duration) async throws {
        try await waitUntil { isWaiting(duration) }
        let ready = waiting.filter { $0.0 == duration }
        waiting.removeAll { $0.0 == duration }
        ready.forEach { $0.1.resume() }
    }
    func passAll() {
        waiting.forEach { $0.1.resume() }
        waiting = []
    }
    deinit { waiting.forEach { $0.1.resume() } }
}

struct BluetoothReportTests {
    static func json(connected: String = "", others: String = "", state: String = "attrib_on") -> String {
        """
        {"SPBluetoothDataType":[{"controller_properties":{"controller_state":"\(state)"},
        "device_connected":[\(connected)],"device_not_connected":[\(others)]}]}
        """
    }

    @Test func readsNamesTypesAndBatteries() throws {
        let report = try BluetoothReport(json: Self.json(
            connected: """
            {"가짜 이어폰":{"device_address":"02:00:00:00:00:0a","device_minorType":"Headphones","device_vendorID":"0x004C",
             "device_batteryLevelLeft":"85%","device_batteryLevelRight":"80 %","device_batteryLevelCase":"%60"}},
            {"Fake Mouse":{"device_address":"02-00-00-00-00-0B","device_minorType":"Mouse","device_batteryLevelMain":"15%   Last Update: 3 Jan, 10:20"}}
            """,
            others: #"{"Old Keyboard":{"device_address":"02:00:00:00:00:0C","device_minorType":"Keyboard"}}"#))
        #expect(report.isOn)
        #expect(report.devices.map(\.name) == ["Fake Mouse", "가짜 이어폰", "Old Keyboard"])
        let (mouse, buds, keyboard) = (report.devices[0], report.devices[1], report.devices[2])
        #expect(mouse.id == "02:00:00:00:00:0B")
        #expect(mouse.main == 15)
        #expect(mouse.symbol == "computermouse.fill")
        #expect(mouse.detail == "15%")
        #expect((buds.main, buds.left, buds.right, buds.charger) == (nil, 85, 80, 60))
        #expect(buds.lowest == 80)
        // 이름을 바꿔도 Apple의 좌우가 나뉜 이어폰이면 에어팟이다.
        #expect(buds.symbol == "airpods")
        #expect(buds.detail == "좌 85 우 80 케이스 60")
        #expect(!keyboard.isConnected)
        #expect(keyboard.detail == "연결 안 됨")
    }

    /// 근처에서 잡힌 기기, 이름이 없는 기기, 페어링하지 않은 기기는 뺀다.
    @Test func dropsNearbyUnnamedAndUnpairedDevices() throws {
        let report = try BluetoothReport(json: Self.json(
            connected: #"{" ":{"device_address":"02:00:00:00:00:01"}},{"Real":{"device_address":"02:00:00:00:00:02"}}"#,
            others: """
            {"Nearby":{"device_address":"02:00:00:00:00:03","device_rssi":"-60"}},
            {"02-00-00-00-00-04":{"device_address":"02:00:00:00:00:04","device_minorType":"Mouse"}},
            {"Unpaired":{"device_address":"02:00:00:00:00:05","device_minorType":"Mouse","device_paired":"attrib_no"}},
            {"Real":{"device_address":"02:00:00:00:00:02","device_minorType":"Mouse"}}
            """))
        #expect(report.devices.map(\.name) == ["Real"])
        #expect(report.devices.first?.isConnected == true)
        #expect(report.devices.first?.detail == "연결됨")
    }

    @Test func survivesUnknownShapes() throws {
        let report = try BluetoothReport(json: Self.json(
            connected: """
            7,"text",{"A":[]},{"B":{"device_address":5}},{"C":{"device_address":"02:00"}},
            {"D":{"device_address":"02:00:00:00:00:0D","device_batteryLevelMain":"없음","device_batteryLevelLeft":"900%","device_batteryLevelRight":70,"device_minorType":3}}
            """, state: "attrib_off"))
        #expect(!report.isOn)
        #expect(report.devices.map(\.name) == ["D"])
        #expect(report.devices.first?.main == nil)
        #expect(report.devices.first?.left == nil)
        #expect(report.devices.first?.right == 70)
        #expect(try BluetoothReport(json: #"{"SPBluetoothDataType":[]}"#) == BluetoothReport())
        #expect(try BluetoothReport(json: #"{"SPBluetoothDataType":[{"device_connected":{}}]}"#).devices.isEmpty)
        for text in ["", "[]", "{}", "오류"] {
            #expect(throws: BluetoothReport.Unreadable.self) { try BluetoothReport(json: text) }
        }
    }

    @Test func everySymbolExists() {
        let names = ["X", "내 AirPods", "AirPods Pro", "AirPods Max"]
        let types = [nil, "Headphones", "Headset", "Keyboard", "Magic Trackpad", "Mouse", "Speaker", "Gamepad", "Joystick", "MobilePhone", "Watch", "Tablet"]
        let volumes: [ExternalVolume.Kind] = [.disk, .image, .network]
        let symbols = names.flatMap { name in types.map { BluetoothDevice(id: "", name: name, type: $0, isConnected: true).symbol } }
        for symbol in Set(symbols + volumes.map(\.symbol)) {
            #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, "\(symbol)")
        }
    }
}

struct BluetoothTests {
    let fake = FakeBluetooth()
    let notices = NoticeCenter()
    let clock = ManualSleep()
    let model: BluetoothModel

    init() { model = BluetoothModel(system: fake.system, notices: notices, sleep: clock.sleep) }

    static func device(_ number: Int, _ level: Int? = nil, isConnected: Bool = true) -> BluetoothDevice {
        BluetoothDevice(id: "02:00:00:00:00:0\(number)", name: "기기\(number)", type: "Mouse", isConnected: isConnected, main: level)
    }

    /// 허용된 상태로 시작해 처음의 조용한 시간을 지난다.
    private func startAllowed() async throws {
        fake.access = .allowedAlways
        model.start()
        try await clock.pass(.seconds(3))
        try await settle()
    }

    /// 이미 깨운 작업이 끝까지 돌게 한다.
    private func settle() async throws {
        for _ in 0..<50 { await Task.yield() }
        try await waitUntil { !model.isReading }
    }

    private func connect(_ device: BluetoothDevice) async throws {
        fake.report = BluetoothReport(devices: [device])
        fake.handlers?.connected(device.id)
        try await clock.pass(.seconds(2))
        try await settle()
    }

    @Test func neverAsksByItselfAndReadsWithoutPermission() async throws {
        fake.report = BluetoothReport(devices: [Self.device(1, 10)])
        model.start()
        #expect(fake.reads == 0)
        model.open()
        try await waitUntil { model.report != nil }
        #expect(model.report?.devices.count == 1)
        #expect(fake.requests == 0)
        #expect(fake.handlers == nil)
        #expect(notices.current == nil)
        // 권한이 없으면 연결을 바꾸지 않는다.
        model.setConnected(false, Self.device(1))
        #expect(fake.changes.isEmpty)

        model.requestAccess()
        #expect(fake.requests == 1)
        #expect(fake.handlers == nil)
        fake.answer(.allowedAlways)
        #expect(model.access == .allowedAlways)
        #expect(fake.handlers != nil)
        model.stop()
        #expect(fake.handlers == nil)
        clock.passAll()
    }

    @Test func deniedStaysReadableAndRechecksWhenOpened() async throws {
        fake.access = .denied
        model.start()
        model.open()
        try await waitUntil { model.report != nil }
        #expect(model.access == .denied)
        #expect(fake.handlers == nil)
        model.close()
        // 시스템 설정에서 허용하고 돌아온 경우.
        fake.access = .allowedAlways
        model.open()
        #expect(model.access == .allowedAlways)
        #expect(fake.handlers != nil)
        clock.passAll()
    }

    @Test func readsNeverOverlap() async throws {
        model.start()
        fake.duringRead = {
            self.fake.report = BluetoothReport(devices: [Self.device(1)])
            for _ in 0..<5 { self.model.refresh() }
        }
        model.open()
        try await waitUntil { model.report?.devices.count == 1 }
        try await settle()
        #expect(fake.reads == 2)
        #expect(fake.mostRunning == 1)
        fake.report = nil
        model.refresh()
        try await waitUntil { model.isUnreadable }
        #expect(model.report?.devices.count == 1, "읽지 못해도 마지막 목록은 남긴다")
    }

    @Test func devicesConnectedAtLaunchStayQuiet() async throws {
        fake.access = .allowedAlways
        fake.report = BluetoothReport(devices: [Self.device(1, 80), Self.device(2, 80)])
        model.start()
        fake.handlers?.connected(Self.device(1).id)
        fake.handlers?.connected(Self.device(2).id)
        try await clock.pass(.seconds(3))
        try await settle()
        #expect(fake.reads == 0)
        // 이미 아는 기기를 다시 알려 와도 조용하다.
        fake.handlers?.connected(Self.device(1).id)
        try await settle()
        #expect(!clock.isWaiting(.seconds(2)))
        #expect(notices.current == nil)

        // 끊었다가 다시 연결하면 알린다.
        fake.handlers?.disconnected(Self.device(1).id)
        try await connect(Self.device(1, 80))
        #expect(notices.current?.text == "80% · 기기1")
        #expect(notices.current?.symbol == "computermouse.fill")
        #expect(notices.current?.priority == .status)
        #expect(fake.watched == [Self.device(1).id])
        model.stop()
        #expect(notices.current == nil)
        #expect(fake.handlers == nil)
    }

    @Test func missingBatteryIsNotGuessed() async throws {
        try await startAllowed()
        try await connect(Self.device(1))
        #expect(notices.current?.text == "기기1 연결됨")
    }

    @Test func lowBatteryWarnsOncePerDeviceUntilCharged() async throws {
        try await startAllowed()
        try await connect(Self.device(1, 20))
        #expect(notices.current?.priority == .alert)
        #expect(notices.current?.text == "부족 20% · 기기1")
        notices.cancel(id: notices.current?.id ?? "")
        #expect(notices.current == nil, "연결 알림을 따로 보내지 않는다")

        func reconnect(_ level: Int) async throws {
            fake.handlers?.disconnected(Self.device(1).id)
            try await connect(Self.device(1, level))
        }
        for level in [12, 24, 20] {
            try await reconnect(level)
            #expect(notices.current?.id == "bluetooth.connected", "\(level)%")
        }
        try await reconnect(90)
        try await reconnect(19)
        #expect(notices.current?.priority == .alert)
        // 다른 기기는 따로 센다.
        try await connect(Self.device(2, 5))
        #expect(notices.current?.text == "부족 5% · 기기2")
        model.stop()
        #expect(notices.current == nil)
    }

    @Test func disconnectingBeforeTheReadCancelsTheNotice() async throws {
        try await startAllowed()
        fake.handlers?.connected(Self.device(1).id)
        fake.handlers?.disconnected(Self.device(1).id)
        try await clock.pass(.seconds(2))
        try await settle()
        #expect(fake.reads == 0)
        #expect(notices.current == nil)
    }

    @Test func connectingReportsFailureAndTimeoutOnce() async throws {
        try await startAllowed()
        let device = Self.device(1, isConnected: false)
        model.setConnected(true, device)
        model.setConnected(true, device)
        #expect(fake.changes.count == 1)
        #expect(model.isBusy(device))
        fake.changes[0].done(4)
        #expect(!model.isBusy(device))
        #expect(model.problems == [device.id: .failed(connecting: true, 4)])
        #expect(model.problems[device.id]?.text == "연결하지 못함 (4)")

        model.setConnected(true, device)
        #expect(model.problems.isEmpty)
        try await clock.pass(.seconds(15))
        try await waitUntil { !model.isBusy(device) }
        #expect(model.problems == [device.id: .timedOut])
        // 늦게 온 결과는 버리고, 실제로 연결됐다는 알림이 오면 오류를 지운다.
        fake.changes[1].done(5)
        #expect(model.problems == [device.id: .timedOut])
        fake.handlers?.connected(device.id)
        #expect(model.problems.isEmpty)

        model.setConnected(false, Self.device(1))
        #expect(fake.changes.last?.connects == false)
        fake.changes[2].done(kIOReturnSuccess)
        #expect(model.problems.isEmpty)
        #expect(!model.isBusy(device))
        clock.passAll()
    }
}
